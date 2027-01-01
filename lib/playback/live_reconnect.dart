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
  // `reconnect=0`, escrito: mpv pone `reconnect=1` por su cuenta, y ese repone
  // también una conexión que CALLA (agota los 5 s de espera) abriendo la nueva
  // con la vieja aún sin soltar (`http_seek_internal`): dos a la vez, que una
  // cuenta de una conexión no admite (medido en TV: tres veces en 26 s de
  // servidor colgado). Con `reconnect_at_eof` solo se repone tras un cierre
  // limpio del servidor, que ya soltó la suya; si calla, fin de flujo: se ve
  // lo que quede de colchón y recarga el reproductor, de una en una.
  static const standard =
      'reconnect=0,reconnect_at_eof=1,reconnect_streamed=1,reconnect_delay_max=2';

  static String _options = standard;
  static String get options => _options;

  static final _plainUrls = <String>{};

  /// Las opciones con las que abrir [url]. Se mira la ruta tal como se pide
  /// (antes de cualquier redirección) y sin la consulta: un flujo continuo
  /// acaba en `.ts` o va SIN extensión, que es como se pide por defecto un
  /// canal de un panel Xtream (`/usuario/clave/123`). Con cualquier otra
  /// extensión (`.m3u8`, `.mpd`…), nunca: para FFmpeg, acabar de leer una lista
  /// HLS es un fin de archivo, y con `reconnect_at_eof` la vuelve a pedir sin
  /// parar y no llega a abrir. Como una dirección sin extensión también puede
  /// ser una lista, [LiveReconnectGuard] vigila y [givenUp] lo recuerda.
  static String optionsFor(String url) {
    if (!_continuous(url)) return '';
    if (_plainUrls.contains(url)) {
      return '';
    }
    return _options;
  }

  /// La dirección parece un flujo continuo: `.ts` o sin extensión.
  static bool _continuous(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) return false;
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return extension == '' || extension == 'ts';
  }

  /// [url] resultó ser una lista (o algo que reponer no arregla): hasta cerrar
  /// la app ese canal se abre como siempre. Solo ese canal: los demás del
  /// mismo servidor pueden ser flujos continuos.
  static void givenUp(String url) => _plainUrls.add(url);

  @visibleForTesting
  static void forgetSession() {
    _plainUrls.clear();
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

  /// [list]: con la señal de una lista HLS en bucle; si no, solo que en
  /// [limit] no avanzó nada.
  final void Function(bool list) onStuck;
  final Duration limit, every;

  Timer? _timer;
  String? _mark;
  int _still = 0, _quiet = 0, _burst = 0;

  String? _burstAt;

  /// Se abre (o reabre) un canal: la cuenta del bucle empieza de cero.
  void opened() {
    _burst = 0;
    _burstAt = null;
  }

  /// Reposiciones seguidas en el mismo punto que ya son un bucle.
  static const burst = 8;

  /// FFmpeg acaba de reponer la conexión.
  /// [at]: el punto del flujo que dice FFmpeg.
  void reconnected([String? at]) {
    _quiet = 0;
    if (_closed) return;
    // Una lista HLS pedida en bucle: FFmpeg la repone una y otra vez en el
    // MISMO punto (el tamaño de la lista). Un canal que se corta no: cada vez
    // es otro punto. Cuenta por apertura ([opened]) y también en pausa.
    if (at != null) {
      if (at != _burstAt) {
        _burstAt = at;
        _burst = 0;
      }
      if (++_burst >= burst) {
        cancel();
        _burst = 0;
        return onStuck(true);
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
      return onStuck(false);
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
