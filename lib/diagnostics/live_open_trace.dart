import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/services/provider_gate.dart';

/// Dónde se va el tiempo al abrir un canal en directo, en UNA línea por
/// apertura:
///
/// `RENSI_LIVE 21:03:05.120 apertura fases n=1 frio=1 motivo=inicio fin=imagen
/// total_ms=1840 t_abrir=310 t_pedido=420 t_respuesta=1080 t_dato=1090
/// t_video=1600 t_imagen=1840 conexion_ms=12+15 espera_ms=630
/// conexiones=2 hilo_max_ms=48 panel_antes=0 panel_durante=0`
///
/// Los `t_…` son milisegundos desde que se eligió el canal:
/// - `t_abrir`: la app le pide el canal al motor (antes: ajustes, base de datos,
///   salida de vídeo, cola de sonido; en un zapeo, casi nada).
/// - `t_pedido`: el motor llama al relevo local (lo que tarda mpv en arrancar).
/// - `t_respuesta`: el proveedor contesta con las cabeceras; `conexion_ms`
///   (por conexión, con `+` si redirige; incluye resolver el nombre) y
///   `espera_ms` (lo que
///   calla el proveedor con la conexión ya hecha) lo desglosan.
/// - `t_dato`: el primer trozo del canal sale hacia el motor.
/// - `t_video`: el decodificador sabe qué vídeo es. `t_imagen`: avanza.
///
/// `hilo_max_ms` es el mayor retraso del hilo principal durante la apertura
/// (listas, base de datos o imágenes que compiten). `panel_antes` y
/// `panel_durante`: consultas al panel del proveedor (programación) que
/// estaban en curso al empezar o se lanzaron durante la apertura.
///
/// Mientras dura, retiene [ProviderGate]: esas consultas esperan a la imagen.
class LiveOpenTrace {
  LiveOpenTrace._();

  static final LiveOpenTrace instance = LiveOpenTrace._();

  /// Sin imagen en este tiempo, se apunta lo que haya y se suelta la puerta.
  static const Duration patience = Duration(seconds: 15);

  static const Duration _lagEvery = Duration(milliseconds: 50);

  /// Aperturas de canal desde que nació el proceso.
  int _count = 0;

  Stopwatch? _clock;
  final Map<String, int> _marks = {};
  final Map<String, Object> _extra = {};
  String _why = '';
  Timer? _giveUp, _lagTimer;
  int _lagLast = 0, _lagMax = 0;
  int _panelBefore = 0, _panelStarted = 0;
  Duration? _videoAt, _soundFrom;

  /// Sonando este tiempo sin vídeo (una radio), la apertura se da por hecha.
  static const Duration _soundOnly = Duration(seconds: 4);

  @visibleForTesting
  int Function()? debugNow;

  int get _now => debugNow?.call() ?? _clock?.elapsedMilliseconds ?? 0;

  /// Hay una apertura en marcha (aún sin imagen).
  bool get busy => _clock != null;

  /// Se ha elegido un canal. [why]: `inicio` (se abre el reproductor), `zapeo`
  /// o `reapertura`. [hold]: las consultas al panel esperan a su imagen; una
  /// reapertura (un canal caído que se reabre solo, una y otra vez) no las
  /// retiene: la lista de canales se quedaría sin programación.
  void begin(String why, {bool hold = true}) {
    if (busy) end('otra');
    _count++;
    _why = why;
    _clock = Stopwatch()..start();
    _marks.clear();
    _extra.clear();
    _videoAt = _soundFrom = null;
    _lagLast = _now;
    _lagMax = 0;
    final gate = ProviderGate.instance;
    hold ? gate.hold() : gate.release();
    _panelBefore = gate.running;
    _panelStarted = gate.started;
    _giveUp = Timer(patience, () => end('plazo'));
    _lagTimer = Timer.periodic(_lagEvery, (_) {
      final now = _now;
      final late = now - _lagLast - _lagEvery.inMilliseconds;
      if (late > _lagMax) _lagMax = late;
      _lagLast = now;
    });
  }

  /// Apunta [phase] la primera vez que pasa en esta apertura.
  void mark(String phase) {
    if (!busy) return;
    _marks.putIfAbsent(phase, () => _now);
  }

  /// Un dato suelto de esta apertura.
  void add(String key, Object value) {
    if (busy) _extra[key] = value;
  }

  /// Lo que cuenta el relevo local de esta apertura.
  void relay(String event, Map<String, Object> data) {
    if (!busy) return;
    switch (event) {
      case 'pide':
        mark('pedido');
      case 'abre':
        if (_marks.containsKey('respuesta')) return;
        mark('respuesta');
        for (final key in const [
          'estado',
          'conexion_ms',
          'espera_ms',
          'conexiones',
        ]) {
          if (data[key] case final value?) _extra[key] = value;
        }
      case 'activo':
        mark('dato');
      case 'directo':
        // No es un flujo continuo: lo abre el motor por su cuenta.
        _extra['relevo'] = 'no';
    }
  }

  /// El decodificador ya sabe qué vídeo es.
  void video() => mark('video');

  /// La posición que dice el motor. Con el vídeo ya conocido, que cambie es
  /// la imagen: cierra la apertura.
  void position(Duration at) {
    if (!busy || at <= Duration.zero) return;
    if (!_marks.containsKey('video')) {
      final from = _soundFrom ??= at;
      if (at - from >= _soundOnly) end('sin_video');
      return;
    }
    final first = _videoAt ??= at;
    if (at == first) return;
    mark('imagen');
    end('imagen');
  }

  /// Cierra la apertura en marcha y apunta su línea. [why]: `imagen`, `plazo`
  /// (no llegó), `sin_video` (suena y no hay vídeo), `otra` (se eligió otro
  /// canal antes) o `cierre`.
  void end(String why) {
    final clock = _clock;
    if (clock == null) return;
    final total = _now;
    _clock = null;
    _giveUp?.cancel();
    _lagTimer?.cancel();
    _giveUp = _lagTimer = null;
    LiveEvents.instance.note('apertura fases', {
      'n': _count,
      'frio': _count == 1 ? 1 : 0,
      'motivo': _why,
      'fin': why,
      'total_ms': total,
      for (final MapEntry(:key, :value) in _marks.entries) 't_$key': value,
      ..._extra,
      'hilo_max_ms': _lagMax,
      'panel_antes': _panelBefore,
      'panel_durante': ProviderGate.instance.started - _panelStarted,
    });
    // Si es porque ya se eligió otro canal, el tope de retención sigue
    // contando ([ProviderGate.cap]).
    ProviderGate.instance.release(settled: why != 'otra');
  }

  @visibleForTesting
  void debugReset() {
    _giveUp?.cancel();
    _lagTimer?.cancel();
    _giveUp = _lagTimer = null;
    _clock = null;
    ProviderGate.instance.reset();
    _count = 0;
    _marks.clear();
    _extra.clear();
    debugNow = null;
  }
}
