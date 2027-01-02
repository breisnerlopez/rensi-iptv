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
  static const choices = [0, 2, 4, 6, 10];
  static const defaultSeconds = 4;

  static int nearest(int seconds) => choices.reduce(
      (a, b) => (b - seconds).abs() < (a - seconds).abs() ? b : a);

  /// Tras vaciarse el colchón a mitad de canal, el SUELO: lo mínimo que se
  /// espera a tener antes de seguir (menos que esto es un parpadeo de imagen).
  ///
  /// Parado, el colchón solo crece con lo que entregue el proveedor, y a 1,00×
  /// cada segundo de colchón que se rehaga es un segundo de imagen parada. Por
  /// eso lo que se pide de más ([refillFor]) es un OBJETIVO que solo se espera
  /// mientras la emisión sigue llegando; con el suelo en la mano y sin que
  /// llegue nada, se vuelve ([refillStall], [refillPatience]).
  static const refillSeconds = 2;

  /// Techo del suelo cuando los vaciados se encadenan ([floorFor]).
  static const refillFloorCeiling = 4;

  /// Vaciados más juntos que esto suben el suelo: mejor una parada algo más
  /// larga que muchas cortas seguidas.
  static const floorWithin = Duration(seconds: 20);

  /// El suelo de esta parada: [refillSeconds], y 1 s más por cada vaciado
  /// anterior en [floorWithin] ([recent] los cuenta, con este), hasta
  /// [refillFloorCeiling]. El objetivo nunca es menos que el suelo.
  static double floorFor({required int recent}) {
    final floor = refillSeconds + (recent > 1 ? recent - 1 : 0);
    return (floor > refillFloorCeiling ? refillFloorCeiling : floor).toDouble();
  }

  /// Techo del objetivo.
  static const refillCeiling = 10.0;

  /// Las pausas de entrega que cuentan: las de los últimos minutos.
  static const pauseMemory = Duration(minutes: 5);

  /// Dos vaciados en menos de esto se anotan como repetidos (`repetido=1`).
  /// Ya no se pide más objetivo por ello: si el proveedor no dio para él,
  /// pedir más solo alarga la parada (medido en TV: 18 s y después 20,8 s
  /// parado para salir con 2,3 s de colchón).
  static const repeatWithin = Duration(minutes: 2);

  /// Parado, con el suelo ya en la mano y este rato sin que llegue nada: la
  /// ráfaga del proveedor se acabó y ha empezado otra pausa de las suyas.
  /// Seguir parado sería esperar con imagen que enseñar: se vuelve.
  static const refillStall = Duration(seconds: 1);

  /// Lo más que dura la parada DESDE QUE VUELVE la emisión, llegue al ritmo
  /// que llegue: después, con lo que haya. (Antes era «objetivo + 1,5 s»: hasta
  /// 11,5 s, sobre lo que hubiera durado la pausa.)
  static const refillPatience = Duration(milliseconds: 3500);

  /// Una parada por vaciado que dure esto se explica en pantalla (el aviso de
  /// conexión), también la primera del canal: nunca más de unos segundos
  /// parado solo con la rueda.
  static const noticeAfter = Duration(seconds: 3);

  /// El objetivo tras un vaciado: algo más que la pausa de entrega más larga
  /// vista ([longestPause], en segundos), para que la siguiente no lo vuelva a
  /// vaciar. Nunca más que el tope del ajuste «Búfer» ([limit]). Un proveedor
  /// que tras su pausa manda de golpe lo atrasado lo da enseguida; al que no,
  /// no se le espera ([refillStall], [refillPatience]).
  static double refillFor({required double longestPause, required int limit}) {
    var wait = longestPause * 1.3;
    if (wait < refillSeconds) wait = refillSeconds.toDouble();
    if (wait > refillCeiling) wait = refillCeiling;
    if (wait > limit) wait = limit.toDouble();
    return (wait * 2).ceil() / 2;
  }

  /// Nunca se espera más que esto sobre lo pedido: un proveedor que entrega
  /// más despacio que el reloj no retrasa el zapeo sin fin.
  static const grace = Duration(milliseconds: 1500);
}

/// Lleva `cache-pause*` de mpv: al abrir, esperar a tener [seconds]; ya en
/// marcha, lo del directo ([paced]: tras un vaciado, parar lo justo: hasta
/// tener el suelo y, mientras la emisión siga llegando, un colchón que aguante
/// las pausas de este proveedor; si no, como antes del ajuste, sin parar
/// nunca).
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
    this.onLongStop,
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

  /// La parada por vaciado en curso ya dura [LiveStart.noticeAfter]: hay que
  /// decirlo. Una vez por parada.
  final void Function()? onLongStop;
  final Future<void> Function(String name, String value) _write;
  final Future<String> Function(String name) _read;
  final DateTime Function() _now;
  final void Function(String event, Map<String, Object?> data) _log;
  final bool _useTimer;

  static const every = Duration(milliseconds: 250);

  Timer? _timer;
  bool _busy = false, _disposed = false;
  bool _opening = false, _forced = false;
  DateTime? _armedAt, _dataAt;
  double? _firstPosition;

  // En marcha.
  bool _played = false, _held = false, _released = false;
  DateTime? _backAt, _stalledSince, _stopAt;
  String? _why;
  bool _toldStop = false;

  /// El usuario pausó en mitad de una parada a rehacer, y mpv sigue sin tener
  /// con qué seguir: al quitar la pausa es la MISMA parada, no otro vaciado.
  bool _userPaused = false;
  double _longest = 0, _floor = 0;
  double? _cacheEnd, _applied, _told;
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
    _forced = _released = _held = _played = _userPaused = false;
    _floor = 0;
    _armedAt = _now();
    _dataAt = _backAt = _stalledSince = _stopAt = null;
    _why = null;
    _firstPosition = _cacheEnd = null;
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
    _longest = longest;
    final wait = LiveStart.refillFor(longestPause: longest, limit: limit);
    // Con vaciados encadenados el suelo sube, y el objetivo con él.
    return _floor > wait && _floor <= limit ? _floor : wait;
  }

  bool _repeated(DateTime now) =>
      _drains.where((d) => now.difference(d) <= LiveStart.repeatWithin).length >=
      2;

  @visibleForTesting
  Future<void> tick() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final v = await Future.wait([
        _read('demuxer-cache-duration'),
        _read('time-pos'),
        _read('paused-for-cache'),
        _read('pause'),
        _read('demuxer-cache-time'),
        _read('demuxer-cache-idle'),
      ]);
      if (_disposed) return;
      final buffer = double.tryParse(v[0]);
      final position = double.tryParse(v[1]);
      final held = v[2] == 'yes';
      final userPaused = v[3] == 'yes';
      final now = _now();
      if (_opening) {
        if (buffer == null || position == null) return;
        _dataAt ??= now;
        _firstPosition ??= position;
        final moving = !held && position > _firstPosition! + 0.1;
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
            now.difference(_dataAt!) >=
                Duration(seconds: seconds) + LiveStart.grace) {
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

      final draining = held && !userPaused && _played;
      if (!held) _userPaused = false;
      if (draining && !_held && _userPaused) {
        // Vuelve de una pausa del usuario y sigue vacío: la parada continúa.
        _userPaused = false;
        _stopAt = now;
        _toldStop = false;
        _why = null;
        _released = false;
        _log('bufer rehacer sigue', {'espera_s': _refill(now), 'suelo_s': _floor});
      } else if (draining && !_held) {
        // Se ha vaciado: se para lo justo a rehacer colchón.
        _drains.add(now);
        _drains.removeWhere(
            (d) => now.difference(d) > LiveStart.repeatWithin);
        _stopAt = now;
        _toldStop = false;
        _backAt = null;
        _why = null;
        _released = false;
        _floor = LiveStart.floorFor(
          recent: _drains
              .where((d) => now.difference(d) <= LiveStart.floorWithin)
              .length,
        );
        final wait = _refill(now);
        _applied = _told = wait;
        await _write('cache-pause-wait', '$wait');
        _log('bufer rehacer', {
          'espera_s': wait,
          'motivo': _longest * 1.3 > LiveStart.refillSeconds ? 'pausa' : 'minimo',
          'pausa_s': _longest.toStringAsFixed(1),
          'suelo_s': _floor,
          'repetido': _repeated(now) ? 1 : 0,
        });
      } else if (!draining && _held) {
        // Ha vuelto la imagen (o la ha parado el usuario): lo que costó.
        _userPaused = userPaused && held;
        _finished(now, buffer, userPaused ? 'usuario' : _why ?? 'lleno');
      }
      _held = draining;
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
      if (!_toldStop &&
          _stopAt != null &&
          now.difference(_stopAt!) >= LiveStart.noticeAfter) {
        _toldStop = true;
        onLongStop?.call();
      }
      // Sin nada que enseñar no hay qué decidir: manda el proveedor (y, si
      // calla del todo, el relevo y el reintento de siempre).
      if (buffer < 0.5) return;
      _backAt ??= now;
      // Al objetivo llega mpv solo. Antes de eso se vuelve si seguir parado ya
      // no compra nada: hay suelo y la emisión ha dejado de llegar (otra pausa
      // del proveedor: esperarla parado con imagen en la mano es congelar de
      // más), o ya se ha esperado lo que se espera desde que volvió.
      final stalled = _stalledSince;
      final String? why;
      if (buffer >= _floor &&
          stalled != null &&
          now.difference(stalled) >= LiveStart.refillStall) {
        why = 'sin_entrega';
      } else if (now.difference(_backAt!) >= LiveStart.refillPatience) {
        why = 'plazo';
      } else {
        why = null;
      }
      if (why != null) {
        _released = true;
        _applied = null;
        _why = why;
        await _write('cache-pause-wait', '0');
      }
    } catch (_) {
      // Sin lectura: la siguiente.
    } finally {
      _busy = false;
    }
  }

  /// `bufer rehacer fin`: por qué se volvió y los segundos reales de imagen
  /// parada (`parado_s`), de ellos los que no llegó nada (`sin_datos_s`).
  void _finished(DateTime now, double buffer, String why) {
    final stop = _stopAt;
    if (stop == null) return;
    _stopAt = null;
    String secs(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(1);
    _log('bufer rehacer fin', {
      'motivo': why,
      'parado_s': secs(now.difference(stop)),
      'sin_datos_s': secs((_backAt ?? now).difference(stop)),
      'bufer': buffer.toStringAsFixed(1),
    });
  }

  /// Apunta las pausas de entrega: ratos en que no llega emisión nueva.
  void _delivery(double? end, {required bool idle, required DateTime now}) {
    if (end == null) return;
    final before = _cacheEnd;
    _cacheEnd = end;
    if (before == null || end > before + 0.01 || end < before - 1) {
      final since = _stalledSince;
      _stalledSince = null;
      if (since != null) {
        final secs = now.difference(since).inMilliseconds / 1000;
        if (secs >= 1) _pauses.add((now, secs));
      }
      return;
    }
    // mpv no lee porque ya tiene lo que quería: eso no es el proveedor.
    if (idle) {
      _stalledSince = null;
      return;
    }
    _stalledSince ??= now;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
