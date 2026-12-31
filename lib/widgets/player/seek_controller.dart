import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// Salto acumulado y acelerado del mando (solo VOD). Las pulsaciones seguidas en
/// la misma dirección suman sobre un objetivo pendiente (10 s → 30 s → 60 s) y el
/// salto real se hace UNA vez, 350 ms tras la última, para no rebufferizar en
/// cada paso. No pinta nada: avisa por [onTarget].
class SeekController {
  SeekController({
    required this.player,
    required this.isAlive,
    required this.onTarget,
    required this.onCommitted,
  });

  final Player Function() player;

  /// Falso con el widget desmontado o el motor liberado: no tocar el motor.
  final bool Function() isAlive;

  /// Objetivo proyectado y duración, en cada pulsación.
  final void Function(Duration target, Duration duration) onTarget;

  /// La posición acaba de saltar (reinicia la vigilancia del directo).
  final VoidCallback onCommitted;

  static const int _maxLevel = 2;
  static const Duration _escalateEvery = Duration(milliseconds: 750);

  Duration? _pending;
  Timer? _commitTimer;
  Timer? _graceTimer;
  int _level = 0;
  DateTime? _lastEscalationAt;
  DateTime? _lastPressAt;
  bool _forward = true;
  bool _wasPlaying = true;
  bool _grace = false; // ventana del rebúfer tras el salto

  /// Hay un salto pendiente o recomponiéndose: un `playing=false` o un búfer en
  /// este momento son transitorios, no una pausa ni un corte.
  bool get isBusy => _pending != null || _grace;

  void step({required bool forward}) {
    final state = player().state;
    final dur = state.duration;
    if (dur <= Duration.zero) return; // sin duración fiable (no es VOD)
    final now = DateTime.now();
    final gap = _lastPressAt == null ? null : now.difference(_lastPressAt!);
    _lastPressAt = now;
    if (_pending == null ||
        _forward != forward ||
        (gap != null && gap > const Duration(milliseconds: 900))) {
      _level = 0;
      _lastEscalationAt = now;
      _forward = forward;
      _wasPlaying = state.playing || _grace;
      _pending = state.position;
    } else if (shouldEscalateSeek(
      level: _level,
      lastEscalation: _lastEscalationAt,
      now: now,
      maxLevel: _maxLevel,
      every: _escalateEvery,
    )) {
      _level++;
      _lastEscalationAt = now;
    }
    final step = seekStepForLevel(_level);
    var target = _pending! + (forward ? step : -step);
    // Tope 1 s antes del final: un salto EXACTO al final competiría con el
    // evento `completed` y el avance automático de la serie.
    final cap =
        dur > const Duration(seconds: 1) ? dur - const Duration(seconds: 1) : dur;
    if (target > cap) target = cap;
    if (target < Duration.zero) target = Duration.zero;
    _pending = target;
    onTarget(target, dur);
    _commitTimer?.cancel();
    _commitTimer = Timer(const Duration(milliseconds: 350),
        () => _commit(resume: _wasPlaying));
  }

  /// Salto absoluto inmediato (el móvil que controla la TV).
  void jumpTo(Duration target, {required bool resume}) {
    _pending = target;
    _commit(resume: resume);
  }

  void _commit({required bool resume}) {
    final target = _pending;
    _commitTimer?.cancel();
    _commitTimer = null;
    _pending = null;
    _level = 0;
    if (target == null || !isAlive()) return;
    player().seek(target);
    onCommitted();
    _graceTimer?.cancel();
    _grace = resume;
    if (resume) {
      // Algunas cajas se quedan en búfer sin reanudar tras un salto.
      player().play();
      _graceTimer =
          Timer(const Duration(milliseconds: 1200), () => _grace = false);
    }
  }

  /// El usuario pulsa play/pausa alrededor de un salto: cerrarlo SIN reanudar,
  /// para que mande su pulsación.
  void settleForManualToggle() {
    if (!isBusy) return;
    _wasPlaying = false;
    _graceTimer?.cancel();
    _grace = false;
    if (_pending != null) _commit(resume: false);
  }

  /// Descarta el salto sin ejecutarlo (cambio de episodio).
  void cancel() {
    _commitTimer?.cancel();
    _commitTimer = null;
    _graceTimer?.cancel();
    _pending = null;
    _level = 0;
    _grace = false;
  }

  void dispose() {
    _commitTimer?.cancel();
    _graceTimer?.cancel();
  }
}

/// Seek step by escalation LEVEL (0..N): starts fine (10s) and ramps gently to a
/// moderate cap (60s) — never to high minutes, so holding the arrow accelerates
/// controllably without racing past the end.
@visibleForTesting
Duration seekStepForLevel(int level) {
  switch (level) {
    case 0:
      return const Duration(seconds: 10);
    case 1:
      return const Duration(seconds: 30);
    default:
      return const Duration(seconds: 60);
  }
}

/// Whether the seek step should escalate one level. Throttled by TIME (not per
/// key event) so a fast KeyRepeat can't rocket the step to its cap: at most one
/// level per [every] of holding, capped at [maxLevel].
@visibleForTesting
bool shouldEscalateSeek({
  required int level,
  required DateTime? lastEscalation,
  required DateTime now,
  int maxLevel = 2,
  Duration every = const Duration(milliseconds: 750),
}) {
  if (level >= maxLevel) return false;
  return lastEscalation == null || now.difference(lastEscalation) >= every;
}
