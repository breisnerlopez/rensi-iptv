import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/widgets/player/controls/seek_accumulator.dart';

/// Qué gestos están activados (Ajustes → Reproducción → Gestos).
@immutable
class TouchGestureSettings {
  const TouchGestureSettings({
    this.brightness = true,
    this.volume = true,
    this.seek = true,
    this.doubleTap = true,
    this.speedOnHold = true,
    this.step = const Duration(seconds: 10),
  });

  final bool brightness, volume, seek, doubleTap, speedOnHold;

  /// Lo que salta un doble toque.
  final Duration step;
}

/// Lo que hacen los gestos. Lo cumple la capa de controles.
abstract interface class TouchGestureTarget {
  Duration get position;

  /// Cero si no se puede saltar (directo, o aún sin cargar).
  Duration get duration;

  void toggleChrome();
  void playOrPause();

  /// Destino provisional mientras se arrastra o se encadenan toques; null al
  /// acabar. [taps] distingue los toques del arrastre.
  void previewSeek(Duration? target, Duration from, {required bool taps});
  void seekTo(Duration target);

  Future<double?> readLevel(TouchLevel level);
  void setLevel(TouchLevel level, double value);
  void levelDone();

  /// true = llenar la pantalla; false = ver el vídeo entero.
  void setZoom(bool fill);
  void holdSpeed(bool on);
}

enum TouchLevel { brightness, volume }

enum _Drag { undecided, ignored, seek, level, pinch }

/// Gestos sobre el vídeo. No pinta nada: los convierte en órdenes.
///
/// Un único reconocedor de escala lleva arrastres y pellizco. Con uno de arrastre
/// y otro de pellizco, el segundo dedo llegaría tarde y el primero ya habría
/// movido el volumen.
class TouchGestures extends StatefulWidget {
  const TouchGestures({
    super.key,
    required this.target,
    required this.settings,
    required this.child,
  });

  final TouchGestureTarget target;
  final TouchGestureSettings settings;
  final Widget child;

  /// Entre dos toques para que cuenten como doble.
  static const Duration doubleTapGap = Duration(milliseconds: 260);

  /// Tras un doble toque, los siguientes suman sin repetirlo.
  static const Duration burstGap = Duration(milliseconds: 650);

  /// Franja de cada borde que es del sistema: barra de estado, atrás, inicio.
  static const double edge = 24;

  /// Lo que se recorre arrastrando de lado a lado.
  static Duration sweep(Duration duration) {
    final s = (duration.inSeconds * 0.15).round();
    return Duration(seconds: s.clamp(60, 600));
  }

  @override
  State<TouchGestures> createState() => _TouchGesturesState();
}

class _TouchGesturesState extends State<TouchGestures> {
  TouchGestureTarget get _t => widget.target;
  TouchGestureSettings get _s => widget.settings;

  // Toques.
  Timer? _single;
  Offset? _firstTap;
  Timer? _burst;
  int _side = 0;
  Duration? _tapTarget;
  Duration _tapFrom = Duration.zero;

  // Arrastres y pellizco.
  _Drag _drag = _Drag.undecided;
  bool _untilUp = false;
  Offset _down = Offset.zero;
  Offset _base = Offset.zero;
  Duration _from = Duration.zero;
  Duration? _seekTarget;
  TouchLevel _level = TouchLevel.volume;
  double? _levelBase;
  bool _holding = false;

  Size get _size => context.size ?? MediaQuery.sizeOf(context);

  @override
  void dispose() {
    _single?.cancel();
    _burst?.cancel();
    super.dispose();
  }

  // --- Toques ----------------------------------------------------------------

  /// -1 izquierda, 1 derecha, 0 centro. Físicos: la línea de tiempo no se
  /// invierte en árabe.
  int _sideOf(Offset p) {
    final x = p.dx / _size.width;
    return x < 0.35 ? -1 : (x > 0.65 ? 1 : 0);
  }

  void _onTapUp(TapUpDetails d) {
    final p = d.localPosition;
    if (_burst != null && _sideOf(p) == _side) return _step(_side);
    if (!_s.doubleTap) return _t.toggleChrome();
    final first = _firstTap;
    if (_single != null && first != null) {
      _single!.cancel();
      _single = null;
      if ((first - p).distance < kDoubleTapSlop && _onDoubleTap(p)) return;
      // Dos toques sueltos en sitios distintos: el primero ya no cuenta.
    }
    _firstTap = p;
    _single = Timer(TouchGestures.doubleTapGap, () {
      _single = null;
      if (mounted) _t.toggleChrome();
    });
  }

  bool _onDoubleTap(Offset p) {
    final side = _sideOf(p);
    if (side == 0) {
      _t.playOrPause();
      return true;
    }
    if (_t.duration <= Duration.zero) {
      _t.toggleChrome();
      return true;
    }
    _side = side;
    _tapFrom = _t.position;
    _tapTarget = null;
    _step(side);
    return true;
  }

  void _step(int side) {
    final duration = _t.duration;
    if (duration <= Duration.zero) return _endBurst();
    _tapTarget = SeekAccumulator.clampTarget(
      (_tapTarget ?? _tapFrom) + _s.step * side,
      duration,
    );
    _t.previewSeek(_tapTarget, _tapFrom, taps: true);
    _burst?.cancel();
    _burst = Timer(TouchGestures.burstGap, _endBurst);
  }

  /// Un solo salto al terminar de tocar: cada uno vuelve a llenar el búfer.
  void _endBurst() {
    _burst?.cancel();
    _burst = null;
    final target = _tapTarget;
    _tapTarget = null;
    if (!mounted) return;
    if (target != null) _t.seekTo(target);
    _t.previewSeek(null, _tapFrom, taps: true);
  }

  // --- Arrastres y pellizco --------------------------------------------------

  bool _inSystemEdge(Offset p) {
    final g = MediaQuery.systemGestureInsetsOf(context);
    final size = _size;
    double least(double v) => v < TouchGestures.edge ? TouchGestures.edge : v;
    return p.dy < least(g.top) ||
        p.dy > size.height - least(g.bottom) ||
        p.dx < g.left ||
        p.dx > size.width - g.right;
  }

  void _onScaleStart(ScaleStartDetails d) {
    if (_untilUp) return;
    if (_burst != null) _endBurst();
    _drag = d.pointerCount >= 2
        ? _Drag.pinch
        : (_holding || _inSystemEdge(_down) ? _Drag.ignored : _Drag.undecided);
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_untilUp) return;
    switch (_drag) {
      case _Drag.ignored:
        return;
      case _Drag.pinch:
        if (d.scale > 1.12) _t.setZoom(true);
        if (d.scale < 0.89) _t.setZoom(false);
      case _Drag.undecided:
        _decide(d.localFocalPoint);
      case _Drag.seek:
        final duration = _t.duration;
        if (duration <= Duration.zero) return;
        final dx = d.localFocalPoint.dx - _base.dx;
        final moved = TouchGestures.sweep(duration) * (dx / _size.width);
        _seekTarget = SeekAccumulator.clampTarget(_from + moved, duration);
        _t.previewSeek(_seekTarget, _from, taps: false);
      case _Drag.level:
        final base = _levelBase;
        if (base == null) return;
        final dy = _base.dy - d.localFocalPoint.dy;
        _t.setLevel(_level, (base + dy / (_size.height * 0.7)).clamp(0.0, 1.0));
    }
  }

  void _decide(Offset p) {
    final move = p - _down;
    if (move.distance < kTouchSlop) return;
    _base = p;
    if (move.dx.abs() > move.dy.abs()) {
      if (!_s.seek || _t.duration <= Duration.zero) {
        _drag = _Drag.ignored;
        return;
      }
      _from = _t.position;
      _seekTarget = null;
      _drag = _Drag.seek;
      return;
    }
    _level = _down.dx < _size.width / 2
        ? TouchLevel.brightness
        : TouchLevel.volume;
    if (!(_level == TouchLevel.brightness ? _s.brightness : _s.volume)) {
      _drag = _Drag.ignored;
      return;
    }
    _drag = _Drag.level;
    _levelBase = null;
    final level = _level;
    unawaited(
      _t.readLevel(level).then((v) {
        if (mounted && _drag == _Drag.level && _level == level) _levelBase = v;
      }),
    );
  }

  void _onScaleEnd(ScaleEndDetails d) {
    final was = _drag;
    _drag = _Drag.undecided;
    if (!_untilUp) {
      if (was == _Drag.seek) {
        final target = _seekTarget;
        // Un segundo dedo convierte el arrastre en pellizco: no se salta.
        if (target != null && d.pointerCount == 0) _t.seekTo(target);
        _t.previewSeek(null, _from, taps: false);
      } else if (was == _Drag.level) {
        _t.levelDone();
      }
    }
    // Al soltar un pellizco, el dedo que queda no debe mover el volumen.
    if (was == _Drag.pinch) _untilUp = true;
    if (d.pointerCount == 0) _untilUp = false;
  }

  /// El sistema se queda el gesto (INICIO, pantalla apagada, una llamada).
  /// Flutter lo cuenta después como un final normal: cancelar no confirma.
  void _cancel() {
    final was = _drag;
    if (was != _Drag.seek && was != _Drag.level) return;
    _drag = _Drag.ignored;
    _seekTarget = null;
    if (was == _Drag.seek) {
      _t.previewSeek(null, _from, taps: false);
    } else {
      _t.levelDone();
    }
  }

  void _hold(bool on) {
    if (_holding == on) return;
    _holding = on;
    _t.holdSpeed(on);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        // El reconocedor avisa cuando el dedo ya se ha movido; lo que decide el
        // lado y el borde es dónde se apoyó.
        if (_fingers.isEmpty) _down = e.localPosition;
        _fingers.add(e.pointer);
      },
      onPointerUp: (e) => _lifted(e.pointer),
      onPointerCancel: (e) {
        _cancel();
        _lifted(e.pointer);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Quien usa lector de pantalla tiene los botones y su propia acción.
        excludeFromSemantics: true,
        onTapUp: _onTapUp,
        onLongPressStart: _s.speedOnHold ? (_) => _hold(true) : null,
        onLongPressEnd: _s.speedOnHold ? (_) => _hold(false) : null,
        onLongPressCancel: _s.speedOnHold ? () => _hold(false) : null,
        onScaleStart: _onScaleStart,
        onScaleUpdate: _onScaleUpdate,
        onScaleEnd: _onScaleEnd,
        child: widget.child,
      ),
    );
  }

  final Set<int> _fingers = {};

  void _lifted(int pointer) {
    _fingers.remove(pointer);
    if (_fingers.isEmpty) _untilUp = false;
  }
}
