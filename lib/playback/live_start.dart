import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../diagnostics/live_events.dart';
import '../services/mpv_properties.dart';

/// «Empezar cuando haya N s»: un canal en directo no enseña el primer
/// fotograma hasta tener N segundos guardados por delante.
///
/// A 1,00× un directo solo tiene el colchón que había al empezar: el de la
/// ráfaga del proveedor (10–19 s, y mpv arranca por su principio: se conserva
/// entera) o, si el proveedor no manda ráfaga, lo que se espere aquí. Con
/// ráfaga no se espera nada: llega de golpe.
abstract final class LiveStart {
  static const choices = [0, 2, 4, 6, 8, 10];

  /// De fábrica, 8 s. Medido en TV con un proveedor real: pausas de entrega
  /// de 3,5 s de mediana y 7,7 s de máximo, y empalmes de 5,4 s; arrancando
  /// en cuanto se podía (a los ~2 s) quedaban a veces 3–5 s de colchón y la
  /// imagen se paraba. Su ráfaga (10–17 s) tarda 2–6 s en llegar: esperando a
  /// tener 8 s, la mayoría de los canales arranca a los 2–5 s; el que no los
  /// da, a los 6 ([maxWait]).
  static const defaultSeconds = 8;

  static int nearest(int seconds) => choices.reduce(
      (a, b) => (b - seconds).abs() < (a - seconds).abs() ? b : a);

  /// Tras vaciarse el colchón a mitad de canal, lo mínimo que se espera a
  /// tener antes de seguir. A 1,00× el colchón ya no crece: lo que se rehaga
  /// aquí es lo que queda hasta cambiar de canal. Por eso la espera se adapta
  /// a cómo entrega el proveedor ([refillFor]).
  static const refillSeconds = 2;

  /// Techo de esa espera.
  static const refillCeiling = 10.0;

  /// Las pausas de entrega que cuentan: las de los últimos minutos.
  static const pauseMemory = Duration(minutes: 5);

  /// Dos vaciados en menos de esto: el colchón rehecho no bastó, al techo.
  static const repeatWithin = Duration(minutes: 2);

  /// Lo que hay que rehacer tras un vaciado: algo más que la pausa de entrega
  /// más larga vista ([longestPause], en segundos), para que la siguiente no
  /// lo vuelva a vaciar; al techo si los vaciados se repiten. Nunca más que el
  /// tope del ajuste «Búfer» ([limit]).
  static double refillFor({
    required double longestPause,
    required bool repeated,
    required int limit,
  }) {
    var wait = repeated ? refillCeiling : longestPause * 1.3;
    if (wait < refillSeconds) wait = refillSeconds.toDouble();
    if (wait > refillCeiling) wait = refillCeiling;
    if (wait > limit) wait = limit.toDouble();
    return (wait * 2).ceil() / 2;
  }

  /// Nunca se espera más que esto sobre lo pedido: un proveedor que entrega
  /// más despacio que el reloj no retrasa el zapeo sin fin.
  static const grace = Duration(milliseconds: 1500);

  /// Ni, al abrir, más que esto en total desde que llega el primer dato: los
  /// proveedores medidos mandan su ráfaga en 2–6 s, y pasado ese rato lo que
  /// no ha llegado ya solo llega a tiempo real. El canal lento no paga más.
  static const maxWait = Duration(seconds: 6);

  /// Lo más que se retiene el arranque con [seconds] elegidos.
  static Duration startLimit(int seconds) {
    final asked = Duration(seconds: seconds) + grace;
    return asked < maxWait ? asked : maxWait;
  }
}

/// Lleva `cache-pause*` de mpv: al abrir, esperar a tener [seconds]; ya en
/// marcha, lo del directo ([paced]: tras un vaciado, parar UNA vez a rehacer
/// un colchón que aguante las pausas de este proveedor; si no, como antes del
/// ajuste, sin parar nunca).
class LiveStartGate {
  LiveStartGate(
    this.player, {
    required this.seconds,
    required this.paced,
    required this.limit,
    Future<void> Function(String name, String value)? write,
    Future<String> Function(String name)? read,
    DateTime Function()? clock,
    void Function(String event, Map<String, Object?> data)? log,
    bool timer = true,
  })  : _write = write ?? ((n, v) => MpvProperties.write(player!, n, v)),
        _read = read ??
            ((n) => MpvProperties.read(player!, n)
                .timeout(const Duration(seconds: 1), onTimeout: () => '')),
        _now = clock ?? DateTime.now,
        _log = log ?? LiveEvents.instance.note,
        _useTimer = timer;

  final Player? player;

  /// «Empezar cuando haya N s»; 0 = enseguida.
  final int seconds;
  final bool paced;

  /// El tope del ajuste «Búfer».
  final int limit;
  final Future<void> Function(String name, String value) _write;
  final Future<String> Function(String name) _read;
  final DateTime Function() _now;
  final void Function(String event, Map<String, Object?> data) _log;
  final bool _useTimer;

  /// Al abrir se mira a menudo (se espera al primer fotograma); ya en marcha,
  /// una vez por segundo: son lecturas a mpv en una TV de 32 bits.
  static const every = Duration(milliseconds: 250);
  static const steadyEvery = Duration(seconds: 1);

  Timer? _timer;
  bool _busy = false, _disposed = false;
  bool _opening = false, _forced = false;
  DateTime? _armedAt, _dataAt;
  double? _firstPosition;

  // En marcha.
  bool _played = false, _held = false, _counted = false, _released = false;
  DateTime? _backAt, _stalledSince, _advancedAt, _lastSteady;
  double? _cacheEnd, _applied, _told, _lastBuffer, _lastPosition;

  /// Parado rehaciendo el colchón con la emisión ya de vuelta: la imagen está
  /// quieta a propósito, no es un canal colgado.
  bool get rebuilding => _held && _counted && _backAt != null && !_released;
  final List<(DateTime, double)> _pauses = [];
  final List<DateTime> _drains = [];

  /// Hace algo: con 0 s y el búfer de 15 (como antes) no toca nada.
  bool get active => seconds > 0 || paced;

  /// Esperando a tener [seconds] antes del primer fotograma.
  bool get waiting => _opening;

  /// Justo antes de abrir un canal (también al recargarlo).
  Future<void> arm() async {
    if (_disposed || !active) return;
    _opening = seconds > 0;
    _forced = _released = _held = _counted = _played = false;
    _armedAt = _now();
    _dataAt = _backAt = _stalledSince = _advancedAt = _lastSteady = null;
    _firstPosition = _cacheEnd = _lastBuffer = _lastPosition = null;
    // Otro canal, otro proveedor: lo visto del anterior no cuenta.
    _pauses.clear();
    _drains.clear();
    try {
      if (seconds > 0) {
        _applied = null;
        await Future.wait([
          _write('cache-pause', 'yes'),
          _write('cache-pause-initial', 'yes'),
          _write('cache-pause-wait', '$seconds'),
        ]);
      } else {
        await _steady();
      }
    } catch (_) {}
    if (_useTimer) _timer ??= Timer.periodic(every, (_) => tick());
  }

  /// Lo del canal ya en marcha.
  Future<void> _steady() async {
    final wait = _refill(_now());
    _applied = wait;
    await Future.wait([
      _write('cache-pause', paced ? 'yes' : 'no'),
      _write('cache-pause-initial', 'no'),
      _write('cache-pause-wait', '$wait'),
    ]);
  }

  double _refill(DateTime now) {
    _pauses.removeWhere((p) => now.difference(p.$1) > LiveStart.pauseMemory);
    var longest = _pauses.fold<double>(0, (a, p) => p.$2 > a ? p.$2 : a);
    // La que está en curso también cuenta: suele ser la que lo ha vaciado.
    if (_stalledSince case final since?) {
      final sofar = now.difference(since).inMilliseconds / 1000;
      if (sofar > longest) longest = sofar;
    }
    return LiveStart.refillFor(
        longestPause: longest, repeated: _repeated(now), limit: limit);
  }

  bool _repeated(DateTime now) =>
      _drains.where((d) => now.difference(d) <= LiveStart.repeatWithin).length >=
      2;

  @visibleForTesting
  Future<void> tick() async {
    if (_busy || _disposed) return;
    if (!_opening) {
      if (!paced) return;
      final now = _now();
      if (_lastSteady case final last?
          when now.difference(last) < steadyEvery) {
        return;
      }
      _lastSteady = now;
    }
    _busy = true;
    try {
      final v = await Future.wait([
        _read('demuxer-cache-duration'),
        _read('time-pos'),
        _read('paused-for-cache'),
        _read('pause'),
        _read('demuxer-cache-time'),
        _read('demuxer-cache-idle'),
        _read('seeking'),
      ]);
      if (_disposed) return;
      final buffer = double.tryParse(v[0]);
      final position = double.tryParse(v[1]);
      final held = v[2] == 'yes';
      final userPaused = v[3] == 'yes';
      final now = _now();
      if (_opening) {
        // Antes del primer fotograma mpv puede no dar aún la posición: el
        // plazo cuenta desde que hay algo guardado.
        if (buffer == null) return;
        if (buffer > 0) _dataAt ??= now;
        if (position != null) _firstPosition ??= position;
        final moving = !held &&
            position != null &&
            position > _firstPosition! + 0.1;
        if (moving || (!held && userPaused && buffer >= seconds)) {
          _opening = false;
          _played = true;
          _log('precarga n=$seconds', {
            'espera_ms': now.difference(_armedAt!).inMilliseconds,
            'bufer': buffer.toStringAsFixed(1),
            'motivo': _forced ? 'plazo' : 'listo',
          });
          await _steady();
          return;
        }
        if (!_forced &&
            _dataAt != null &&
            now.difference(_dataAt!) >= LiveStart.startLimit(seconds)) {
          // Ya se ha esperado lo elegido: con lo que haya.
          _forced = true;
          await _write('cache-pause-wait', '0');
        }
        return;
      }
      if (!paced || buffer == null || position == null) return;
      _firstPosition ??= position;
      if (!held && position > _firstPosition! + 0.1) _played = true;
      _delivery(double.tryParse(v[4]), idle: v[5] == 'yes', now: now);

      // Un vaciado es que la imagen se quede sin emisión mientras se veía.
      // Que mpv pare por una pausa del usuario o por un salto del retroceso
      // no lo es, y no cuenta para «se repiten».
      final before = _lastPosition;
      final jumped = before != null &&
          (position < before - 0.5 || position > before + 5);
      final low = (_lastBuffer ?? buffer) < 2;
      _lastBuffer = buffer;
      _lastPosition = position;
      if (!held) {
        _counted = false;
      } else if (!_held && !_counted) {
        _counted =
            _played && !userPaused && v[6] != 'yes' && !jumped && low;
        if (_counted) {
          // Se ha vaciado: se rehace de una vez un colchón que aguante.
          _drains.add(now);
          _drains.removeWhere(
              (d) => now.difference(d) > LiveStart.repeatWithin);
          _backAt = null;
          _released = false;
          final wait = _refill(now);
          _applied = _told = wait;
          await _write('cache-pause-wait', '$wait');
          _log('bufer rehacer', {
            'espera_s': wait,
            'motivo': _repeated(now)
                ? 'repetido'
                : wait > LiveStart.refillSeconds
                    ? 'pausa'
                    : 'minimo',
          });
        }
      }
      final draining = held && _counted && !userPaused;
      _held = held;
      if (_released) {
        if (held) return;
        _released = false;
      }
      final wait = _refill(now);
      if (wait != _applied) {
        _applied = wait;
        await _write('cache-pause-wait', '$wait');
      }
      // La pausa que lo vació resultó más larga de lo visto hasta ahí: se dice
      // una vez, cuando ha vuelto la emisión y ya se sabe cuánto duró.
      if (draining && _stalledSince == null && wait != _told) {
        _told = wait;
        _log('bufer rehacer sube', {'espera_s': wait});
      }
      if (!draining) return;
      // La parada tampoco se alarga sin fin: desde que vuelve la emisión, lo
      // pedido y un poco más.
      if (buffer < 0.5) return;
      _backAt ??= now;
      final most = Duration(milliseconds: (wait * 1000).round()) +
          LiveStart.grace;
      if (now.difference(_backAt!) >= most) {
        _released = true;
        _applied = null;
        _log('bufer rehacer', {
          'motivo': 'plazo',
          'bufer': buffer.toStringAsFixed(1),
        });
        await _write('cache-pause-wait', '0');
      }
    } catch (_) {
      // Sin lectura: la siguiente.
    } finally {
      _busy = false;
    }
  }

  /// Apunta las pausas de entrega: ratos en que no llega emisión nueva.
  void _delivery(double? end, {required bool idle, required DateTime now}) {
    if (end == null) return;
    final before = _cacheEnd;
    _cacheEnd = end;
    if (before == null || end > before + 0.01 || end < before - 1) {
      final since = _stalledSince;
      _stalledSince = null;
      _advancedAt = now;
      if (since != null) {
        final secs = now.difference(since).inMilliseconds / 1000;
        if (secs >= 1) _pauses.add((now, secs));
      }
      return;
    }
    // mpv no lee porque ya tiene lo que quería: eso no es el proveedor.
    if (idle) {
      _stalledSince = null;
      _advancedAt = now;
      return;
    }
    // Desde la última vez que se vio llegar algo: se mira una vez por segundo.
    _stalledSince ??= _advancedAt ?? now;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
