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

  static final _plainHosts = <String>{}, _plainUrls = <String>{};

  /// Las opciones con las que abrir [url]. SOLO un flujo continuo: la ruta
  /// acaba en `.ts`. Nunca una lista HLS: para FFmpeg, acabar de leer la lista
  /// es un fin de archivo, y con `reconnect_at_eof` la vuelve a pedir sin parar
  /// y no llega a abrir. Lo que no se sabe qué es (sin extensión, otra) se abre
  /// como siempre. Y como una dirección `.ts` puede acabar siendo una lista
  /// (redirección), [LiveReconnectGuard] vigila y [givenUp] lo recuerda.
  static String optionsFor(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.path.toLowerCase().endsWith('.ts')) return '';
    if (_plainHosts.contains(uri.authority) || _plainUrls.contains(url)) {
      return '';
    }
    return _options;
  }

  /// Reponer la conexión de [url] no trajo datos: hasta cerrar la app se abre
  /// como siempre. [neverPlayed]: ni llegó a verse (lo que pasa con una lista),
  /// y entonces vale para todo su servidor.
  static void givenUp(String url, {required bool neverPlayed}) {
    final host = Uri.tryParse(url)?.authority;
    if (neverPlayed && host != null) _plainHosts.add(host);
    _plainUrls.add(url);
  }

  @visibleForTesting
  static void forgetSession() {
    _plainHosts.clear();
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
  final void Function() onStuck;
  final Duration limit, every;

  Timer? _timer;
  String? _mark;
  int _still = 0, _quiet = 0;

  /// FFmpeg acaba de reponer la conexión.
  void reconnected() {
    _quiet = 0;
    if (_closed || _timer != null) return;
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
