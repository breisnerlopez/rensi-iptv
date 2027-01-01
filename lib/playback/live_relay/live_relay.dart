import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/playback/live_relay/ts_fields.dart';
import 'package:rensi_iptv/playback/live_relay/ts_join.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/playback/live_relay/ts_splicer.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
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

  static Future<void> _start() async {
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
          onRecording?.call(name, full);
          // Al reproductor (que lo apunta), sin direcciones ni rutas.
          onEvent?.call(name, {
            for (final e in full.entries)
              if (e.key != 'url' && e.key != 'path') e.key: e.value,
          });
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
    if (!_continuous(uri)) return url;
    final id = _ids[url] ??= _ids.length + 1;
    commands.send(('silence', silence.inMilliseconds));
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
  /// [backlog]: el relevo no guarda lo ya enviado; se graba desde ahora.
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
      @visibleForTesting int? freeBytes}) async {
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
        ),
        // Abrir con el proveedor tarda lo suyo.
        within: Duration(seconds: open ? 30 : 10));
    return answer == true;
  }

  /// Cierra el archivo. Devuelve los bytes escritos (0: nada que guardar). Si
  /// el canal grababa sin reproductor, se cierra también su conexión.
  static Future<int> stopRecording(String url) async {
    final answer = await _ask(('recstop', url));
    return answer is int ? answer : 0;
  }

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

  @visibleForTesting
  static Future<void> stop() async {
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
              final String agent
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
          unawaited(channel
              .startRecording(path, reserve, free, keep: keep, giveUp: giveUp)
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
              .runAlone(path, reserve, free, giveUp, tell)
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
        } else {
          unawaited(channel
              .stopRecording(null)
              .then(reply.send, onError: (_) => reply.send(0)));
        }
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
      final channel =
          _Channel(session.$1, session.$2, main, direct, session.$3);
      live.add(channel);
      unawaited(channel.run(request).catchError((_) {}).whenComplete(() {
        live.remove(channel);
      }));
    });
  }
}

/// ¿Hay OTRO canal vivo porque se graba? (Dentro del aislado.)
bool Function(_Channel channel)? _otherKeeps;

/// Un canal abierto por el reproductor.
/// Lo que se aguanta una conexión abierta por la que no llega nada (dentro
/// del aislado; lo manda [LiveRelay.silence]).
var _silenceMs = LiveRelay.silenceDefault;

class _Channel {
  _Channel(this.url, this.agent, this.main, this.direct, this.owner);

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

  /// Un aviso de la grabación, con de qué canal es.
  /// Siempre con `url` y `path`: quien lo oye descarta así lo que sea de otra.
  void _tell(String event, [Map<String, Object> data = const {}]) => main.send(
      ('rec', 'grabación $event', {'url': url, 'path': _recPath, ...data}));

  /// Abre con el proveedor. La respuesta, su código si no es 200, o `null` si
  /// no contesta.
  Future<Object?> _open() async {
    _client?.close(force: true);
    final client = _client = HttpClient()
      ..userAgent = agent
      ..autoUncompress = false
      ..connectionTimeout = _patience
      // Como el reproductor, que no comprueba el certificado.
      ..badCertificateCallback = (_, __, ___) => true;
    final clock = Stopwatch()..start();
    try {
      final call = await client.getUrl(Uri.parse(url)).timeout(_patience);
      call.headers
        ..removeAll(HttpHeaders.acceptEncodingHeader)
        ..set(HttpHeaders.acceptHeader, '*/*');
      final response = await call.close().timeout(_patience);
      // Dónde se va el tiempo de abrir, sin nombres ni direcciones.
      _note('abre', {
        'estado': response.statusCode,
        'ms': clock.elapsedMilliseconds,
        'conexiones': response.redirects.length + 1,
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
    final first = await _open();
    final answer = request.response;
    if (first is! HttpClientResponse) {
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
      // Con de qué canal es: quien lo oye descarta así el tardío de otro.
      _note('directo',
          {'motivo': type.isEmpty ? 'no_es_ts' : type, 'url': url});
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
      void Function(bool ok) started) async {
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
        keep: true, giveUp: giveUp);
    _alone = false;
    if (!ok || _gone) {
      await input.cancel().catchError((_) {});
      return;
    }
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
    _videoPid = null;
    _joinClock
      ..reset()
      ..start();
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
  int? _videoPid;
  final _joinClock = Stopwatch();

  /// Lo que se espera a una imagen completa marcada como tal.
  static const _joinPatience = 2000;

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

  bool get _recording => !_gone && (_alone || _rec != null || _recStarting);

  Object get _info => (
        url,
        _recPath,
        _recBytes,
        _recClock?.elapsedMilliseconds ?? 0,
        _recKeep,
        _down != null,
        _retrying,
      );

  /// De [data], lo que se le da a quien se acaba de enganchar: nada hasta la
  /// primera imagen completa; desde ahí, con las tablas por delante.
  Uint8List _join(Uint8List data) {
    final tables = _splicer.tables;
    final late = _joinClock.elapsedMilliseconds > _joinPatience;
    if (tables.isEmpty && !late) return Uint8List(0);
    final video = _videoPid ??= TsJoin.videoPid(tables);
    var at = TsJoin.start(data, video, anyStart: late);
    // Ni marcas ni inicios reconocibles: tal cual, que se apañe el lector.
    if (at < 0 && _joinClock.elapsedMilliseconds > _joinPatience * 2) at = 0;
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
      if (!waitingTold && quiet.elapsed > waitNotice) {
        waitingTold = true;
        _note('espera', {'ms': quiet.elapsedMilliseconds});
      }
      if (quiet.elapsed > _seekPatience) {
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
        if (armed && paused >= 1000) {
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
    _record(data);
    _writing = true;
    try {
      down.add(data);
      await down.flush();
    } catch (_) {
      _lost(down);
    } finally {
      if (identical(_down, down)) _writing = false;
    }
  }

  /// Con una grabación que sigue sin reproductor: lo que llega se graba
  /// siempre, y al reproductor (si lo hay) se le deja en su cola.
  Future<void> _sendQueued(Uint8List data, Socket? down) async {
    if (data.isEmpty || _gone) return;
    if (down == null && !_keeps) return;
    _sent += data.length;
    _lastData.reset();
    if (_retrying) {
      _retrying = false;
      _longTry = 0;
      _tell('vuelve');
    }
    _record(data);
    if (down == null) return;
    var out = data;
    if (_joining) {
      out = _join(data);
      if (out.isEmpty) return;
    }
    final taping = _taping;
    final done = _offer(down, out);
    // Ya sin grabación que proteger, vuelve a mandar el reproductor.
    if (!taping) await done;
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

  /// Los intentos de siempre no han bastado y se está grabando: el canal no se
  /// acaba. Al reproductor, si lo hay, se le suelta (reabrirá y se
  /// reenganchará sin gastar conexiones) y se insiste, cada vez más despacio,
  /// hasta [_giveUpMs] sin datos.
  Future<HttpClientResponse?> _insist() async {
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
      if (answer is HttpClientResponse) return answer;
      if (answer is int && _final(answer)) {
        _note('fin', {'motivo': 'estado', 'estado': answer});
        await stopRecording('proveedor', answer);
        return null;
      }
    }
    return null;
  }

  /// Otra conexión con el proveedor, con la anterior ya cerrada del todo.
  Future<HttpClientResponse?> _again(int empty) async {
    for (final wait in _retries.skip(empty)) {
      if (wait > 0) await Future<void>.delayed(Duration(seconds: wait));
      if (_gone) return null;
      final answer = await _open();
      if (answer is HttpClientResponse) return answer;
      // No deja o no lo tiene: que lo vea el reproductor al recargar.
      if (answer is int && answer >= 400 && answer < 500) {
        // Grabando para seguir sin nadie, solo acaba un rechazo de verdad.
        if (_keeps && !_final(answer)) continue;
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
  final _recQueue = <Uint8List>[];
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

  /// Se está abriendo el archivo.
  bool _recStarting = false;

  Future<bool> startRecording(String path, int reserve, int? fakeFree,
      {bool keep = false, int giveUp = 600000}) async {
    if (!_active || _rec != null || _recStarting) return false;
    _recStarting = true;
    var created = false;
    try {
      _recFakeFree = fakeFree;
      _recReserve = reserve;
      _recPath = path;
      final free = await _free();
      if (free != null && free < reserve) return false;
      final file = await File(path).open(mode: FileMode.write);
      created = true;
      if (!_active) {
        // El canal se cerró mientras tanto: no queda un archivo vacío.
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
      _giveUpMs = giveUp;
      _retrying = false;
      _longTry = 0;
      _lastData
        ..reset()
        ..start();
      _rec = file;
      // Las tablas por delante: el archivo se abre desde el primer byte.
      final tables = _splicer.tables;
      if (tables.isNotEmpty) _record(tables);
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
    try {
      final r = await Process.run('df', ['-Pk', File(_recPath).parent.path])
          .timeout(const Duration(seconds: 3));
      final m =
          RegExp(r'\s\d+\s+\d+\s+(\d+)\s+\d+%').firstMatch('${r.stdout}');
      return m == null ? null : int.parse(m[1]!) * 1024;
    } catch (_) {
      return null;
    }
  }

  /// A la cola de escritura; no espera a nadie.
  void _record(Uint8List data) {
    if (_rec == null || _recStopping != null) return;
    if (_recQueued + data.length > _recBacklog) {
      unawaited(stopRecording('lento'));
      return;
    }
    _recQueue.add(data);
    _recQueued += data.length;
    if (!_recBusy) unawaited(_drain());
  }

  Future<void> _drain() async {
    _recBusy = true;
    try {
      while (_recQueue.isNotEmpty) {
        final file = _rec;
        if (file == null) break;
        final data = _recQueue.removeAt(0);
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
    if (_recStopping == null && _rec != null) _recStatus = status;
    return _recStopping ??=
        _rec == null ? Future.value(0) : _stopRecording(why);
  }

  /// Con qué código rechazó el proveedor, si acabó por eso.
  int? _recStatus;

  Future<int> _stopRecording(String? why) async {
    final file = _rec!;
    // Lo que queda en cola entra si no es el disco el problema.
    if (why == 'lento' || why == 'error' || why == 'espacio') {
      _recQueue.clear();
    }
    while (_recBusy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    try {
      for (final data in _recQueue) {
        await file.writeFrom(data);
        _recBytes += data.length;
      }
    } catch (_) {}
    _recQueue.clear();
    _recQueued = 0;
    _rec = null;
    try {
      await file.close();
    } catch (_) {}
    if (why != null) {
      _tell('fin', {
        'motivo': why,
        'bytes': _recBytes,
        'ms': _recClock?.elapsedMilliseconds ?? 0,
        'path': _recPath,
        if (_recStatus case final status?) 'estado': status,
      });
    }
    // Seguía vivo solo por la grabación: ya no hay para quién.
    if (_down == null) _end();
    return _recBytes;
  }

  /// El canal se acaba: fuera el proveedor, el reproductor y la grabación.
  void _end() {
    if (_gone) return;
    final kept = _recKeep && _rec != null;
    _gone = true;
    unawaited(stopRecording(kept ? 'proveedor' : 'canal'));
    _beating?.cancel();
    _client?.close(force: true);
    _down?.destroy();
  }
}
