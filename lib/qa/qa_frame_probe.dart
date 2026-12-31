import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'qa_bridge.dart';

/// Balizas `FRAME` (fluidez, cada 5 s si se pintó algo), `MEM` (cada 30 s) y
/// `ERROR` (excepciones de Flutter).
class QaFrameProbe {
  QaFrameProbe(this._bridge);
  final QaBridge _bridge;
  final List<FrameTiming> _frames = [];

  void start() {
    SchedulerBinding.instance.addTimingsCallback(_frames.addAll);
    Timer.periodic(const Duration(seconds: 5), (_) => _flush());
    Timer.periodic(const Duration(seconds: 30), (_) => memory());
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      _bridge.beacon('ERROR', {
        'error': '${details.exception}',
        'where': details.context?.toString(),
      });
      previous?.call(details);
    };
  }

  void memory() => _bridge.beacon('MEM', {
        'rssMb': ProcessInfo.currentRss >> 20,
        'maxMb': ProcessInfo.maxRss >> 20,
      });

  void _flush() {
    if (_frames.isEmpty) return;
    _bridge.beacon('FRAME', summarize([
      for (final f in _frames)
        (f.buildDuration.inMicroseconds, f.rasterDuration.inMicroseconds),
    ]));
    _frames.clear();
  }

  /// Percentiles en ms. Construcción y pintado van en hilos distintos, así que
  /// un cuadro se pierde si CUALQUIERA de los dos pasa de su hueco (16,7 ms).
  static Map<String, Object?> summarize(List<(int, int)> micros) {
    num at(Iterable<int> values, double q) {
      final sorted = values.toList()..sort();
      final v = sorted[((sorted.length - 1) * q).round()];
      return (v / 100).round() / 10;
    }

    final build = micros.map((f) => f.$1), raster = micros.map((f) => f.$2);
    return {
      'n': micros.length,
      'late': micros.where((f) => f.$1 > 16667 || f.$2 > 16667).length,
      'build': [at(build, .5), at(build, .9), at(build, .99)],
      'raster': [at(raster, .5), at(raster, .9), at(raster, .99)],
    };
  }
}
