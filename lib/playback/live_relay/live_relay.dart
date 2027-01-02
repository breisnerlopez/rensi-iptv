import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/playback/live_relay/hls_playlist.dart';
import 'package:rensi_iptv/playback/live_relay/hls_source.dart';
import 'package:rensi_iptv/playback/live_relay/ts_fields.dart';
import 'package:rensi_iptv/playback/live_relay/ts_join.dart';
import 'package:rensi_iptv/playback/live_relay/ts_ring.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/playback/live_relay/ts_splicer.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Relevo local del directo. Muchos proveedores cierran la conexión de un canal
/// cada poco; para el reproductor eso era un fin de flujo y una recarga entera
/// (decodificador destruido, pantalla en negro). Y reponer la conexión por
/// dentro no basta: el proveedor vuelve a mandar su ráfaga inicial, que es
/// contenido ya visto.
///
/// Con esto el reproductor no habla con el proveedor sino con un servidor
/// propio en `127.0.0.1` (puerto efímero, ruta con un testigo al azar), que le
/// entrega UN flujo que no se acaba mientras el canal esté abierto: cuando el
/// proveedor cierra, se cierra del todo esa conexión, se abre otra (nunca dos a
/// la vez) y [TsSplicer] descarta lo ya entregado. Lo que el reproductor tenía
/// descargado cubre el hueco.
///
/// Solo flujos MPEG-TS continuos. Lo demás (HLS…) se devuelve al reproductor con
/// una redirección a la dirección de verdad y va directo, como siempre. Los
/// fallos al abrir (401, 403, 404, servidor que no contesta) llegan tal cual, y
/// si el proveedor calla sin cerrar no se hace nada: el reproductor lo nota
/// como lo notaba y manda el reintento de siempre.
///
/// Corre en su propio aislado: nada de esto pasa por el hilo de la pantalla.
/// ¿Hay que decir «Reintentando…»? Lo que era, tras el evento [event] del
/// relevo: `espera` lo enciende (lleva rato sin nada que entregar) y lo apaga
/// que vuelva a haber imagen o que se abra otro. Que el flujo se acabe (`fin`)
/// no: ahí sigue reintentando el reproductor, y el aviso no debe parpadear.
bool relayWaits(String event, bool was) => switch (event) {
      'espera' => true,
      'empalme' ||
      'discontinuidad' ||
      'activo' ||
      'directo' ||
      'vuelve' =>
        false,
      _ => was,
    };

/// Lo que el relevo está grabando. [listening]: hay un reproductor enganchado
/// al canal; [retrying]: el proveedor no da datos y se está reintentando.
typedef LiveRecording = ({
  String url,
  String path,
  int bytes,
  int ms,
  bool keepAlive,
  bool listening,
  bool retrying,
});

abstract final class LiveRelay {
  /// Clave del ajuste oculto (y de la orden QA `qa_pref`): `false` lo apaga.
  static const preference = 'live_relay';

  /// Con qué nombre se presenta al proveedor: el del reproductor.
  static String agent = 'libmpv';

  static SendPort? _commands;
  static String? _base;
  static Future<void>? _starting;
  static ReceivePort? _port;
  static Isolate? _isolate;
  static bool _enabled = true;
  static final _ids = <String, int>{};
  static final _locals = <String, String>{};
  static final _direct = <String>{};

  /// Con el canal en marcha, lo más que se aguanta una conexión abierta por la
  /// que no llega ni un byte antes de darla por cortada: se cierra, se abre
  /// otra y se empalma. Un canal de verdad entrega sin parar.
  static Duration silence = const Duration(milliseconds: silenceDefault);

  /// De fábrica. Hay proveedores que entregan a ráfagas con pausas de más de
  /// 2 s que son normales; los parones de verdad duran mucho más.
  static const silenceDefault = 5000;

  /// Clave (orden QA `qa_pref`) para probar otro umbral sin recompilar, en
  /// milisegundos. Solo la leen las compilaciones de pruebas, al abrir el
  /// reproductor.
  static const silencePreference = 'live_relay_silence_ms';

  /// `relevo corte`, `relevo empalme …`, `relevo discontinuidad`, `relevo fin`.
  static void Function(String event, Map<String, Object> data)? onEvent;

  /// Avisos de la grabación (`grabación fin`, `grabación sola`, `grabación
  /// enganche`, `grabación espera`, `grabación vuelve`), con su `url` (y
  /// `path` al acabar). Aparte de [onEvent], que es del reproductor y se pisa
  /// en cada apertura: este lo oye quien lleve la grabación, sin reproductor.
  static void Function(String event, Map<String, Object> data)? onRecording;

  /// El vídeo del canal que abrió [owner] es (o ha dejado de ser) H.264
  /// entrelazado ([TsFieldProbe]). [url] es la dirección pedida a [urlFor].
  static void Function(int owner, String url, bool interlaced,
      Map<String, Object> data)? onFields;

  /// Arranca el servidor (una vez) y lee el interruptor.
  static Future<void> ready() async {
    // Los tests de pantalla llevan un reloj falso y un aislado no les contesta:
    // ahí solo se usa si el test lo pide.
    if (forced == null && Platform.environment.containsKey('FLUTTER_TEST')) {
      _enabled = false;
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = forced ?? prefs.getBool(preference) ?? true;
      // Solo en compilaciones de pruebas: en las demás, siempre el de fábrica
      // (aunque una de pruebas instalada antes dejara escrita la clave).
      final ms = kRensiQa ? prefs.get(silencePreference) : null;
      silence = Duration(
          milliseconds:
              ms is num ? ms.round().clamp(500, 60000) : silenceDefault);
    } catch (_) {
      _enabled = forced ?? true;
    }
    if (!_enabled) return;
    await (_starting ??= _start());
  }

  /// Lo que tardó en arrancar el servidor (una vez por proceso), para el
  /// desglose de la primera apertura. Null si aún no arrancó.
  static int? startMs;

  static Future<void> _start() async {
    final clock = Stopwatch()..start();
    final port = _port = ReceivePort();
    final started = Completer<void>();
    port.listen((message) {
      switch (message) {
        case (final SendPort commands, final int number, final String secret):
          _commands = commands;
          _base = 'http://127.0.0.1:$number/$secret';
          started.complete();
        case ('direct', final String url):
          _direct.add(url);
        case ('event', 'respuesta', final Map<Object?, Object?> data):
          // Llega tal cual (con la dirección y lo que diga el proveedor): se
          // enmascara aquí, antes de que nadie lo apunte ni lo enseñe.
          final message = data.cast<String, Object>();
          final raw = RawResponse.fromMessage(message);
          final url = message['url'];
          if (raw != null && url is String) {
            final kept = ProviderResponses.instance
                .capture(raw, url: url, live: true);
            if (kept != null) onEvent?.call('respuesta', const {});
          }
        case ('rec', final String name, final Map<Object?, Object?> data):
          final full = data.cast<String, Object>();
          if (name == 'grabación fin') {
            _taping = null;
          } else if (name == 'grabación parte') {
            final url = full['url'], next = full['siguiente'];
            if (url is String && next is String) _taping = (url, next);
          }
          onRecording?.call(name, full);
          // Al reproductor (que lo apunta), sin direcciones ni rutas.
          onEvent?.call(name, {
            for (final e in full.entries)
              if (e.key != 'url' && e.key != 'path' && e.key != 'siguiente')
                e.key: e.value,
          });
        case ('recdone', final String url):
          if (_closing.remove(url) && _taping?.$1 == url) _taping = null;
        case ('event', final String name, final Map<Object?, Object?> data):
          onEvent?.call(name, data.cast<String, Object>());
        case (
            'fields',
            final int owner,
            final String url,
            final bool interlaced,
            final Map<Object?, Object?> data
          ):
          onFields?.call(owner, url, interlaced, data.cast<String, Object>());
        case null: // el aislado se acabó
          // Con una grabación en marcha: que quien la lleva se entere.
          if (_taping case (final url, final path)) {
            _taping = null;
            var bytes = 0;
            try {
              bytes = File(path).lengthSync();
            } catch (_) {}
            onRecording?.call('grabación fin',
                {'url': url, 'path': path, 'motivo': 'error', 'bytes': bytes, 'ms': 0});
            onEvent?.call(
                'grabación fin', {'motivo': 'error', 'bytes': bytes, 'ms': 0});
          }
          _commands = null;
          _base = null;
          _starting = null;
          if (!started.isCompleted) started.complete();
          port.close();
      }
    });
    try {
      _isolate = await Isolate.spawn(_main, port.sendPort,
          debugName: 'relevo', onExit: port.sendPort);
      await started.future.timeout(const Duration(seconds: 5));
      startMs = clock.elapsedMilliseconds;
    } catch (e) {
      debugPrint('relevo del directo: ${e.runtimeType}');
      _starting = null;
    }
  }

  /// La dirección parece un flujo continuo: `.ts` o sin extensión (como pide
  /// un canal un panel Xtream). Se mira la ruta, sin la consulta.
  static bool _continuous(Uri uri) {
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return extension == '' || extension == 'ts';
  }

  /// La dirección es de una lista HLS (por su extensión).
  static bool _list(Uri uri) {
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final lower = name.toLowerCase();
    return lower.endsWith('.m3u8') || lower.endsWith('.m3u');
  }

  /// R4: los canales HLS (lista + trozos MPEG-TS) pasan también por el
  /// relevo, que hace de cliente HLS y entrega el flujo seguido de siempre
  /// (así valen para ellos la grabación y el retroceso). APAGADO de fábrica:
  /// apagado, nada cambia (una lista HLS la abre el reproductor directamente).
  /// Lo que el relevo no cubre (fMP4, cifrado, audio aparte, rangos, listas
  /// cerradas, baja latencia…) lo sigue abriendo el reproductor, con el aviso
  /// `directo` (`motivo: hls_…`).
  static bool hls = false;

  /// Hasta dónde llega el aparato, para elegir calidad en una lista HLS con
  /// varias: se toma la de más ancho de banda que no pase de este alto (1080
  /// salvo que el aparato declare más), sin HEVC si no lo declara
  /// ([hlsHevc]) y, si hay preferencia de calidad, sin pasar de
  /// [hlsMaxBandwidth] bits por segundo (0: sin tope).
  static int hlsMaxHeight = 1080;
  static bool hlsHevc = false;
  static int hlsMaxBandwidth = 0;

  static void _sendHls() {
    _commands?.send(('hls', hls, hlsMaxHeight, hlsHevc, hlsMaxBandwidth));
    // Encendido, se le pregunta al aparato (una vez) con qué puede.
    if (hls && !_deviceAsked) {
      _deviceAsked = true;
      unawaited(VideoDecoderService.deviceFacts().then((facts) {
        if (applyDevice(facts)) {
          _commands?.send(('hls', hls, hlsMaxHeight, hlsHevc, hlsMaxBandwidth));
        }
      }).catchError((_) {}));
    }
  }

  static bool _deviceAsked = false;

  /// Ajusta los límites de calidad a lo que declara el aparato ([facts], la
  /// lista de decodificadores que ya usa la app para elegir decodificador):
  /// HEVC solo si tiene uno por hardware. El alto se queda en 1080: esa lista
  /// no dice hasta qué tamaño llega cada decodificador, así que 4K no se
  /// puede dar por declarado. Sin datos no cambia nada (1080, sin HEVC).
  /// Verdadero si ha cambiado algo.
  static bool applyDevice(DeviceVideoFacts? facts) {
    if (facts == null || facts.decoders.isEmpty) return false;
    final hevc = facts.decoders
        .any((d) => d.hardware && d.mime.toLowerCase() == 'video/hevc');
    if (hevc == hlsHevc) return false;
    hlsHevc = hevc;
    return true;
  }

  /// Dirección con la que abrir el canal [url]: la del relevo, o la misma si
  /// no le toca (apagado, no es HTTP, ya se vio que no es un flujo continuo…).
  static int _owners = 0;

  /// Un número por reproductor, para que al cerrarse corte solo lo suyo.
  static int newOwner() => ++_owners;

  /// El último número dado.
  @visibleForTesting
  static int get lastOwner => _owners;

  /// [owner]: el reproductor que lo va a abrir ([newOwner]).
  static String urlFor(String url, {int owner = 0}) {
    final commands = _commands, base = _base;
    if (!_enabled || commands == null || base == null) return url;
    if (_direct.contains(url)) return url;
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return url;
    }
    if (uri.host == '127.0.0.1' || uri.host == 'localhost') {
      if (!allowLoopback) return url;
    }
    if (!_continuous(uri) && !(hls && _list(uri))) return url;
    final id = _ids[url] ??= _ids.length + 1;
    commands.send(('silence', silence.inMilliseconds));
    _sendHls();
    _sendRing();
    commands.send(('open', id, url, agent, owner));
    final local = '$base/$id/c.ts';
    _locals[local] = url;
    return local;
  }

  /// Se va a abrir otro canal, o se cierra el reproductor: se corta YA la
  /// conexión con el proveedor del canal que hubiera, sin esperar a que el
  /// reproductor suelte la suya. Así la siguiente nunca coincide con ella.
  ///
  /// Un canal con una grabación `keepAlive` en marcha no se corta: solo se
  /// queda sin reproductor y sigue grabando.
  static void closeAll() => _commands?.send('close');

  /// Guarda en disco lo último entregado de cada canal que se abra desde
  /// ahora: los últimos [window], sin pasar de [maxBytes], en [directory] (la
  /// elige la app: una carpeta de caché solo para esto; el relevo borra de
  /// ahí los restos de otras ejecuciones). Con eso [startRecording] puede
  /// empezar por lo ya visto (`backlog`), y [kept] dice cuánto hay.
  ///
  /// `Duration.zero` lo apaga (como de fábrica): el directo no escribe nada.
  /// Se apaga solo, y lo dice con `anillo` (`motivo`: `espacio`, `lento` o
  /// `error`), si en la unidad quedan menos de [reserveBytes], el disco no da
  /// abasto o falla; el canal sigue igual.
  static void keepBack(Duration window,
      {required String directory,
      required int maxBytes,
      required int reserveBytes}) {
    _ring = window <= Duration.zero
        ? null
        : (directory, window.inMilliseconds, maxBytes, reserveBytes);
    _sendRing();
  }

  static (String, int, int, int)? _ring;

  static void _sendRing() {
    final ring = _ring;
    _commands?.send(ring == null
        ? const ('ring', '', 0, 0, 0, 0, 0, null, 0)
        : (
            'ring',
            ring.$1,
            ring.$2,
            ring.$3,
            ring.$4,
            ringChunkBytes,
            ringChunkMs,
            ringFreeBytes,
            ringReadDelayMs,
          ));
  }

  /// De cuánto es cada trozo del anillo (lo primero que se cumpla).
  @visibleForTesting
  static int ringChunkBytes = 4 << 20, ringChunkMs = 10000;

  /// Las pruebas dicen cuánto queda libre en la unidad del anillo.
  @visibleForTesting
  static int? ringFreeBytes;

  /// Las pruebas hacen lenta la lectura de lo guardado (una unidad lenta).
  @visibleForTesting
  static int ringReadDelayMs = 0;

  /// El tope más pequeño que admite `maxPartBytes`: por debajo, las partes
  /// serían más cortas que los trozos en los que se parte.
  static int minPartBytes = 64 << 20;

  /// Cuánto hay guardado del canal [url] ahora mismo (cero: nada, o el anillo
  /// está apagado).
  static Future<Duration> kept(String url) async {
    final answer = await _ask(('kept', url));
    return Duration(milliseconds: answer is int ? answer : 0);
  }


  /// El reproductor [owner] se cierra: se corta el canal que abrió ÉL. Si otro
  /// reproductor ya abrió el suyo (este se cerró tarde), ese no se toca. Como
  /// [closeAll], no corta un canal con una grabación `keepAlive`.
  static void closeOwner(int owner) => _commands?.send(('close', owner));

  /// Empieza a copiar a [path] lo que sale hacia el reproductor del canal [url]
  /// (su dirección de verdad): el mismo TS continuo, ya empalmado, sin los
  /// paquetes de latido. Se escribe en el aislado del relevo y nunca frena la
  /// imagen: si el disco no da abasto, lo que se corta es la grabación.
  ///
  /// Para sola, y lo dice con `grabación fin` (`motivo`: `espacio`, `error`,
  /// `lento`, `canal` o `proveedor`; `bytes`; `ms`), cuando en la unidad quedan
  /// menos de [reserveBytes] libres, falla la escritura, el disco va lento, el
  /// canal se cierra o se cambia (sin [keepAlive]) o el proveedor no vuelve.
  ///
  /// [backlog]: con lo ya visto guardado ([keepBack]), el archivo empieza por
  /// lo de hace ese rato (en la imagen completa guardada más cercana por
  /// detrás; si hay menos, por lo más antiguo que haya) y sigue con lo nuevo
  /// sin costura. Sin nada guardado, se graba desde ahora.
  ///
  /// [keepAlive]: la grabación no muere con el reproductor. Cuando se va
  /// (cierre, otro canal, una pausa larga) el canal sigue con su única
  /// conexión, grabando solo, y al pedir otra vez el mismo canal ([urlFor]) el
  /// reproductor se engancha a él sin abrir otra. Sin proveedor insiste hasta
  /// [giveUpAfter] seguidos sin datos y entonces acaba con `proveedor`.
  ///
  /// [open]: si el canal no está abierto, lo abre el relevo, sin reproductor
  /// (una grabación programada), como lo abriría él ([agent]). Implica
  /// [keepAlive].
  ///
  /// [maxPartBytes] (0: sin tope): ningún archivo pasa de ahí. Antes de
  /// llegar, el relevo sigue solo en otro (como [rotateRecording]), llamado
  /// como [path] con `.partNNN` antes de la extensión (`a.ts`, `a.part002.ts`,
  /// `a.part003.ts`…), y lo dice con `grabación parte`. Para unidades FAT32,
  /// que no admiten archivos de 4 GB.
  ///
  /// Falso si ese canal no pasa por el relevo, no está abierto (sin [open]) o
  /// el proveedor no da vídeo (con [open]), si no se pudo crear el archivo o
  /// si ya hay otra grabación (una a la vez). [path] lo elige la app: nunca
  /// llega por HTTP.
  static Future<bool> startRecording(String url, String path,
      {required int reserveBytes,
      Duration backlog = Duration.zero,
      bool keepAlive = false,
      bool open = false,
      Duration giveUpAfter = const Duration(minutes: 10),
      int maxPartBytes = 0,
      @visibleForTesting int? freeBytes}) async {
    // Con `open` la conexión se toma ya: que conste desde ahora.
    final before = _taping;
    if (open && before == null) _taping = (url, path);
    _sendRing();
    _sendHls();
    final answer = await _ask(
        (
          'rec',
          url,
          path,
          reserveBytes,
          freeBytes,
          keepAlive || open,
          open,
          giveUpAfter.inMilliseconds,
          agent,
          maxPartBytes <= 0
              ? 0
              : (maxPartBytes < minPartBytes ? minPartBytes : maxPartBytes),
          backlog.inMilliseconds,
        ),
        // Abrir con el proveedor tarda lo suyo.
        within: recordingPatience ?? Duration(seconds: open ? 30 : 10));
    // Sin respuesta a tiempo: que no empiece después, cuando aquí ya se ha
    // dicho que no. Un `false` es que no hay grabación ni conexión suya.
    if (answer == null) _commands?.send(('reccancel', url, path));
    if (answer == true) {
      _taping = (url, path);
    } else if (before == null && _taping == (url, path)) {
      _taping = null;
    }
    return answer == true;
  }

  /// Lo que se graba, visto desde aquí: por si el aislado se muere.
  static (String, String)? _taping;

  /// El relevo está grabando el canal [url] (lo último que se sabe aquí, sin
  /// preguntar al aislado). Mientras sea así, el relevo tiene abierta la
  /// conexión de ese canal: nadie más debe abrir otra con el proveedor (ni
  /// para preguntarle por qué falla).
  static bool isRecording(String url) => _taping?.$1 == url;

  /// Cierra el archivo. Devuelve los bytes escritos (0: nada que guardar). Si
  /// el canal grababa sin reproductor, se cierra también su conexión. Vale
  /// también con la grabación aún arrancando ([startRecording] sin contestar):
  /// la cancela, y aquella devuelve `false`.
  static Future<int> stopRecording(String url) async {
    final answer = await _ask(('recstop', url), within: stopPatience);
    if (answer is int) {
      if (_taping?.$1 == url) _taping = null;
      _closing.remove(url);
      return answer;
    }
    // Sin respuesta a tiempo: el relevo sigue cerrando, y la conexión con el
    // proveedor sigue abierta hasta que lo diga (`recdone`).
    if (_taping?.$1 == url) _closing.add(url);
    return 0;
  }

  /// Lo que se espera a que el relevo cierre el archivo: más de lo que puede
  /// tardar (30 s de copia de lo ya visto, 5 s de cola y el cierre).
  @visibleForTesting
  static Duration stopPatience = const Duration(seconds: 60);

  /// Canales cuya parada no contestó a tiempo: siguen contando como grabando
  /// hasta que el relevo suelte de verdad la conexión.
  static final _closing = <String>{};

  /// Sigue grabando el canal [url] en otro archivo, [nextPath], sin cerrar la
  /// conexión ni perder nada: el cambio se hace en la siguiente imagen
  /// completa, y el archivo nuevo empieza por las tablas (se abre solo). Para
  /// partir una grabación larga (FAT32 no admite archivos de 4 GB). Cuando se
  /// ha cambiado lo dice `grabación parte` (`path`: el que se cierra, sus
  /// `bytes`, `siguiente`). Falso si ese canal no se está grabando; verdadero
  /// es que se ha aceptado, no que ya se haya cambiado (eso lo dice el aviso).
  static Future<bool> rotateRecording(String url, String nextPath) async =>
      await _ask(('recturn', url, nextPath)) == true;

  /// Un identificador del canal [url] que se puede apuntar: el número que le
  /// da el relevo en esta ejecución (`c1`, `c2`…). No se saca de la dirección
  /// ni dice nada de ella, y no vale de una ejecución a otra. Lo llevan los
  /// avisos que van al registro.
  static String channelKey(String url) =>
      'c${_ids[url] ??= _ids.length + 1}';

  /// Lo que se está grabando ahora mismo, o `null`.
  static Future<LiveRecording?> recording() async {
    final answer = await _ask('recinfo');
    if (answer
        case (
          final String url,
          final String path,
          final int bytes,
          final int ms,
          final bool keepAlive,
          final bool listening,
          final bool retrying
        )) {
      return (
        url: url,
        path: path,
        bytes: bytes,
        ms: ms,
        keepAlive: keepAlive,
        listening: listening,
        retrying: retrying,
      );
    }
    return null;
  }

  static Future<Object?> _ask(Object question,
      {Duration within = const Duration(seconds: 10)}) async {
    final commands = _commands;
    if (commands == null) return null;
    final reply = ReceivePort();
    try {
      commands.send((reply.sendPort, question));
      return await reply.first.timeout(within);
    } catch (_) {
      return null;
    } finally {
      reply.close();
    }
  }

  /// La dirección de verdad de una del relevo (o la misma).
  static String original(String uri) => _locals[uri] ?? uri;

  /// Las pruebas lo encienden o lo apagan sin pasar por los ajustes.
  @visibleForTesting
  static bool? forced;

  /// Las pruebas sirven el canal desde esta misma máquina.
  @visibleForTesting
  static bool allowLoopback = false;

  /// Las pruebas acortan lo que se espera la respuesta a [startRecording].
  @visibleForTesting
  static Duration? recordingPatience;

  /// El aislado se muere sin avisar (una prueba).
  @visibleForTesting
  static void crash() => _isolate?.kill(priority: Isolate.immediate);

  @visibleForTesting
  static Future<void> stop() async {
    _taping = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _commands = null;
    _base = null;
    _starting = null;
    _port?.close();
    _ids.clear();
    _locals.clear();
    _direct.clear();
  }

  // ------------------------------------------------------------- aislado ---

  static Future<void> _main(SendPort main) async {
    final random = Random.secure();
    final secret = [
      for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16)
    ].join();
    final sessions = <int, (String, String, int)>{};
    final direct = <String>{};
    final live = <_Channel>[];
    void drop() => live.removeWhere((c) => c._gone);
    _otherKeeps = (channel) =>
        live.any((c) => !identical(c, channel) && c._keeps);
    final commands = ReceivePort();
    commands.listen((message) {
      if (message
          case ('open', final int id, final String url, final String a, final int o)) {
        sessions[id] = (url, a, o);
      } else if (message case ('silence', final int ms)) {
        _silenceMs = ms;
      } else if (message
          case (
            'hls',
            final bool on,
            final int height,
            final bool hevc,
            final int bandwidth
          )) {
        _hlsOn = on;
        _hlsLimits = (maxHeight: height, hevc: hevc, maxBandwidth: bandwidth);
      } else if (message
          case (
            'ring',
            final String dir,
            final int window,
            final int max,
            final int reserve,
            final int chunk,
            final int chunkMs,
            final int? free,
            final int readDelay
          )) {
        final next = window <= 0
            ? null
            : (dir, window, max, reserve, chunk, chunkMs, free, readDelay);
        if (next != _ringSetup) {
          final before = _ringSetup;
          _ringSetup = next;
          // Lo que se guardaba era de la otra forma (o ya no se guarda): fuera.
          for (final c in live) {
            if (c._recCatch != null) continue; // una grabación copia de él
            c._ring?.dispose();
            c._ring = null;
            c._ringTried = false;
          }
          // Y los restos de otra ejecución.
          for (final root in {before?.$1, next?.$1}.whereType<String>()) {
            unawaited(TsRing.sweep(root));
          }
        }
      } else if (message case (final SendPort reply, ('kept', final String url))) {
        var ms = 0;
        for (final c in live) {
          if (c.url == url && !c._gone) ms = c._ring?.keptMs ?? 0;
        }
        reply.send(ms);
      } else if (message case ('close', final int owner)) {
        for (final channel in live.toList()) {
          if (channel.owner == owner) channel._release('cierre');
        }
        drop();
      } else if (message
          case (
            final SendPort reply,
            (
              'rec',
              final String url,
              final String path,
              final int reserve,
              final int? free,
              final bool keep,
              final bool openIt,
              final int giveUp,
              final String agent,
              final int maxPart,
              final int backlog
            )
          )) {
        drop();
        // Una a la vez.
        if (live.any((c) => c._recording)) return reply.send(false);
        _Channel? channel;
        for (final c in live) {
          if (c.url == url) channel = c;
        }
        if (channel != null) {
          final found = channel;
          // Aún abriéndose: se espera a saber si hay canal. Con un testigo:
          // si mientras tanto se pide parar, o quien pidió deja de esperar,
          // no llega a empezar.
          final token = found._pendingRec = Object();
          found._pendingPath = path;
          unawaited(found._ready.future.then((ok) {
            final still = identical(found._pendingRec, token);
            if (still) found._pendingRec = null;
            return ok && still
                ? found.startRecording(path, reserve, free,
                    keep: keep,
                    giveUp: giveUp,
                    maxPart: maxPart,
                    backlog: backlog)
                : false;
          })
              .then(reply.send, onError: (_) => reply.send(false)));
        } else if (openIt && !direct.contains(url)) {
          // Nadie lo tiene abierto: lo abre el relevo, sin reproductor.
          final alone = _Channel(url, agent, main, direct, 0);
          live.add(alone);
          var told = false;
          void tell(bool ok) {
            if (!told) reply.send(ok);
            told = true;
          }

          unawaited(alone
              .runAlone(path, reserve, free, giveUp, maxPart, tell)
              .catchError((_) {})
              .whenComplete(() {
            tell(false);
            alone._end();
            live.remove(alone);
          }));
        } else {
          reply.send(false);
        }
      } else if (message case (final SendPort reply, ('recstop', final String url))) {
        _Channel? channel;
        for (final c in live) {
          if (c.url == url) channel = c;
        }
        if (channel == null) {
          reply.send(0);
        } else if (channel._alone) {
          // Aún arrancando: no llega a grabar, y se cierra su conexión.
          channel._end();
          reply.send(0);
        } else if (channel._pendingRec != null) {
          // Esperando a que el canal abra para empezar: ya no.
          channel._pendingRec = null;
          reply.send(0);
        } else {
          unawaited(channel
              .stopRecording(null)
              .then(reply.send, onError: (_) => reply.send(0))
              .whenComplete(() => main.send(('recdone', url))));
        }
      } else if (message case ('reccancel', final String url, final String path)) {
        // Quien pidió grabar ya no espera: nada de esto puede quedar vivo.
        for (final c in live.toList()) {
          if (c.url != url) continue;
          if (c._alone) {
            c._end();
          } else if (c._pendingRec != null && c._pendingPath == path) {
            c._pendingRec = null;
          } else if (c._recPath == path && c._recStarting) {
            c._recCancel = true;
          } else if (c._recPath == path && c._rec != null) {
            unawaited(c.stopRecording(null).then((_) async {
              try {
                await File(path).delete();
              } catch (_) {}
            }));
          }
        }
        drop();
      } else if (message
          case (final SendPort reply, ('recturn', final String url, final String next))) {
        var ok = false;
        for (final c in live) {
          if (c.url == url && c._taping) ok = c.rotate(next);
        }
        reply.send(ok);
      } else if (message case (final SendPort reply, 'recinfo')) {
        Object? info;
        for (final c in live) {
          if (c._rec != null && !c._gone) info = c._info;
        }
        reply.send(info);
      } else if (message == 'close') {
        for (final channel in live.toList()) {
          channel._release('cierre');
        }
        drop();
      }
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    main.send((commands.sendPort, server.port, secret));
    server.listen((request) {
      final parts = request.uri.pathSegments;
      final session = parts.length == 3 && parts[0] == secret
          ? sessions[int.tryParse(parts[1])]
          : null;
      if (session == null || request.method != 'GET') {
        request.response.statusCode = HttpStatus.notFound;
        unawaited(request.response.close().catchError((_) {}));
        return;
      }
      // El canal que se pide ya está vivo porque se graba: el reproductor se
      // engancha a él. Ni una conexión más con el proveedor por ese canal.
      _Channel? same;
      for (final c in live) {
        if (c.url == session.$1 && c._keeps) same = c;
      }
      // Antes de abrir nada con el proveedor se cierra TODO lo anterior: el
      // mismo canal que se recarga, o el canal del que se viene al zapear, que
      // el reproductor aún no ha soltado. Nunca dos conexiones a la vez (hay
      // cuentas que van al límite). Lo único que sigue es un canal que se
      // graba: ese solo se queda sin reproductor.
      for (final previous in live.toList()) {
        if (!identical(previous, same)) previous._release('cierre');
      }
      drop();
      if (same != null) {
        unawaited(same.attach(request, session.$3).catchError((_) {}));
        return;
      }
      // Ya se vio que no es un flujo continuo (una lista HLS, que FFmpeg
      // vuelve a pedir por aquí): directo, sin preguntar otra vez al proveedor.
      if (direct.contains(session.$1)) {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, session.$1);
        unawaited(request.response.close().catchError((_) {}));
        return;
      }
      final channel = _Channel(
          session.$1, session.$2, main, direct, session.$3, 'c${parts[1]}');
      live.add(channel);
      unawaited(channel.run(request).catchError((_) {}).whenComplete(() {
        // No llegó a abrir (un rechazo, una página…): quien esperaba a saberlo.
        if (!channel._ready.isCompleted) channel._ready.complete(false);
        live.remove(channel);
      }));
    });
  }
}

/// Cómo se guarda lo ya visto (dentro del aislado), o `null` si no se guarda:
/// carpeta, ventana (ms), tope, margen libre, tamaño y duración de cada trozo
/// y, en pruebas, lo que queda libre.
(String, int, int, int, int, int, int?, int)? _ringSetup;

/// ¿Hay OTRO canal vivo porque se graba? (Dentro del aislado.)
bool Function(_Channel channel)? _otherKeeps;

/// Un canal abierto por el reproductor.
/// Lo que se aguanta una conexión abierta por la que no llega nada (dentro
/// del aislado; lo manda [LiveRelay.silence]).
var _silenceMs = LiveRelay.silenceDefault;

/// Los canales HLS pasan por el relevo (dentro del aislado; lo manda
/// [LiveRelay.hls]), y hasta dónde llega el aparato.
var _hlsOn = false;
HlsLimits _hlsLimits = (maxHeight: 1080, hevc: false, maxBandwidth: 0);

class _Channel {
  _Channel(this.url, this.agent, this.main, this.direct, this.owner,
      [this.key = '']);

  /// El identificador del canal que se puede apuntar ([LiveRelay.channelKey]).
  final String key;

  /// El reproductor que lo abrió (o el último que se enganchó).
  int owner;

  /// Direcciones que resultaron no ser un flujo continuo.
  final Set<String> direct;

  final String url, agent;
  final SendPort main;

  /// Lo que se espera a que el proveedor conteste al abrir: como el
  /// reproductor cuando habla con él directamente.
  static const _patience = Duration(seconds: 5);

  /// Esperas antes de cada intento de reponer la conexión. Si no sale, el
  /// flujo se acaba y manda el reintento de siempre.
  static const _retries = [0, 1, 2];

  HttpClient? _client;
  Socket? _down;
  bool _gone = false;
  int _sent = 0;
  late final _splicer = TsSplicer(onEvent: _note);
  late var _fields = _probe();

  TsFieldProbe _probe() => TsFieldProbe((interlaced, data) =>
      main.send(('fields', owner, url, interlaced, data)));

  /// Mira lo que llega del proveedor, tal cual. Nunca estorba a la entrega.
  void _look(Uint8List chunk) {
    try {
      _fields.add(chunk);
    } catch (_) {}
  }

  void _note(String event, Map<String, Object> data) {
    // Se acaba con otra conexión de la cuenta abierta por una grabación: que
    // la app lo sepa (puede ser por eso).
    if (event == 'fin' && (_otherKeeps?.call(this) ?? false)) {
      data = {...data, 'grabando': 1};
    }
    main.send(('event', event, data));
  }

  /// Se sabe ya si hay canal (verdadero) o se acabó sin llegar a abrir.
  final _ready = Completer<bool>();

  /// Una grabación pedida con el canal aún abriéndose, y su archivo.
  Object? _pendingRec;
  String _pendingPath = '';

  /// Un aviso de la grabación, con de qué canal es.
  /// Siempre con `url` y `path`: quien lo oye descarta así lo que sea de otra.
  void _tell(String event, [Map<String, Object> data = const {}]) => main.send(
      ('rec', 'grabación $event', {'url': url, 'path': _recPath, ...data}));

  /// Un cliente nuevo para hablar con el proveedor, con el anterior cerrado.
  HttpClient _newClient() {
    _client?.close(force: true);
    final client = _client = HttpClient()
      ..userAgent = agent
      ..autoUncompress = false
      ..connectionTimeout = _patience
      // Como el reproductor, que no comprueba el certificado.
      ..badCertificateCallback = (_, __, ___) => true;
    // Con HLS encendido, toda conexión del canal pasa por la comprobación de
    // red, desde la primera (que fija de qué red es el origen).
    if (_hlsOn) client.connectionFactory = (_net ??= HlsNet()).connect;
    return client;
  }

  /// A dónde puede conectarse el canal (solo con HLS encendido).
  HlsNet? _net;

  // --------------------------------------------------------------- HLS ---

  /// El canal es una lista HLS y el relevo hace de cliente (R4).
  HlsSource? _hls;

  /// De dónde vino al final lo que se abrió (tras las redirecciones), y las
  /// galletas que se pusieron por el camino.
  Uri? _openedAt;
  final _openCookies = <(Uri, List<Cookie>)>[];

  /// Lee el resto de la lista que ha contestado el proveedor y arranca el
  /// cliente HLS. Devuelve el flujo seguido, un [HlsUnsupported] (que lo abra
  /// el reproductor), o `null`/un código si el proveedor falla.
  Future<Object?> _hlsBegin(HttpClientResponse first,
      StreamIterator<List<int>> input, Uint8List start, bool ended) async {
    final body = BytesBuilder(copy: false)..add(start);
    final whole = Stopwatch()..start();
    try {
      while (!ended &&
          body.length <= HlsPlaylist.maxBytes &&
          await input.moveNext().timeout(_patience)) {
        body.add(input.current);
        // Una lista servida a goteo no tiene al canal esperando sin fin.
        if (whole.elapsed > HlsSource.listPatience) return null;
      }
    } catch (_) {
      return null;
    }
    if (body.length > HlsPlaylist.maxBytes) {
      return const HlsUnsupported('ilegible');
    }
    final asked = Uri.parse(url);
    final from = _openedAt ?? asked;
    final hls = HlsSource(
      url: asked,
      client: () => _client!,
      net: _net ??= HlsNet(),
      note: _note,
      limits: _hlsLimits,
      isTs: (bytes) => _isTs('', bytes),
    );
    for (final (setter, cookies) in _openCookies) {
      for (final c in cookies) {
        hls.keepCookie(setter.host, c.name, c.value, c.domain);
      }
    }
    hls.keepCookies(from, first);
    final begun = await hls.start(
        utf8.decode(body.takeBytes(), allowMalformed: true), from);
    if (begun is! Stream<List<int>>) return begun;
    _hls = hls;
    // Cada trozo puede traer sus contadores desde cero: aguas abajo van
    // siempre seguidos.
    _splicer.renumber();
    return _marked(begun);
  }

  /// Otra sesión del cliente HLS (hace de «otra conexión»).
  Future<Object?> _hlsOpen(HlsSource hls) async {
    _newClient();
    final clock = Stopwatch()..start();
    final got = await hls.reopen();
    if (_gone) return null;
    if (got is HlsUnsupported && got.why == 'destino') {
      // Quiere ir adonde no puede: se acaba, y NO se manda al reproductor a
      // abrirlo por su cuenta (pediría esas mismas direcciones).
      _client?.close(force: true);
      _note('fin', const {'motivo': 'destino'});
      _end();
      return null;
    }
    if (got is HlsUnsupported) {
      // La lista ha pasado a ser algo que el relevo no cubre: el canal se
      // acaba aquí y, al recargar, lo abre el reproductor.
      _client?.close(force: true);
      direct.add(url);
      main.send(('direct', url));
      _note('directo', {'motivo': 'hls_${got.why}', 'canal': key});
      _end();
      return null;
    }
    _note('abre', {
      'estado': got is Stream<List<int>>
          ? 200
          : got is int
              ? got
              : 'fallo',
      'ms': clock.elapsedMilliseconds,
    });
    if (got is Stream<List<int>>) return _marked(got);
    _client?.close(force: true);
    return got;
  }

  /// Las señales del cliente HLS que van entre los datos se le dan al
  /// empalmador en su sitio, y no siguen.
  Stream<List<int>> _marked(Stream<List<int>> source) => source.where((data) {
        if (identical(data, HlsSource.jumpTag)) {
          _splicer.jump('hls');
        } else if (identical(data, HlsSource.jumpGap)) {
          _splicer.jump('hueco');
        } else if (identical(data, HlsSource.mend)) {
          _splicer.mend();
        } else {
          return true;
        }
        return false;
      });

  /// Abre con el proveedor. La respuesta, su código si no es 200, o `null` si
  /// no contesta.
  Future<Object?> _open() async {
    if (_hls case final hls?) return _hlsOpen(hls);
    final client = _newClient();
    final clock = Stopwatch()..start();
    // Dónde se va el tiempo de abrir, por conexión (la redirección abre otra):
    // conectar (con resolver el nombre, una sola vez: lo hace la conexión) y
    // lo que calla el proveedor después.
    final connect = <int>[];
    // Con HLS encendido conecta la comprobación de red del canal (la misma
    // medida, por encima de ella).
    final guard = _hlsOn ? (_net ??= HlsNet()) : null;
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      final host = proxyHost ?? uri.host;
      final port = proxyPort ?? uri.port;
      final step = Stopwatch()..start();
      final Future<ConnectionTask<Socket>> task = guard != null
          ? guard.connect(uri, proxyHost, proxyPort)
          : uri.isScheme('https') && proxyHost == null
              ? SecureSocket.startConnect(host, port,
                  // Como el reproductor, que no comprueba el certificado.
                  onBadCertificate: (_) => true)
              : Socket.startConnect(host, port);
      final started = await task;
      unawaited(started.socket.then(
          (_) => connect.add(step.elapsedMilliseconds),
          onError: (_) {}));
      return started;
    };
    Map<String, Object> phases() {
      final spent = connect.fold(0, (a, b) => a + b);
      return {
        if (connect.isNotEmpty) 'conexion_ms': connect.join('+'),
        'espera_ms': (clock.elapsedMilliseconds - spent).clamp(0, 1 << 30),
      };
    }

    try {
      var at = Uri.parse(url);
      var hops = 0;
      _openCookies.clear();
      HttpClientResponse response;
      // A mano, la cadena de redirecciones entera tiene el mismo plazo que
      // cuando las sigue el cliente solo: el de la respuesta.
      final seen = {at.toString()};
      Stopwatch? chain;
      Duration left() {
        final since = chain;
        if (since == null) return _patience;
        final ms = _patience.inMilliseconds - since.elapsedMilliseconds;
        if (ms <= 0) throw TimeoutException('redirecciones');
        return Duration(milliseconds: ms);
      }

      while (true) {
        final call = await client.getUrl(at).timeout(left());
        // Con HLS encendido las redirecciones se siguen a mano: así no se
        // pierden las galletas que ponga el proveedor al redirigir, que los
        // trozos pueden necesitar.
        if (_hlsOn) call.followRedirects = false;
        call.headers
          ..removeAll(HttpHeaders.acceptEncodingHeader)
          ..set(HttpHeaders.acceptHeader, '*/*');
        chain ??= Stopwatch()..start();
        response = await call.close().timeout(left());
        if (!_hlsOn || !response.isRedirect) break;
        final location = response.headers.value(HttpHeaders.locationHeader);
        // Como cuando las sigue el cliente solo: sin destino, con demasiados
        // saltos o en bucle, es un fallo (no un 3xx para el reproductor).
        if (location == null || hops >= HlsSource.maxRedirects) {
          throw const HttpException('redirección sin salida');
        }
        try {
          _openCookies.add((at, response.cookies.toList()));
        } catch (_) {}
        await response.drain<void>().timeout(left()).catchError((_) {});
        at = at.resolve(location);
        if (!seen.add(at.toString())) {
          throw const HttpException('redirección en bucle');
        }
        hops++;
      }
      for (final hop in response.redirects) {
        at = at.resolve(hop.location.toString());
      }
      _openedAt = at;
      // Dónde se va el tiempo de abrir, sin nombres ni direcciones.
      _note('abre', {
        'estado': response.statusCode,
        'ms': clock.elapsedMilliseconds,
        'conexiones': response.redirects.length + hops + 1,
        ...phases(),
      });
      if (response.statusCode != HttpStatus.ok) {
        final code = response.statusCode;
        // Qué dice al rechazar: las primeras líneas, y se cierra.
        _respond(await RawResponse.read(response,
            asked: url, within: const Duration(seconds: 2)));
        client.close(force: true);
        return code;
      }
      return response;
    } catch (_) {
      _note('abre', {
        'estado': 'fallo',
        'ms': clock.elapsedMilliseconds,
        ...phases(),
      });
      client.close(force: true);
      return null;
    }
  }

  /// Lo que ha contestado el proveedor en vez del canal, para quien lo sepa
  /// contar. Va tal cual: lo enmascara quien lo recibe, antes de guardarlo.
  void _respond(RawResponse raw) =>
      _note('respuesta', raw.toMessage()..['url'] = url);

  Future<void> run(HttpRequest request) async {
    // El motor ya ha llamado: lo que tardó en arrancar queda medido fuera.
    _note('pide', const {});
    final first = await _open();
    final answer = request.response;
    if (first is! HttpClientResponse) {
      if (first == null && (_net?.blocked ?? false)) {
        // La propia dirección del canal redirige adonde el relevo no va.
        _note('fin', const {'motivo': 'destino'});
        answer.statusCode = HttpStatus.badGateway;
        return answer.close();
      }
      answer.statusCode = first is int ? first : HttpStatus.gatewayTimeout;
      return answer.close();
    }
    // ¿Es un flujo continuo? Por el tipo y por cómo empieza.
    final input = StreamIterator<List<int>>(first);
    final head = BytesBuilder(copy: false);
    final type = first.headers.contentType?.mimeType.toLowerCase() ?? '';
    var ended = false, mute = false;
    try {
      while (head.length < TsSplicer.packet * 4) {
        if (!await input.moveNext().timeout(_patience)) {
          ended = true;
          break;
        }
        head.add(input.current);
      }
    } on TimeoutException {
      ended = true;
      mute = true; // contestó 200 y luego calló: no es «sin contenido»
    } catch (_) {
      ended = true;
    }
    final start = head.takeBytes();
    String? hlsWhy;
    if (_hlsOn && HlsPlaylist.looksLike(type, start)) {
      final begun = await _hlsBegin(first, input, start, ended);
      if (begun is Stream<List<int>>) {
        answer.headers
          ..contentType = ContentType('video', 'mp2t')
          ..chunkedTransferEncoding = false;
        answer.persistentConnection = false;
        final down = _down = await answer.detachSocket();
        _hear(down);
        if (!_ready.isCompleted) _ready.complete(true);
        _note('activo', const {});
        _beat();
        return _serve(StreamIterator<List<int>>(begun), false);
      }
      if (begun is! HlsUnsupported) {
        // La lista sí, pero lo siguiente (la de la calidad, el primer trozo)
        // no: como cuando el proveedor no contesta.
        await input.cancel().catchError((_) {});
        _client?.close(force: true);
        _note('fin', const {'motivo': 'hls_sin_respuesta'});
        answer.statusCode = begun is int ? begun : HttpStatus.gatewayTimeout;
        return answer.close();
      }
      if (begun.why == 'destino') {
        // La lista lleva adonde el relevo no va. Tampoco se manda al
        // reproductor a abrirla por su cuenta: pediría esas mismas
        // direcciones y el bloqueo no serviría de nada.
        await input.cancel().catchError((_) {});
        _client?.close(force: true);
        _note('fin', const {'motivo': 'destino'});
        answer.statusCode = HttpStatus.badGateway;
        return answer.close();
      }
      hlsWhy = 'hls_${begun.why}';
    }
    if (!_isTs(type, start)) {
      await input.cancel();
      _client?.close(force: true);
      final kind = ResponseText.kind(type, start);
      if (start.isEmpty && mute) {
        // 200 y, en 5 s, ni un byte, con la conexión aún abierta: el proveedor
        // va lento o está colgado. Es una espera, no una respuesta: se trata
        // como cuando no contesta (504 y que reintente).
        _note('fin', const {'motivo': 'mudo'});
        answer.statusCode = HttpStatus.gatewayTimeout;
        return answer.close();
      }
      if (start.isEmpty) {
        // 200 y cierra sin nada: ni se sabe qué es ni hay qué dar. No se manda
        // al reproductor a probar por su cuenta (otra conexión): que reintente.
        _respond(RawResponse.of(first, asked: url, body: const []));
        _note('fin', const {'motivo': 'vacio'});
        answer.statusCode = HttpStatus.gatewayTimeout;
        return answer.close();
      }
      if (kind == ResponseKind.web || kind == ResponseKind.json) {
        // Una página o un JSON: no es el canal, y el reproductor tampoco lo
        // iba a poder leer. Se apunta lo que dice y no se le manda a pedirlo
        // otra vez por su cuenta (sería otra conexión de la cuenta). Lo que no
        // sea claramente eso (una lista sin cabecera, un DASH, un texto, otro
        // contenedor) sigue el camino de siempre: lo abre el reproductor.
        _respond(RawResponse.of(first, asked: url, body: start));
        _note('fin', {'motivo': 'no_es_video', 'clase': kind.name});
        answer.statusCode = HttpStatus.badGateway;
        return answer.close();
      }
      // Un 200 sin nada dentro no dice qué es: que se vuelva a mirar.
      if (start.isNotEmpty) {
        direct.add(url);
        main.send(('direct', url));
      }
      // Con de qué canal es (sin su dirección: esto se apunta): quien lo oye
      // descarta así el tardío de otro.
      _note('directo', {
        'motivo': hlsWhy ?? (type.isEmpty ? 'no_es_ts' : type),
        'canal': key,
      });
      answer.statusCode = HttpStatus.found;
      answer.headers.set(HttpHeaders.locationHeader, url);
      return answer.close();
    }
    answer.headers
      ..contentType = ContentType('video', 'mp2t')
      ..chunkedTransferEncoding = false;
    answer.persistentConnection = false;
    final down = _down = await answer.detachSocket();
    // Callado no escribe: solo así se entera de que el reproductor se fue.
    _hear(down);
    if (!_ready.isCompleted) _ready.complete(true);
    _note('activo', const {});
    _beat();
    _look(start);
    await _send(_splicer.add(start));
    await _serve(input, ended);
  }

  /// Lo que sigue al primer tramo: hasta que el canal se acabe.
  Future<void> _serve(StreamIterator<List<int>> input, bool ended) async {
    if (!ended) await _pump(input, started: true);
    // Conexiones seguidas de las que no salió nada que entregar (una página,
    // un cierre nada más abrir): cuentan como intentos fallidos.
    var empty = 0;
    while (!_gone) {
      _splicer.cut(why: _silent ? 'silencio' : null);
      _silent = false;
      final next = await _again(empty);
      if (next == null) break;
      final before = _sent;
      await _pump(StreamIterator<List<int>>(next));
      empty = _sent > before ? 0 : empty + 1;
    }
    _end();
  }

  /// Solo así se entera de que el reproductor se fue: callado no escribe.
  void _hear(Socket down) => down.listen((_) {},
      onDone: () => _lost(down), onError: (_) => _lost(down));

  void _lost(Socket down) {
    if (identical(_down, down)) _release('cierre');
  }

  /// El canal lo abre el relevo, sin reproductor, para grabarlo. [started]:
  /// si se ha empezado a grabar.
  Future<void> runAlone(String path, int reserve, int? free, int giveUp,
      int maxPart, void Function(bool ok) started) async {
    _alone = true;
    _queued = true;
    final first = await _open();
    if (first is! HttpClientResponse || _gone) return;
    final input = StreamIterator<List<int>>(first);
    final head = BytesBuilder(copy: false);
    final type = first.headers.contentType?.mimeType.toLowerCase() ?? '';
    var ended = false;
    try {
      while (head.length < TsSplicer.packet * 4) {
        if (!await input.moveNext().timeout(_patience)) {
          ended = true;
          break;
        }
        head.add(input.current);
      }
    } catch (_) {
      ended = true;
    }
    final start = head.takeBytes();
    if (_hlsOn && !_gone && HlsPlaylist.looksLike(type, start)) {
      final begun = await _hlsBegin(first, input, start, ended);
      if (begun is Stream<List<int>> && !_gone) {
        final ok = await startRecording(path, reserve, free,
            keep: true, giveUp: giveUp, maxPart: maxPart);
        _alone = false;
        if (!ok || _gone) {
          _client?.close(force: true);
          return;
        }
        if (!_ready.isCompleted) _ready.complete(true);
        started(true);
        return _serve(StreamIterator<List<int>>(begun), false);
      }
      await input.cancel().catchError((_) {});
      _client?.close(force: true);
      _note('fin', {
        'motivo': begun is! HlsUnsupported
            ? 'hls_sin_respuesta'
            : begun.why == 'destino'
                ? 'destino'
                : 'hls_${begun.why}'
      });
      return;
    }
    if (!_isTs(type, start) || _gone) {
      await input.cancel().catchError((_) {});
      _client?.close(force: true);
      final kind = ResponseText.kind(type, start);
      if (start.isEmpty || kind == ResponseKind.web || kind == ResponseKind.json) {
        _respond(RawResponse.of(first, asked: url, body: start));
      }
      _note('fin', {'motivo': start.isEmpty ? 'vacio' : 'no_es_video'});
      return;
    }
    _look(start);
    final out = _splicer.add(start);
    final ok = await startRecording(path, reserve, free,
        keep: true, giveUp: giveUp, maxPart: maxPart);
    _alone = false;
    if (!ok || _gone) {
      await input.cancel().catchError((_) {});
      return;
    }
    if (!_ready.isCompleted) _ready.complete(true);
    started(true);
    await _send(out);
    await _serve(input, ended);
  }

  /// Un reproductor pide este canal, que ya está vivo porque se graba: se le
  /// da lo que vaya llegando, desde la siguiente imagen completa. [owner]: el
  /// canal pasa a ser suyo.
  Future<void> attach(HttpRequest request, int owner) async {
    final answer = request.response;
    answer.headers
      ..contentType = ContentType('video', 'mp2t')
      ..chunkedTransferEncoding = false;
    answer.persistentConnection = false;
    final down = await answer.detachSocket();
    // Se acabó mientras tanto: que reintente, y abrirá el suyo.
    if (!_keeps) return down.destroy();
    if (_down != null) _detach('cierre');
    this.owner = owner;
    _parked = false;
    // Cómo es el vídeo, dicho otra vez y a quien lo tiene ahora.
    _fields = _probe();
    _down = down;
    _joining = true;
    _joiner.reset();
    _hear(down);
    _note('activo', const {});
    _tell('enganche');
    _beat();
  }

  /// Sin reproductor. El canal sigue (se graba).
  void _detach(String why) {
    final down = _down;
    if (down == null) return;
    _down = null;
    _beating?.cancel();
    _beating = null;
    _joining = false;
    _queue.clear();
    _queueBytes = 0;
    _writing = false;
    down.destroy();
    _tell('sola', {'motivo': why});
  }

  /// El reproductor ya no está, o no hay qué darle: el canal se acaba, salvo
  /// que se esté grabando para seguir sin él.
  void _release(String why) => _survives ? _detach(why) : _end();

  /// El canal lo abre el relevo para grabar y aún no ha empezado.
  bool _alone = false;

  /// Con una grabación que no muere con el reproductor, lo que va hacia él
  /// espera en una cola: quien marca el paso es el proveedor, no él.
  bool _queued = false;
  final _queue = <Uint8List>[];
  int _queueBytes = 0;
  Future<void>? _draining;

  /// Lo más que se le guarda al reproductor sin que lo lea (una pausa).
  static const _listenerBacklog = 16 << 20;

  /// Recién enganchado: aún no ha pasado una imagen completa que darle.
  bool _joining = false;
  final _joiner = TsJoiner();

  /// Se está grabando (y no se está cerrando el archivo).
  bool get _taping => _rec != null && _recStopping == null;

  /// Sobrevive a que el reproductor se vaya: se graba para eso.
  bool get _survives => !_gone && (_alone || (_taping && _recKeep));

  /// Una grabación de las que mueren con el reproductor, a la que se le soltó
  /// porque no leía (una pausa): sigue hasta que vuelva a pedir el canal, o
  /// hasta que lo cierre.
  bool _parked = false;

  /// Sigue vivo sin reproductor.
  bool get _keeps => _survives || (!_gone && _taping && _parked);

  bool get _recording =>
      !_gone &&
      (_alone || _rec != null || _recStarting || _pendingRec != null);

  Object get _info => (
        url,
        _recPath,
        _recBytes,
        _recMs,
        _recKeep,
        _down != null,
        _retrying,
      );

  /// De [data], lo que se le da a quien se acaba de enganchar: nada hasta la
  /// primera imagen completa; desde ahí, con las tablas por delante.
  Uint8List _join(Uint8List data) {
    final tables = _splicer.tables;
    final at = _joiner.at(data, tables);
    if (at < 0) return Uint8List(0);
    _joining = false;
    return (BytesBuilder(copy: false)
          ..add(tables)
          ..add(Uint8List.sublistView(data, at)))
        .takeBytes();
  }

  /// A la cola del reproductor. Acaba cuando se le ha escrito todo.
  Future<void> _offer(Socket down, Uint8List data) {
    if (_taping && _queueBytes + data.length > _listenerBacklog) {
      // No lee (está en pausa): la grabación no le espera.
      if (!_recKeep) _parked = true;
      _detach('pausa');
      return Future<void>.value();
    }
    _queue.add(data);
    _queueBytes += data.length;
    return _draining ??= _drain2(down);
  }

  Future<void> _drain2(Socket down) async {
    _writing = true;
    try {
      while (_queue.isNotEmpty && identical(_down, down)) {
        final data = _queue.removeAt(0);
        down.add(data);
        await down.flush();
        if (identical(_down, down)) _queueBytes -= data.length;
      }
    } catch (_) {
      _lost(down);
    } finally {
      _draining = null;
      if (identical(_down, down)) _writing = false;
      // Otro reproductor se enganchó mientras se acababa con el anterior.
      final now = _down;
      if (now != null && !identical(now, down) && _queue.isNotEmpty) {
        _draining = _drain2(now);
      }
    }
  }

  bool _isTs(String type, Uint8List start) {
    // Por cómo empieza, no por el tipo que diga el servidor: los hay que
    // sirven un `.ts` como texto. Una lista HLS nunca empieza así.
    if (type.contains('mpegurl')) return false;
    var at = 0;
    while (at < start.length && at < TsSplicer.packet && start[at] != 0x47) {
      at++;
    }
    // Tres paquetes seguidos: un 0x47 suelto sale en cualquier parte.
    final synced = at + TsSplicer.packet * 2 < start.length &&
        start[at] == 0x47 &&
        start[at + TsSplicer.packet] == 0x47 &&
        start[at + TsSplicer.packet * 2] == 0x47;
    return synced;
  }

  /// Un paquete de relleno (PID 0x1FFF): no lleva nada, pero son bytes.
  static final _filler = Uint8List(TsSplicer.packet)
    ..fillRange(0, TsSplicer.packet, 0xff)
    ..setAll(0, const [0x47, 0x1f, 0xff, 0x10]);

  /// Lo más que se espera, latiendo, a dar con el punto donde seguir.
  static const _seekPatience = Duration(seconds: 25);

  /// A partir de cuánto sin entregar nada se avisa a la app (`espera`).
  static const waitNotice = Duration(seconds: 8);

  Timer? _beating;

  /// Mientras la sesión viva no tenga nada que entregar (se repone la
  /// conexión, se descarta lo ya entregado, o el proveedor calla un rato tras
  /// su ráfaga), al reproductor no le llega nada; a los 5 s de silencio daría
  /// la conexión por muerta y, al acabarse lo descargado, el canal por
  /// terminado. Un paquete de relleno cada poco le dice que esto sigue vivo.
  /// Con tope: si en [_seekPatience] no hay nada que darle, se acaba el flujo y
  /// manda el reintento de siempre.
  void _beat() {
    if (_beating != null) return;
    final quiet = Stopwatch()..start();
    var last = _sent;
    var waitingTold = false;
    _beating = Timer.periodic(const Duration(milliseconds: 400), (timer) {
      if (_gone) {
        timer.cancel();
        _beating = null;
        return;
      }
      // Recién enganchado y esperando una imagen completa: aún no se le da
      // nada, y el latido sí.
      if (!_joining && (_sent != last || _writing)) {
        // Ha salido algo de verdad, o hay qué dar y es el reproductor quien
        // no lo lee (una pausa): no hace falta, ni cuenta como silencio.
        last = _sent;
        quiet.reset();
        if (waitingTold) _note('vuelve', const {});
        waitingTold = false;
        return;
      }
      // Mucho rato sin nada que entregar: que la app lo sepa y avise.
      final calm = _hls?.quietMs ?? 0; // lo normal entre trozos (HLS)
      if (!waitingTold &&
          quiet.elapsed > waitNotice &&
          quiet.elapsedMilliseconds > calm) {
        waitingTold = true;
        _note('espera', {'ms': quiet.elapsedMilliseconds});
      }
      if (quiet.elapsed > _seekPatience &&
          quiet.elapsedMilliseconds > calm * 2) {
        _note('fin',
            {'motivo': _splicer.seeking ? 'sin_empalme' : 'sin_datos'});
        return _release('espera');
      }
      final down = _down;
      if (down == null || _writing) return;
      try {
        down.add(_filler);
      } catch (_) {
        _lost(down);
      }
    });
  }

  bool _writing = false;

  /// La última conexión no se cerró: se quedó callada.
  bool _silent = false;

  // Vigilante de silencio. Hay proveedores que entregan a ráfagas, con pausas
  // de varios segundos que son normales: cortar en cada una sería llamarles
  // sin parar. Por eso el umbral APRENDE y, dentro de la sesión, no se
  // perdona: cada corte que resultó no hacer falta (al reconectar el proveedor
  // dio enseguida contenido nuevo) lo sube un escalón, y nunca baja de dos
  // veces la pausa normal más larga vista.
  int _silenceLevel = 0, _needless = 0, _longestPause = 0;
  final _silenceCuts = <int>[];
  final _alive = Stopwatch()..start();

  /// Techo del umbral: el colchón de fábrica del reproductor son ~15 s.
  static const _silenceTop = 12000;
  static const _silenceSteps = [8000, _silenceTop];

  /// Cortes por silencio que no hacían falta que se toleran en una sesión:
  /// superados, el umbral se queda en el techo.
  static const _needlessMax = 4;

  /// Cortes por silencio que se permiten en un minuto. Superado, ya no se
  /// corta por silencio: decide el camino de siempre (latido y su tope).
  static const _silenceCutsPerMinute = 6;

  /// Con la conexión recién abierta aún no ha llegado nada: el primer tramo
  /// puede tardar, y eso no es un silencio.
  static const _firstChunkMs = 10000;

  int get _threshold {
    // Un canal HLS llega a trozos: entre uno y otro es normal que no haya
    // nada. De los trozos que se atascan se ocupa su cliente.
    if (_hls case final hls?) {
      final quiet = hls.quietMs;
      return quiet > _silenceTop ? quiet : _silenceTop;
    }
    final top = _silenceMs > _silenceTop ? _silenceMs : _silenceTop;
    if (_needless >= _needlessMax || _pinned) return top;
    var ms = _silenceMs;
    if (_silenceLevel > 0) {
      final step = _silenceSteps[
          (_silenceLevel - 1).clamp(0, _silenceSteps.length - 1)];
      if (step > ms) ms = step;
    }
    if (_longestPause * 2 > ms) ms = _longestPause * 2;
    return ms > top ? top : ms;
  }

  // Cuánto contenido se lleva entregado por delante del reloj de pared desde
  // que empezó el canal, por el reloj del flujo: lo más que puede tener el
  // reproductor guardado. Solo para el registro.
  int? _clock0, _wall0;

  int? get _ahead {
    final now = _splicer.clock;
    if (now == null) return null;
    final c0 = _clock0, w0 = _wall0;
    if (c0 == null || w0 == null) {
      _clock0 = now;
      _wall0 = _alive.elapsedMilliseconds;
      return 0;
    }
    var diff = (now - c0) % (1 << 33);
    if (diff > 1 << 32) diff -= 1 << 33;
    final ahead = diff ~/ 90 - (_alive.elapsedMilliseconds - w0);
    // Un salto de reloj (otra emisión): se empieza a contar de nuevo.
    if (ahead < -5000 || ahead > 120000) {
      _clock0 = now;
      _wall0 = _alive.elapsedMilliseconds;
      return 0;
    }
    return ahead;
  }

  /// Ha vencido el umbral con la conexión abierta y muda. ¿Se corta?
  bool _onSilence(int waited) {
    final now = _alive.elapsedMilliseconds;
    _silenceCuts.removeWhere((t) => now - t > 60000);
    if (_silenceCuts.length >= _silenceCutsPerMinute) {
      if (!_silenceCapped) {
        _silenceCapped = true;
        _note('silencio', {'ms': waited, 'tope': _silenceCutsPerMinute});
      }
      return false;
    }
    _silenceCapped = false;
    final threshold = _threshold;
    _silenceCuts.add(now);
    _allCuts.add(now);
    // Hicieran falta o no: demasiados cortes por silencio en una sesión es
    // que este proveedor es así. Al techo, y ahí se queda.
    if (_allCuts.length >= _cutsInSession ||
        _allCuts.where((t) => now - t <= 120000).length >= _cutsInTwoMinutes) {
      _pinned = true;
    }
    _note('silencio', {
      'ms': waited,
      'umbral': threshold,
      'seguidas': _silenceCuts.length,
      'colchon_ms': _ahead ?? -1,
    });
    _judge = (_sent, now, waited);
    return true;
  }

  bool _silenceCapped = false;

  /// Todos los cortes por silencio de la sesión, y si ya se fijó el techo.
  final _allCuts = <int>[];
  bool _pinned = false;
  static const _cutsInSession = 6, _cutsInTwoMinutes = 3;

  /// Tras un corte por silencio: lo entregado entonces y cuándo fue.
  (int, int, int)? _judge;

  /// ¿Hacía falta el último corte por silencio? Si al reconectar el proveedor
  /// da enseguida contenido nuevo, estaba sano: era una pausa de las suyas.
  void _learn() {
    final judge = _judge;
    if (judge == null || _sent == judge.$1) return;
    _judge = null;
    final after = _alive.elapsedMilliseconds - judge.$2;
    // Lo que duró de verdad el silencio, corte incluido, es una pausa vista:
    // el umbral no baja de dos veces la más larga.
    final pause = judge.$3 + after;
    if (pause > _longestPause) _longestPause = pause;
    if (after <= 3000) {
      _needless++;
      if (_silenceLevel < _silenceSteps.length) _silenceLevel++;
    }
    _note('umbral', {
      'ms': _threshold,
      'pausa_ms': pause,
      'innecesarios': _needless,
      'cortes': _allCuts.length,
    });
  }

  Future<void> _pump(StreamIterator<List<int>> input,
      {bool started = false}) async {
    try {
      // El vigilante no se arma hasta que llega el primer tramo.
      var armed = started;
      while (!_gone) {
        final next = input.moveNext();
        final wait = _alive.elapsedMilliseconds;
        var threshold = _threshold;
        if (!armed && threshold < _firstChunkMs) threshold = _firstChunkMs;
        bool more;
        try {
          more = await next.timeout(Duration(milliseconds: threshold));
        } on TimeoutException {
          // Abierta y muda: se da por cortada. Fuera, y a por otra.
          if (_onSilence(threshold)) {
            _silent = true;
            break;
          }
          more = await next; // sin cortes que gastar: decide el latido
        }
        if (!more) break;
        // Las pausas del proveedor que no llegan a corte, para conocerlas.
        final paused = _alive.elapsedMilliseconds - wait;
        if (armed && paused >= 1000 && _hls == null) {
          if (paused > _longestPause) _longestPause = paused;
          _note('pausa', {
            'ms': paused,
            'umbral': _threshold,
            'colchon_ms': _ahead ?? -1,
          });
        }
        armed = true;
        final chunk = input.current;
        final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        _look(bytes);
        await _send(_splicer.add(bytes));
        _learn();
      }
    } catch (_) {
    } finally {
      await input.cancel().catchError((_) {});
      _client?.close(force: true);
    }
  }

  Future<void> _send(Uint8List data) async {
    final down = _down;
    if (_queued) return _sendQueued(data, down);
    if (data.isEmpty || down == null || _gone) return;
    _sent += data.length;
    _tape(data);
    _writing = true;
    try {
      down.add(data);
      // Se espera a que el reproductor lo lea, como siempre; salvo que
      // mientras tanto empiece una grabación: esa no espera a nadie.
      final gate = _unblock = Completer<void>();
      var done = false;
      final flushed = down.flush().then((_) {
        done = true;
      }, onError: (_) {
        done = true;
        _lost(down);
      });
      await Future.any([flushed, gate.future]);
      if (!done) {
        // Empieza una grabación y él sigue sin leer. Un momento de margen;
        // si no, es que está en pausa: se le suelta (reabrirá y se
        // enganchará) y la grabación sigue.
        await Future.any([flushed, Future<void>.delayed(_pauseGrace)]);
        if (!done && identical(_down, down) && _taping) {
          if (!_recKeep) _parked = true;
          _detach('pausa');
        }
      }
    } catch (_) {
      _lost(down);
    } finally {
      _unblock = null;
      if (identical(_down, down)) _writing = false;
    }
  }

  /// Suelta la espera al reproductor de [_send] (empieza una grabación).
  Completer<void>? _unblock;

  /// Lo que se le espera entonces antes de darle por parado.
  static const _pauseGrace = Duration(seconds: 2);

  /// Lo ya visto, en disco ([LiveRelay.keepBack]).
  TsRing? _ring;
  bool _ringTried = false;

  /// Lo que sale hacia el reproductor: al anillo (si se guarda lo ya visto) y
  /// a la grabación (si la hay). Primero el anillo: la grabación que empieza
  /// copiando de él pasa a lo nuevo justo donde él acaba.
  void _tape(Uint8List data) {
    if (_taping && _recCatch == null) {
      // Grabando ya va todo a disco: no se escribe dos veces. Lo guardado
      // deja de ser seguido, así que se tira; al acabar se empieza otro.
      _ring?.dispose();
      _ring = null;
      _ringTried = false;
      return _record(data);
    }
    if (!_ringTried) {
      _ringTried = true;
      if (_ringSetup case final setup?) {
        final fake = setup.$7;
        _ring = TsRing(
          setup.$1,
          windowMs: setup.$2,
          maxBytes: setup.$3,
          reserveBytes: setup.$4,
          chunkBytes: setup.$5,
          chunkMs: setup.$6,
          readDelayMs: setup.$8,
          free: fake == null ? null : (_) async => fake,
          onOff: (why) =>
              main.send(('rec', 'anillo', {'url': url, 'motivo': why})),
          onBlind: () => main.send((
            'rec',
            'anillo aviso',
            {'url': url, 'motivo': 'espacio_desconocido'}
          )),
        );
      }
    }
    _ring?.add(data, _splicer.tables);
    _record(data);
  }

  /// Con una grabación que sigue sin reproductor: lo que llega se graba
  /// siempre, y al reproductor (si lo hay) se le deja en su cola.
  Future<void> _sendQueued(Uint8List data, Socket? down) async {
    if (data.isEmpty || _gone) return;
    if (down == null && !_keeps) return;
    _sent += data.length;
    _lastData.reset();
    _refusals = 0;
    if (_retrying) {
      _retrying = false;
      _longTry = 0;
      _tell('vuelve');
    }
    _tape(data);
    if (down == null) return;
    var out = data;
    if (_joining) {
      out = _join(data);
      if (out.isEmpty) return;
    }
    final taping = _taping;
    final done = _offer(down, out);
    // Ya sin grabación que proteger, vuelve a mandar el reproductor.
    if (!taping) {
      await done;
      _unqueue();
    }
  }

  /// Desde cuándo no llega nada del proveedor (grabando sin reproductor).
  final _lastData = Stopwatch();
  bool _retrying = false;
  int _longTry = 0;
  int _giveUpMs = 600000;

  /// Esperas entre intentos cuando se graba y el proveedor no vuelve.
  static const _longWaits = [1, 2, 4, 8, 15, 30];

  /// Rechazos que no se arreglan insistiendo.
  static bool _final(int status) =>
      status == 401 || status == 403 || status == 404;

  /// Rechazos seguidos al reconectar, grabando. Hay paneles que los dan un
  /// rato sin que pase nada: solo acaban la grabación [_refusalsToStop]
  /// seguidos en los intentos espaciados de [_insist] (tras los rápidos, a 1,
  /// 2 y 4 s: unos 10 s rechazando).
  int _refusals = 0;
  static const _refusalsToStop = 3;

  /// Acabada la grabación y entregado lo que quedaba en cola, la entrega
  /// vuelve al camino de siempre.
  void _unqueue() {
    if (_queued &&
        !_taping &&
        !_recStarting &&
        !_alone &&
        !_joining &&
        _queue.isEmpty &&
        _draining == null) {
      _queued = false;
    }
  }

  /// Los intentos de siempre no han bastado y se está grabando: el canal no se
  /// acaba. Al reproductor, si lo hay, se le suelta (reabrirá y se
  /// reenganchará sin gastar conexiones) y se insiste, cada vez más despacio,
  /// hasta [_giveUpMs] sin datos.
  Future<Stream<List<int>>?> _insist() async {
    _detach('espera');
    if (!_retrying) {
      _retrying = true;
      _tell('espera', {'ms': _lastData.elapsedMilliseconds});
    }
    while (_keeps) {
      final left = _giveUpMs - _lastData.elapsedMilliseconds;
      if (left <= 0) {
        await stopRecording('proveedor');
        return null;
      }
      final step = _longWaits[
          _longTry < _longWaits.length ? _longTry : _longWaits.length - 1];
      _longTry++;
      final wait = step * 1000 < left ? step * 1000 : left;
      await Future<void>.delayed(Duration(milliseconds: wait));
      if (!_keeps) return null;
      if (_lastData.elapsedMilliseconds >= _giveUpMs) continue;
      final answer = await _open();
      if (answer is Stream<List<int>>) return answer;
      if (answer is int && _final(answer)) {
        if (++_refusals < _refusalsToStop) continue;
        _note('fin', {'motivo': 'estado', 'estado': answer});
        await stopRecording('proveedor', answer);
        return null;
      }
    }
    return null;
  }

  /// Otra conexión con el proveedor, con la anterior ya cerrada del todo.
  Future<Stream<List<int>>?> _again(int empty) async {
    for (final wait in _retries.skip(empty)) {
      if (wait > 0) await Future<void>.delayed(Duration(seconds: wait));
      if (_gone) return null;
      final answer = await _open();
      if (answer is Stream<List<int>>) return answer;
      // No deja o no lo tiene: que lo vea el reproductor al recargar.
      if (answer is int && answer >= 400 && answer < 500) {
        // Grabando para seguir sin nadie, solo acaba un rechazo de verdad.
        // Tampoco aquí, en los intentos rápidos: los cuenta, espaciados,
        // [_insist].
        if (_keeps) continue;
        _note('fin', {'motivo': 'estado', 'estado': answer});
        if (_keeps) await stopRecording('proveedor', answer);
        return null;
      }
    }
    _note('fin', const {'motivo': 'sin_respuesta'});
    if (_keeps) return _insist();
    return null;
  }

  // ------------------------------------------------------------ grabar ---

  RandomAccessFile? _rec;
  String _recPath = '';
  int _recBytes = 0, _recReserve = 0, _recQueued = 0, _recSinceCheck = 0;
  int? _recFakeFree;
  final _recQueue = <Object>[]; // Uint8List, o _Part: sigue en otro archivo
  bool _recBusy = false;
  Stopwatch? _recClock;
  Future<int>? _recStopping;

  /// Lo más que se deja en cola sin escribir: pasado esto, el disco no da
  /// abasto y se corta la grabación (nunca la imagen).
  static const _recBacklog = 16 << 20;

  /// Cada cuánto escrito se mira el sitio libre.
  static const _recCheckEvery = 8 << 20;

  bool get _active => (_down != null || _alone) && !_gone;

  /// La grabación no muere con el reproductor.
  bool _recKeep = false;

  /// Se está abriendo el archivo; y si mientras tanto se ha pedido parar.
  bool _recStarting = false, _recCancel = false;

  /// Aún no ha pasado la imagen completa en la que empieza el archivo.
  bool _recJoining = false;
  final _recJoin = TsJoiner();

  /// El archivo en el que seguir a partir de la siguiente imagen completa.
  String? _recNext;

  /// Ya se ha dicho que no se puede medir el sitio libre.
  bool _recBlind = false;

  /// Partes de tamaño acotado: el primer archivo, por cuál se va, lo ya
  /// mandado a escribir en esta y el tope de cada una (0: sin tope).
  String _recFirst = '';
  int _recPart = 1, _recPartPut = 0, _recMaxPart = 0;

  /// Lo que se guarda de margen para que el corte (que espera a una imagen
  /// completa) caiga antes del tope.
  int get _partMargin {
    final eighth = _recMaxPart ~/ 8;
    return eighth < (32 << 20) ? eighth : 32 << 20;
  }

  /// El archivo de la parte siguiente: `a.ts` → `a.part002.ts`.
  String _nextPart() {
    final n = (_recPart + 1).toString().padLeft(3, '0');
    final slash = _recFirst.lastIndexOf(Platform.pathSeparator);
    final dot = _recFirst.lastIndexOf('.');
    return dot > slash + 1
        ? '${_recFirst.substring(0, dot)}.part$n${_recFirst.substring(dot)}'
        : '$_recFirst.part$n';
  }

  /// Copiando del anillo lo ya visto: por qué trozo y byte se va. Mientras,
  /// lo nuevo no se graba directamente: ya está entrando en el anillo.
  (int, int)? _recCatch;
  int _recRun = 0;

  /// Lo que la grabación lleva de antes de empezar (lo ya visto), en ms.
  int _recBackMs = 0;

  /// Lo que dura lo grabado: desde que se pidió, más lo de antes.
  int get _recMs => (_recClock?.elapsedMilliseconds ?? 0) + _recBackMs;

  /// Al parar a media copia se acaba de copiar lo que había hasta ese momento.
  bool _recFinishing = false;

  /// Lo más que se espera a acabar esa copia.
  static const _finishPatience = Duration(seconds: 30);

  /// Copia del anillo hasta [until] (trozo y byte). Falso si no llegó.
  Future<bool> _copyUntil(TsRing ring, (int, int) until) async {
    final clock = Stopwatch()..start();
    while (_recCatch != null && clock.elapsed < _finishPatience) {
      var (seq, at) = _recCatch!;
      if (seq > until.$1 || (seq == until.$1 && at >= until.$2)) return true;
      if (ring.ended(seq, at)) {
        _recCatch = (seq + 1, 0);
        continue;
      }
      var max = 1 << 20;
      if (seq == until.$1 && until.$2 - at < max) max = until.$2 - at;
      final data = await ring.read(seq, at, max);
      if (data == null) return false;
      if (data.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        continue;
      }
      _emit(data);
      _recCatch = (seq, at + data.length);
      while (_recQueued > (4 << 20) && clock.elapsed < _finishPatience) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    return false;
  }

  /// Llena el archivo con lo guardado hasta alcanzar lo que se está
  /// entregando; desde ese punto exacto, lo nuevo va directo.
  Future<void> _catchUp(TsRing ring, int run) async {
    bool mine() => _recRun == run && _taping && _recCatch != null;
    while (mine()) {
      var (seq, at) = _recCatch!;
      if (ring.isHead(seq, at)) {
        _recCatch = null;
        ring.release();
        return;
      }
      if (ring.ended(seq, at)) {
        seq++;
        _recCatch = (seq, 0);
        ring.release(seq);
        // Cerca del tope de la parte: el trozo nuevo ya es un buen principio.
        if (_recMaxPart > 0 &&
            _recPartPut > 0 &&
            _recPartPut + ring.sizeOf(seq) > _recMaxPart - _partMargin) {
          _turn(_nextPart());
        }
        continue;
      }
      final data = await ring.read(seq, at, 1 << 20);
      if (!mine()) return;
      if (data == null) {
        // El anillo ya no está: se sigue con lo nuevo, desde una imagen
        // completa. Al archivo le falta un trozo en medio: se dice.
        _tell('aviso', const {'motivo': 'salto'});
        _recCatch = null;
        _recJoining = true;
        _recJoin.reset();
        return;
      }
      if (data.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        continue;
      }
      _emit(data);
      _recCatch = (seq, at + data.length);
      // Al paso del disco: lo que falta espera en el anillo, no en memoria.
      while (_recQueued > (4 << 20) && mine()) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
  }

  /// Lo que sigue va a [path]: otra parte.
  void _turn(String path) {
    _recPart++;
    _recPartPut = 0;
    _recQueue.add(_Part(path));
    if (!_recBusy) unawaited(_drain());
  }

  /// A la grabación, sin pasar nunca del tope de la parte: si el corte en una
  /// imagen completa no ha llegado a tiempo (un flujo que no las marca, una
  /// ráfaga enorme), se corta en límite de paquete.
  void _emit(Uint8List data) {
    while (_recMaxPart > 0 && _recPartPut + data.length > _recMaxPart) {
      var room = _recMaxPart - _recPartPut;
      room = room <= 0 ? 0 : room ~/ TsSplicer.packet * TsSplicer.packet;
      if (room > 0) _put(Uint8List.sublistView(data, 0, room));
      final next = _recNext ?? _nextPart();
      _recNext = null;
      _turn(next);
      final tables = _splicer.tables;
      // Un tope en el que no caben ni las tablas: no se puede partir más.
      if (tables.length + TsSplicer.packet > _recMaxPart) break;
      _put(tables);
      if (room > 0) data = Uint8List.sublistView(data, room);
    }
    _put(data);
  }

  /// Sigue en [path] desde la siguiente imagen completa.
  bool rotate(String path) {
    if (!_taping) return false;
    _recNext = path;
    _recJoin.reset();
    return true;
  }

  Future<bool> startRecording(String path, int reserve, int? fakeFree,
      {bool keep = false,
      int giveUp = 600000,
      int maxPart = 0,
      int backlog = 0}) async {
    if (!_active || _rec != null || _recStarting) return false;
    _recStarting = true;
    _recCancel = false;
    _recBlind = false;
    var created = false;
    try {
      _recFakeFree = fakeFree;
      _recReserve = reserve;
      _recPath = path;
      final free = await _free();
      if (free != null && free < reserve) return false;
      final file = await File(path).open(mode: FileMode.write);
      created = true;
      if (!_active || _recCancel) {
        // El canal se cerró mientras tanto, o ya no se quiere: no queda un
        // archivo vacío.
        await file.close();
        await File(path).delete();
        return false;
      }
      _recBytes = _recQueued = _recSinceCheck = 0;
      _recQueue.clear();
      _recClock = Stopwatch()..start();
      _recStopping = null;
      _recStatus = null;
      _recKeep = keep;
      _parked = false;
      // Grabando, quien marca el paso es el proveedor: el reproductor tiene
      // su cola y, si no lee, la grabación no le espera.
      _queued = true;
      if (_unblock case final gate? when !gate.isCompleted) gate.complete();
      _giveUpMs = giveUp;
      _retrying = false;
      _longTry = 0;
      _lastData
        ..reset()
        ..start();
      _rec = file;
      // El archivo empieza en una imagen completa, con las tablas por
      // delante: se abre desde el primer byte y sin basura al principio.
      _recJoining = true;
      _recNext = null;
      _recJoin.reset();
      _recFirst = path;
      _recPart = 1;
      _recPartPut = 0;
      _recMaxPart = maxPart;
      _recCatch = null;
      final run = ++_recRun;
      // Con lo ya visto guardado, se empieza por ahí: el trozo elegido ya
      // empieza en una imagen completa, con sus tablas.
      final ring = _ring;
      final from = backlog > 0 && ring != null ? ring.pin(backlog) : null;
      _recBackMs = 0;
      if (ring != null && from != null) {
        final since = ring.startMs(from);
        if (since != null) {
          _recBackMs = DateTime.now().millisecondsSinceEpoch - since;
        }
        _recJoining = false;
        _recCatch = (from, 0);
        unawaited(_catchUp(ring, run));
      }
      return true;
    } catch (_) {
      if (created) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      return false;
    } finally {
      _recStarting = false;
    }
  }

  /// Lo libre en la unidad del archivo, o `null` si no se sabe.
  Future<int?> _free() async {
    final fake = _recFakeFree;
    if (fake != null) return fake - _recBytes;
    final free = await freeBytesAt(File(_recPath).parent.path);
    // Sin medida no se puede guardar el margen: que quien graba lo sepa.
    if (free == null && !_recBlind) {
      _recBlind = true;
      _tell('aviso', const {'motivo': 'espacio_desconocido'});
    }
    return free;
  }

  /// Lo que sale hacia el reproductor, a la grabación.
  void _record(Uint8List data) {
    if (_rec == null || _recStopping != null) return;
    // Copiando lo ya visto: esto ya está en el anillo, y de ahí saldrá.
    if (_recCatch != null) return;
    if (_recJoining) {
      final at = _recJoin.at(data, _splicer.tables);
      if (at < 0) return;
      _recJoining = false;
      _put(_splicer.tables);
      if (at > 0) data = Uint8List.sublistView(data, at);
    } else {
      // Cerca del tope de esta parte: se sigue en otra, sola.
      if (_recMaxPart > 0 &&
          _recNext == null &&
          _recPartPut + data.length >= _recMaxPart - _partMargin) {
        rotate(_nextPart());
      }
    }
    if (_recNext case final next?) {
      final at = _recJoin.at(data, _splicer.tables);
      if (at >= 0) {
        if (at > 0) _emit(Uint8List.sublistView(data, 0, at));
        // Puede haberse cortado ya, a la fuerza, al llegar al tope.
        if (_recNext != null) {
          _recNext = null;
          _turn(next);
          _put(_splicer.tables);
        }
        data = Uint8List.sublistView(data, at);
      }
    }
    _emit(data);
  }

  /// A la cola de escritura; no espera a nadie.
  void _put(Uint8List data) {
    if (data.isEmpty || _rec == null) return;
    if (_recStopping != null && !_recFinishing) return;
    if (_recQueued + data.length > _recBacklog) {
      unawaited(stopRecording('lento'));
      return;
    }
    _recQueue.add(data);
    _recQueued += data.length;
    _recPartPut += data.length;
    if (!_recBusy) unawaited(_drain());
  }

  Future<void> _drain() async {
    _recBusy = true;
    try {
      while (_recQueue.isNotEmpty) {
        final file = _rec;
        if (file == null) break;
        final item = _recQueue.removeAt(0);
        if (item is _Part) {
          // Otro archivo: se abre el nuevo antes de soltar el que hay.
          final next = await File(item.path).open(mode: FileMode.write);
          await file.close();
          final closed = _recPath, bytes = _recBytes;
          _rec = next;
          _recPath = item.path;
          _recBytes = 0;
          _tell('parte', {
            'path': closed,
            'bytes': bytes,
            'ms': _recMs,
            'siguiente': item.path,
          });
          continue;
        }
        final data = item as Uint8List;
        await file.writeFrom(data);
        _recQueued -= data.length;
        _recBytes += data.length;
        if ((_recSinceCheck += data.length) >= _recCheckEvery ||
            _recFakeFree != null) {
          _recSinceCheck = 0;
          final free = await _free();
          if (free != null && free < _recReserve) {
            _recBusy = false;
            unawaited(stopRecording('espacio'));
            return;
          }
        }
      }
    } catch (_) {
      _recBusy = false;
      unawaited(stopRecording('error'));
      return;
    }
    _recBusy = false;
  }

  /// Cierra el archivo. [why]: por qué paró sola (se avisa); `null` si lo pide
  /// la app. Devuelve lo escrito.
  Future<int> stopRecording(String? why, [int? status]) {
    // Aún abriendo el archivo: que no llegue a empezar.
    if (_recStarting) _recCancel = true;
    if (_recStopping == null && _rec != null) _recStatus = status;
    return _recStopping ??=
        _rec == null ? Future.value(0) : _stopRecording(why);
  }

  /// Con qué código rechazó el proveedor, si acabó por eso.
  int? _recStatus;

  Future<int> _stopRecording(String? why) async {
    // Lo que queda en cola entra si no es el disco el problema.
    if (why == 'lento' || why == 'error' || why == 'espacio') {
      _recQueue.clear();
    }
    _recNext = null;
    // A media copia de lo ya visto: se acaba de copiar lo que había hasta
    // ahora (si no es el disco el problema), para no cerrar el archivo sin
    // lo más reciente.
    final ring = _ring;
    final until = ring?.head;
    if (_recCatch != null) {
      if (ring != null &&
          until != null &&
          why != 'lento' &&
          why != 'error' &&
          why != 'espacio') {
        _recFinishing = true;
        final whole = await _copyUntil(ring, until);
        _recFinishing = false;
        if (!whole) _tell('aviso', const {'motivo': 'copia_incompleta'});
      }
    }
    _recCatch = null;
    _ring?.release();
    // Una escritura que no vuelve (una unidad colgada) no deja esto girando.
    final waited = Stopwatch()..start();
    while (_recBusy && waited.elapsedMilliseconds < 5000) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final stuck = _recBusy;
    final file = _rec!;
    if (!stuck) {
      try {
        for (final data in _recQueue.whereType<Uint8List>().toList()) {
          await file.writeFrom(data).timeout(const Duration(seconds: 5));
          _recBytes += data.length;
        }
      } catch (_) {}
    }
    _recQueue.clear();
    _recQueued = 0;
    _rec = null;
    try {
      await file.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    // Parada antes de la primera imagen completa: no queda un archivo vacío.
    if (_recBytes == 0) {
      try {
        await File(_recPath).delete();
      } catch (_) {}
    }
    if (why != null) {
      _tell('fin', {
        'motivo': why,
        'bytes': _recBytes,
        'ms': _recMs,
        'path': _recPath,
        if (_recStatus case final status?) 'estado': status,
      });
    }
    // Seguía vivo solo por la grabación: ya no hay para quién.
    if (_down == null) _end();
    _unqueue();
    return _recBytes;
  }

  /// El canal se acaba: fuera el proveedor, el reproductor y la grabación.
  void _end() {
    if (_gone) return;
    final kept = _recKeep && _rec != null;
    _gone = true;
    _ring?.dispose();
    if (!_ready.isCompleted) _ready.complete(false);
    unawaited(stopRecording(kept ? 'proveedor' : 'canal'));
    _beating?.cancel();
    _hls?.close();
    _client?.close(force: true);
    _down?.destroy();
  }
}

/// La grabación sigue en otro archivo.
class _Part {
  const _Part(this.path);
  final String path;
}
