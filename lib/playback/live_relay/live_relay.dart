import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/playback/live_relay/ts_splicer.dart';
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
  static Duration silence = const Duration(seconds: 2);

  /// `relevo corte`, `relevo empalme …`, `relevo discontinuidad`, `relevo fin`.
  static void Function(String event, Map<String, Object> data)? onEvent;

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
        case ('event', final String name, final Map<Object?, Object?> data):
          onEvent?.call(name, data.cast<String, Object>());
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
  static void closeAll() => _commands?.send('close');

  /// El reproductor [owner] se cierra: se corta el canal que abrió ÉL. Si otro
  /// reproductor ya abrió el suyo (este se cerró tarde), ese no se toca.
  static void closeOwner(int owner) => _commands?.send(('close', owner));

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
    final open = <int, _Channel>{};
    final commands = ReceivePort();
    commands.listen((message) {
      if (message
          case ('open', final int id, final String url, final String a, final int o)) {
        sessions[id] = (url, a, o);
      } else if (message case ('silence', final int ms)) {
        _silenceMs = ms;
      } else if (message case ('close', final int owner)) {
        for (final channel in open.values.toList()) {
          if (channel.owner == owner) {
            channel._leave();
            open.removeWhere((_, c) => identical(c, channel));
          }
        }
      } else if (message == 'close') {
        for (final channel in open.values.toList()) {
          channel._leave();
        }
        open.clear();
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
      // Antes de abrir nada con el proveedor se cierra TODO lo anterior: el
      // mismo canal que se recarga, o el canal del que se viene al zapear, que
      // el reproductor aún no ha soltado. Nunca dos conexiones a la vez (hay
      // cuentas que van al límite).
      final id = int.parse(parts[1]);
      for (final previous in open.values.toList()) {
        previous._leave();
      }
      open.clear();
      // Ya se vio que no es un flujo continuo (una lista HLS, que FFmpeg
      // vuelve a pedir por aquí): directo, sin preguntar otra vez al proveedor.
      if (direct.contains(session.$1)) {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, session.$1);
        unawaited(request.response.close().catchError((_) {}));
        return;
      }
      final channel = open[id] =
          _Channel(request, session.$1, session.$2, main, direct, session.$3);
      unawaited(channel.run().catchError((_) {}).whenComplete(() {
        if (identical(open[id], channel)) open.remove(id);
      }));
    });
  }
}

/// Un canal abierto por el reproductor.
/// Lo que se aguanta una conexión abierta por la que no llega nada (dentro
/// del aislado; lo manda [LiveRelay.silence]).
var _silenceMs = 2000;

class _Channel {
  _Channel(this.request, this.url, this.agent, this.main, this.direct,
      this.owner);

  /// El reproductor que lo abrió.
  final int owner;

  /// Direcciones que resultaron no ser un flujo continuo.
  final Set<String> direct;

  final HttpRequest request;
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

  void _note(String event, Map<String, Object> data) =>
      main.send(('event', event, data));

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

  Future<void> run() async {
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
    if (!_isTs(type, start)) {
      await input.cancel();
      _client?.close(force: true);
      // Un 200 sin nada dentro no dice qué es: que se vuelva a mirar.
      if (start.isNotEmpty) {
        direct.add(url);
        main.send(('direct', url));
      }
      _note('directo', {'motivo': type.isEmpty ? 'no_es_ts' : type});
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
    down.listen((_) {}, onDone: _leave, onError: (_) => _leave());
    _note('activo', const {});
    _beat();
    await _send(_splicer.add(start));
    if (!ended) await _pump(input);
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
    _leave();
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
    _beating = Timer.periodic(const Duration(milliseconds: 400), (timer) {
      if (_gone) {
        timer.cancel();
        _beating = null;
        return;
      }
      if (_sent != last) {
        // Ha salido algo de verdad: no hace falta.
        last = _sent;
        quiet.reset();
        return;
      }
      if (quiet.elapsed > _seekPatience) {
        _note('fin',
            {'motivo': _splicer.seeking ? 'sin_empalme' : 'sin_datos'});
        return _leave();
      }
      final down = _down;
      if (down == null || _writing) return;
      try {
        down.add(_filler);
      } catch (_) {
        _leave();
      }
    });
  }

  bool _writing = false;

  /// La última conexión no se cerró: se quedó callada.
  bool _silent = false;

  // Vigilante de silencio, con retroceso: cortar a los 2 s está bien una vez;
  // contra un proveedor que calla a ratos sería llamarle sin parar.
  int _silenceFactor = 1, _silenceRuns = 0, _markSent = 0;
  int? _markClock;
  final _silenceCuts = <int>[];
  final _alive = Stopwatch()..start();

  /// Lo más que crece el umbral (2 → 4 → 8 s).
  static const _silenceMaxFactor = 4;

  /// Cortes por silencio que se permiten en un minuto. Superado, ya no se
  /// corta por silencio: decide el camino de siempre (latido y su tope).
  static const _silenceCutsPerMinute = 6;

  /// Contenido nuevo seguido que devuelve el umbral al de partida.
  static const _freshSeconds = 10;

  /// Desde el último corte por silencio ya se han entregado [_freshSeconds]
  /// de contenido nuevo: ese proveedor vuelve a merecer el umbral corto.
  void _forgive() {
    if (_silenceRuns == 0 || _sent == _markSent) return;
    final now = _splicer.clock, mark = _markClock;
    final bool fresh;
    if (now != null && mark != null) {
      var diff = (now - mark) % (1 << 33);
      if (diff > 1 << 32) diff -= 1 << 33;
      fresh = diff >= _freshSeconds * 90000;
    } else {
      fresh = _sent - _markSent >= 4 << 20; // sin reloj: por tamaño
    }
    if (fresh) {
      _silenceFactor = 1;
      _silenceRuns = 0;
    }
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
    _silenceCuts.add(now);
    _silenceRuns++;
    _note('silencio', {
      'ms': waited,
      'umbral': _silenceMs * _silenceFactor,
      'seguidas': _silenceRuns,
    });
    // La siguiente, con más paciencia, hasta que vuelva a dar contenido.
    if (_silenceFactor < _silenceMaxFactor) _silenceFactor *= 2;
    _markSent = _sent;
    _markClock = _splicer.clock;
    return true;
  }

  bool _silenceCapped = false;

  Future<void> _pump(StreamIterator<List<int>> input) async {
    try {
      while (!_gone) {
        final next = input.moveNext();
        bool more;
        try {
          more = await next
              .timeout(Duration(milliseconds: _silenceMs * _silenceFactor));
        } on TimeoutException {
          // Abierta y muda: se da por cortada. Fuera, y a por otra.
          if (_onSilence(_silenceMs * _silenceFactor)) {
            _silent = true;
            break;
          }
          more = await next; // sin cortes que gastar: decide el latido
        }
        if (!more) break;
        final chunk = input.current;
        await _send(_splicer
            .add(chunk is Uint8List ? chunk : Uint8List.fromList(chunk)));
        _forgive();
      }
    } catch (_) {
    } finally {
      await input.cancel().catchError((_) {});
      _client?.close(force: true);
    }
  }

  Future<void> _send(Uint8List data) async {
    final down = _down;
    if (data.isEmpty || down == null || _gone) return;
    _sent += data.length;
    _writing = true;
    try {
      down.add(data);
      await down.flush();
    } catch (_) {
      _leave();
    } finally {
      _writing = false;
    }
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
        _note('fin', {'motivo': 'estado', 'estado': answer});
        return null;
      }
    }
    _note('fin', const {'motivo': 'sin_respuesta'});
    return null;
  }

  void _leave() {
    if (_gone) return;
    _gone = true;
    _beating?.cancel();
    _client?.close(force: true);
    _down?.destroy();
  }
}
