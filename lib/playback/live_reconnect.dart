import 'dart:async';

import 'package:flutter/foundation.dart';

/// Muchos proveedores cierran la conexión de un canal cada pocos segundos o
/// minutos. Para FFmpeg eso es un fin de archivo, mpv da el canal por terminado
/// y había que recargarlo: el decodificador se destruye y se vuelve a crear, y
/// la TV deja la imagen en negro un par de segundos (medido en una MediaTek).
/// Con esto la conexión se repone DENTRO del mismo flujo y el decodificador ni
/// se entera.
///
/// Van en `stream-lavf-o`: quien abre la conexión es mpv, y en `demuxer-lavf-o`
/// estas opciones no hacen nada. Solo en directo: en un archivo, el fin es el
/// fin. Un intento al momento y otro al segundo; si no, el fin de flujo llega
/// como siempre y el reproductor recarga. Un 4xx acaba igual en fin de flujo.
abstract final class LiveReconnect {
  // `reconnect=1` ya lo pone mpv por su cuenta; lo que faltaba para un canal
  // (que no se puede rebobinar) es `reconnect_streamed`. Va escrito para que
  // no dependa de eso. OJO: FFmpeg repone igual una conexión que CALLA (agota
  // los 5 s de espera) que una que el servidor cierra, y en el primer caso abre
  // la nueva con la vieja aún sin soltar (`http_seek_internal`): un instante
  // con dos. Si el proveedor la rechaza, sigue la vieja y todo va como antes.
  static const standard =
      'reconnect=1,reconnect_at_eof=1,reconnect_streamed=1,reconnect_delay_max=2';

  static String _options = standard;
  static String get options => _options;

  static final _plainShapes = <String>{}, _plainUrls = <String>{};

  /// Las opciones con las que abrir [url]. Se mira la ruta tal como se pide
  /// (antes de cualquier redirección) y sin la consulta: un flujo continuo
  /// acaba en `.ts` o va SIN extensión, que es como se pide por defecto un
  /// canal de un panel Xtream (`/usuario/clave/123`). Con cualquier otra
  /// extensión (`.m3u8`, `.mpd`…), nunca: para FFmpeg, acabar de leer una lista
  /// HLS es un fin de archivo, y con `reconnect_at_eof` la vuelve a pedir sin
  /// parar y no llega a abrir. Como una dirección sin extensión también puede
  /// ser una lista, [LiveReconnectGuard] vigila y [givenUp] lo recuerda.
  static String optionsFor(String url) {
    final shape = _shape(url);
    if (shape == null) return '';
    if (_plainShapes.contains(shape) ||
        _plainUrls.contains(url) ||
        _suspended.contains(url)) {
      return '';
    }
    return _options;
  }

  /// Servidor y forma de la dirección (`.ts` o sin extensión); `null` si no es
  /// un flujo continuo.
  static String? _shape(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return null;
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    if (extension != '' && extension != 'ts') return null;
    return '${uri.authority} $extension';
  }

  /// Reponer la conexión de [url] no trajo nada: hasta cerrar la app se abre
  /// como siempre. [neverPlayed]: ni llegó a verse (lo que pasa con una lista),
  /// y entonces vale para las direcciones de esa forma de su servidor.
  static void givenUp(String url, {required bool neverPlayed}) {
    final shape = _shape(url);
    if (neverPlayed && shape != null) _plainShapes.add(shape);
    _plainUrls.add(url);
  }

  static final _suspended = <String>{};

  /// [url] se quedó callado: mientras no vuelva a ir bien ([resume]) se abre
  /// como siempre, que es quien sabe tratar a un servidor colgado con una sola
  /// conexión.
  static void suspend(String url) => _suspended.add(url);
  static void resume(String url) => _suspended.remove(url);

  @visibleForTesting
  static void forgetSession() {
    _plainShapes.clear();
    _plainUrls.clear();
    _suspended.clear();
  }

  /// Las pruebas miden también cómo era sin esto.
  @visibleForTesting
  static set options(String value) => _options = value;
}

/// Tope a las reconexiones internas: si FFmpeg repone la conexión y en [limit]
/// no entra nada, avisa UNA vez para volver al reintento de siempre. Que nunca
/// quede un bucle callado (una lista HLS pedida sin parar, un servidor que
/// acepta y no manda).
class LiveReconnectGuard {
  LiveReconnectGuard({
    required this.marker,
    required this.onStuck,
    this.limit = const Duration(seconds: 10),
    this.every = const Duration(seconds: 1),
  });

  /// Algo que cambia mientras el canal va (por dónde va la imagen). `null`: ahora
  /// no se puede saber (en pausa), y esa mirada no cuenta.
  final String? Function() marker;
  final void Function() onStuck;
  final Duration limit, every;

  Timer? _timer;
  String? _mark;
  int _still = 0, _quiet = 0, _burst = 0;

  String? _burstMark;

  /// Reposiciones seguidas, sin que la imagen se mueva, que ya son un bucle.
  static const burst = 8;

  /// FFmpeg acaba de reponer la conexión.
  void reconnected() {
    _quiet = 0;
    if (_closed) return;
    // Una lista HLS pedida en bucle: varias por segundo y la imagen sin
    // moverse. No hace falta esperar al tope.
    final now = marker();
    if (now != null) {
      if (now != _burstMark) {
        _burstMark = now;
        _burst = 0;
      }
      if (++_burst >= burst) {
        cancel();
        _burst = 0;
        return onStuck();
      }
    }
    if (_timer != null) return;
    _mark = null;
    _still = 0;
    _timer = Timer.periodic(every, (_) => _tick());
  }

  void _tick() {
    final now = marker();
    if (now == null) return;
    final max = limit.inMilliseconds ~/ every.inMilliseconds;
    if (_mark != null && now != _mark) {
      _still = 0; // entran datos
    } else {
      _still++;
    }
    _mark = now;
    if (_still >= max) {
      cancel();
      return onStuck();
    }
    // Hace rato que no repone nada: el canal va bien.
    if (++_quiet > max) cancel();
  }

  bool _closed = false;

  /// Se acabó el reproductor: un aviso que llegue tarde ya no arma nada.
  void dispose() {
    _closed = true;
    cancel();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Un canal que CALLA sin cerrar. FFmpeg, con la reconexión puesta, a los 5 s
/// abre otra conexión sin haber soltado la primera: dos a la vez, y hay cuentas
/// que solo admiten una. Esto se adelanta: si en [limit] no entra nada, avisa
/// para recargar como se hacía siempre (primero se cierra, luego se abre).
class LiveSilenceWatch {
  LiveSilenceWatch({
    required this.marker,
    required this.onSilence,
    required this.onFlowing,
    this.limit = const Duration(milliseconds: 3500),
    this.healthy = const Duration(seconds: 10),
    this.every = const Duration(milliseconds: 500),
  });

  /// Hasta dónde llega lo descargado. `null` o vacío: no se sabe (en pausa,
  /// abriendo, sin las opciones puestas) y esa mirada no cuenta.
  final Future<String?> Function() marker;
  final void Function() onSilence, onFlowing;
  final Duration limit, healthy, every;

  Timer? _timer;
  String? _mark;
  int _still = 0, _flow = 0;
  bool _busy = false;

  void start() => _timer ??= Timer.periodic(every, (_) => unawaited(_tick()));

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    String? now;
    try {
      now = await marker();
    } catch (_) {
    } finally {
      _busy = false;
    }
    if (_timer == null) return;
    if (now == null || now.isEmpty) {
      _mark = null;
      _still = _flow = 0;
      return;
    }
    if (now != _mark) {
      _mark = now;
      _still = 0;
      if (++_flow == healthy.inMilliseconds ~/ every.inMilliseconds) {
        onFlowing();
      }
      return;
    }
    _flow = 0;
    if (++_still < limit.inMilliseconds ~/ every.inMilliseconds) return;
    _mark = null;
    _still = 0;
    onSilence();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
