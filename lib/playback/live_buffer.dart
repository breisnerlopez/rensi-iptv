import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../diagnostics/live_events.dart';
import '../services/mpv_properties.dart';

/// El colchón de la TV en vivo: cuántos segundos de emisión se guardan por
/// delante de lo que se ve, para que un corte corto no llegue a la pantalla.
///
/// Un proveedor de TS continuo manda una ráfaga al conectar (10–19 s, medido) y
/// después entrega a tiempo real: el colchón se queda donde lo dejó la ráfaga.
/// Pedirle más al motor no lo hace crecer; lo único que lo hace crecer sin
/// parar la imagen es verla un poco más despacio ([LiveBufferController]).
abstract final class LiveBuffer {
  static const choices = [15, 30, 60];

  /// De fábrica, 60 s (decisión del dueño): quien nunca tocó el ajuste los
  /// lleva; lo elegido a mano se respeta, también 15.
  ///
  /// El colchón no puede ser mayor que el retraso con que se ve el canal, y
  /// ese retraso solo crece viéndolo más despacio: desde los ~15 s de la
  /// ráfaga, a 0,96× son unos 19 min hasta 60 s. Pedir otra ráfaga no lo
  /// acorta (trae emisión ya pasada, no futura).
  ///
  /// Ojo para quien toque el relevo: su vigilante de silencio usa un techo de
  /// 12 s pensado para un colchón de ~15 s; con 60 s corta antes de lo que
  /// haría falta. No se ha tocado.
  static const defaultSeconds = 60;

  /// El valor de antes de existir el ajuste.
  static const legacySeconds = 15;

  /// La opción más cercana a un valor guardado (una copia de otra versión).
  static int nearest(int seconds) => choices.reduce(
      (a, b) => (b - seconds).abs() < (a - seconds).abs() ? b : a);

  /// Con 15 s (elegidos a mano) no hay nada de esto (ni caché distinta, ni
  /// ritmo, ni aviso nuevo): el directo va exactamente como antes del ajuste.
  static bool paced(int seconds) => seconds > legacySeconds;

  /// Lo que se reserva por segundo: un canal 4K a 20 Mbps.
  static const _bytesPerSecond = 20 * 1000 * 1000 ~/ 8;
  static const _mib = 1024 * 1024;

  /// Con el plano de vídeo (TV de 32 bits) el tope ya medido es 96 MiB; sin él,
  /// 128. Con 96 MiB, 60 s caben hasta ~13 Mbps; un 4K a 20 Mbps se queda en
  /// unos 40 s, y [LiveBufferController] lo da por alcanzado ahí.
  static int forwardBytes(int seconds, {required bool plane}) {
    if (!paced(seconds)) return (plane ? 96 : 128) * _mib;
    final want = (seconds * _bytesPerSecond / _mib).ceil();
    return want.clamp(32, plane ? 96 : 128) * _mib;
  }

  /// El objetivo del canal abierto, para quien ajusta el tope al enganchar el
  /// plano.
  static int current = defaultSeconds;

  /// LA función que decide la caché de mpv en directo. [rewind]: con el
  /// retroceso en directo encendido, lo guardado va a un archivo y los topes
  /// de memoria pasan a contar solo el índice ([LiveRewindCache]); lo demás
  /// (pausa para rellenar, lectura por delante) sigue siendo lo del objetivo.
  static Map<String, String> cacheOptions({
    required int seconds,
    bool plane = false,
    LiveRewindCache? rewind,
  }) {
    current = seconds;
    if (rewind != null) {
      return {
        ...cacheOptions(seconds: seconds, plane: plane),
        'cache-on-disk': 'yes',
        'demuxer-cache-dir': rewind.directory,
        // mpv borra su archivo al cerrar el canal.
        'demuxer-cache-unlink-files': 'whendone',
        // Con la caché en disco estos topes cuentan solo el índice en memoria
        // (~20 KB por segundo de vídeo).
        'demuxer-max-bytes': '${rewind.indexBytes}',
        'demuxer-max-back-bytes': '${4 * _mib}',
        'demuxer-donate-buffer': 'yes',
        // En pausa se sigue recibiendo hasta llenar la ventana; ahí mpv deja
        // de leer solo.
        'cache-secs': '${rewind.keepSeconds}',
        // Un directo no deja saltar en origen: se salta dentro de lo guardado.
        'demuxer-seekable-cache': 'yes',
      };
    }
    // Con 15 s, EXACTAMENTE la caché de antes del ajuste: lo de abajo es de
    // 30 y 60 s.
    if (!paced(seconds)) {
      return const {
        'cache': 'yes',
        'cache-on-disk': 'no',
        'demuxer-max-bytes': '128MiB',
        'demuxer-max-back-bytes': '32MiB',
        'demuxer-readahead-secs': '15',
        'cache-pause': 'no',
      };
    }
    return {
      'cache': 'yes',
      // En la memoria interna de una TV, la caché en disco da tirones.
      'cache-on-disk': 'no',
      'demuxer-max-bytes': '${forwardBytes(seconds, plane: plane) ~/ _mib}MiB',
      // Lo ya visto solo sirve para retroceder: sin retroceso, no se guarda.
      // Y mpv, de fábrica, le presta a lo ya visto lo que no se use por
      // delante: con 15 s de colchón en 128 MiB eran más de 100 MiB de emisión
      // ya vista (la memoria nativa subía 100 MB en 4–5 min, medido en TV).
      'demuxer-max-back-bytes': '0',
      'demuxer-donate-buffer': 'no',
      // Algo más que el objetivo: mpv deja de leer al llegar aquí.
      'demuxer-readahead-secs': '${seconds + readaheadMargin}',
      // Con el colchón a cero, una pausa corta para rellenar antes que ir a
      // trompicones; nunca al abrir.
      'cache-pause': 'yes',
      'cache-pause-wait': '1.5',
      'cache-pause-initial': 'no',
    };
  }

  static const readaheadMargin = 5;
}

/// La caché del retroceso en directo: dónde se guarda y cuánto.
@immutable
class LiveRewindCache {
  const LiveRewindCache({
    required this.directory,
    required this.keepSeconds,
    required this.indexBytes,
  });

  /// Carpeta del archivo de caché (una por reproductor).
  final String directory;

  /// Segundos que mpv puede tener guardados por delante (la ventana).
  final int keepSeconds;

  /// Tope del índice en memoria.
  final int indexBytes;
}

/// Lo que se le lee al motor en cada mirada.
@immutable
class LiveBufferSample {
  const LiveBufferSample({
    required this.buffer,
    required this.position,
    this.input,
    this.forwardBytes,
    this.userPaused = false,
    this.waiting = false,
    this.fixedRate = false,
    this.reason = '',
    this.audioKnown = true,
  });

  /// Segundos guardados por delante.
  final double buffer;
  final double position;

  /// Bytes por segundo que llegan; null si el motor no lo dice.
  final double? input;
  final int? forwardBytes;
  final bool userPaused;

  /// mpv se ha parado a rellenar (`paused-for-cache`).
  final bool waiting;

  /// No se puede tocar el ritmo: lo eligió el usuario, o el sonido sale tal
  /// cual al receptor (passthrough) y no se puede estirar.
  final bool fixedRate;
  final String reason;

  /// Ya se sabe por dónde sale el sonido. Hasta entonces no se baja el ritmo:
  /// podría ser passthrough.
  final bool audioKnown;
}

/// Decide el ritmo y el aviso de conexión. Sin motor ni reloj propios: se le da
/// una muestra cada [every] y contesta.
///
/// - Por debajo del objetivo: 0,96× (con el tono corregido no se nota; es lo
///   que se aleja un PAL de un cine) hasta alcanzarlo; después, 1,00×. Nunca
///   más de 1×: no se «alcanza el directo».
/// - Aviso solo si quedan menos de [noticeBelow] s y se está vaciando, o si la
///   imagen se ha parado. Mientras el colchón cubra el corte, silencio.
class LiveBufferController {
  LiveBufferController({
    required this.target,
    required this.maxBytes,
    void Function(String event, Map<String, Object?> data)? log,
  })  : _log = log ?? LiveEvents.instance.note,
        _goal = target.toDouble();

  final int target;

  /// El tope de la caché por delante; con el plano de vídeo baja.
  int maxBytes;
  final void Function(String event, Map<String, Object?> data) _log;

  static const every = Duration(seconds: 2);
  static const gainRate = 0.96;

  /// Por debajo de objetivo − esto se vuelve a ganar retraso.
  static const hysteresis = 3.0;

  /// Por debajo de esto se gana retraso ya, sin esperar a confirmarlo.
  static const low = 2.0;
  static const noticeBelow = 3.0;
  static const noticeClear = 5.0;

  /// Tanto tiempo más despacio sin que el colchón suba (tocarían casi 10 s):
  /// el objetivo no se alcanza en este canal y se fija en lo alcanzado. Nunca
  /// se queda a 0,96× persiguiendo algo que no llega.
  static const giveUpAfter = Duration(minutes: 4);

  /// Tope al tiempo TOTAL más despacio en un canal: si tras tanto rato a
  /// 0,96× (sumando todas las veces) el colchón no ha ganado [netGain] s netos
  /// —un colchón que nunca pasa de 2 s, o un canal que pierde en cada corte lo
  /// que gana—, se fija en lo alcanzado y ya no se vuelve a ir despacio hasta
  /// cambiar de canal.
  static const netWindow = Duration(minutes: 10);
  static const netGain = 5.0;

  /// Parte del tope de memoria que se da por aprovechable al calcular cuántos
  /// segundos caben.
  static const fitShare = 0.85;

  double rate = 1;
  bool notice = false;

  /// La imagen se mueve y queda colchón: lo que pase con la conexión no se ve.
  bool get covers => _played && !notice && _still == 0;

  /// mpv está parado rellenando (`paused-for-cache`), según la última mirada.
  bool refilling = false;

  double _goal;
  bool _announced = false, _settled = false;

  /// El objetivo con el que se trabaja: el elegido o, si no cabe en memoria o
  /// el canal no da más, lo que se puede alcanzar.
  double get effective => _goal;
  bool _played = false;
  int _still = 0, _under = 0, _steady = 0;
  double? _lastPosition, _logged;
  final List<double> _recent = [];
  int _gainTicks = 0;
  double _gainFrom = 0, _gainMid = 0;
  int _slowTicks = 0;
  double? _slowFrom;
  bool _spent = false;
  String _why = '';

  void update(LiveBufferSample s) {
    refilling = s.waiting;
    _picture(s);
    if (!_announced) {
      // En cada apertura, y no al crearlo: el registro solo apunta con el
      // canal abierto.
      _announced = true;
      _target();
    }
    _fit(s);
    _level(s);
    _rate(s);
    _notice(s);
    _recent.add(s.buffer);
    if (_recent.length > 5) _recent.removeAt(0);
  }

  void _level(LiveBufferSample s) {
    final before = _logged;
    if (before != null && (s.buffer - before).abs() < 5) return;
    _logged = s.buffer;
    _log('bufer nivel=${s.buffer.toStringAsFixed(1)}', {
      if (s.forwardBytes case final b?) 'mb': (b / 1048576).toStringAsFixed(1),
    });
  }

  void _target() => _log('bufer objetivo=$target', {
        'efectivo': _goal.round(),
        'tope_mb': maxBytes ~/ (1024 * 1024),
      });

  /// Cuántos segundos de este canal caben en el tope de memoria. Con la caché
  /// en disco (retroceso) el tope solo cuenta el índice y no limita.
  void _fit(LiveBufferSample s) {
    final bytes = s.forwardBytes;
    if (_settled || bytes == null || bytes <= 0 || s.buffer < 5) return;
    final fits = maxBytes * fitShare / (bytes / s.buffer);
    final goal = fits < target ? fits : target.toDouble();
    // El caudal de un canal baila: solo cuenta un cambio de varios segundos.
    if ((goal - _goal).abs() < 3) return;
    _goal = goal;
    _target();
  }

  /// El motor ha vuelto a abrir (recarga o cambio de canal): lo que se sabía de
  /// la imagen ya no vale. El aviso, si estaba, sigue hasta que se vea.
  void reopened() {
    _played = false;
    refilling = false;
    _still = _under = _steady = 0;
    _lastPosition = null;
    _recent.clear();
    // Un objetivo rebajado (tope de bytes, servidor que no da más) era de
    // aquel canal: el siguiente empieza con el elegido.
    _goal = target.toDouble();
    _gainTicks = _slowTicks = 0;
    _slowFrom = null;
    _announced = _settled = _spent = false;
    // Cada canal empieza a 1,00×: aún no se sabe por dónde sale su sonido
    // (podría ser passthrough) ni cuánto colchón trae.
    if (rate != 1) {
      rate = 1;
      _why = 'apertura';
      _log('ritmo 1.00', {'motivo': 'apertura'});
    }
  }

  void _picture(LiveBufferSample s) {
    var before = _lastPosition;
    // Un salto: es otra apertura, no la imagen que avanza.
    if (before != null &&
        (s.position < before - 1 || s.position > before + 10)) {
      reopened();
      before = null;
    }
    _lastPosition = s.position;
    if (s.userPaused) {
      _still = 0;
      return;
    }
    final moved = before != null && s.position > before + 0.2 && !s.waiting;
    if (moved) {
      _played = true;
      _still = 0;
    } else if (before != null) {
      _still++;
    }
  }

  void _rate(LiveBufferSample s) {
    if (s.fixedRate) return _set(1, s, s.reason);
    final capped =
        s.forwardBytes != null && s.forwardBytes! >= maxBytes * 0.9;
    if (rate < 1) {
      _gainTicks++;
      if (s.buffer >= _goal) {
        // Llegar es avanzar: la cuenta del tope total empieza de nuevo.
        _slowTicks = 0;
        _slowFrom = null;
        return _set(1, s, 'objetivo');
      }
      if (capped) {
        _settle(s);
        return _set(1, s, 'tope_bytes');
      }
      _slowFrom ??= s.buffer;
      if (every * ++_slowTicks >= netWindow) {
        if (s.buffer < _slowFrom! + netGain) {
          _spent = true;
          _settle(s);
          return _set(1, s, 'sin_progreso');
        }
        _slowTicks = 0;
        _slowFrom = s.buffer;
      }
      final half = giveUpAfter.inSeconds ~/ every.inSeconds ~/ 2;
      if (_gainTicks == half) _gainMid = s.buffer;
      if (every * _gainTicks >= giveUpAfter) {
        // Ni ha subido en todo el rato ni está subiendo ahora (un colchón que
        // se vació por una entrega lenta y se está rehaciendo no cuenta).
        if (s.buffer < _gainFrom + 2 &&
            s.buffer < _gainMid + 1 &&
            s.buffer > low) {
          _settle(s);
          return _set(1, s, 'sin_avance');
        }
        _gainTicks = 0;
        _gainFrom = s.buffer;
      }
      return;
    }
    if (capped || !s.audioKnown || _spent) return;
    _under = s.buffer < _goal - hysteresis ? _under + 1 : 0;
    // Tres muestras seguidas: la caché baila un segundo arriba y abajo.
    if (_under >= 3 || (s.buffer < low && s.buffer < _goal)) {
      _gainTicks = 0;
      _gainFrom = s.buffer;
      // Un objetivo rebajado no baja de ahí, pero tampoco se queda en nada.
      if (_settled && s.buffer < low) {
        _settled = false;
        _goal = target.toDouble();
      }
      _set(gainRate, s, s.buffer < low ? 'bufer_bajo' : 'ganar');
    }
  }

  /// El objetivo se queda en lo alcanzado hasta la próxima apertura.
  void _settle(LiveBufferSample s) {
    _goal = s.buffer;
    _settled = true;
    _target();
  }

  void _set(double next, LiveBufferSample s, String why) {
    if (next == rate && (why == _why || !_fixed(why))) return;
    rate = next;
    _why = why;
    _under = 0;
    _log('ritmo ${next.toStringAsFixed(2)}', {
      'motivo': why,
      'bufer': s.buffer.toStringAsFixed(1),
    });
  }

  static bool _fixed(String why) => why == 'usuario' || why == 'passthrough';

  void _notice(LiveBufferSample s) {
    if (s.userPaused) return _say(false, s, '');
    if (!_played) return;
    final stopped = s.waiting || _still >= 2;
    final peak = _recent.fold<double>(0, (a, b) => a > b ? a : b);
    final draining = s.buffer < noticeBelow &&
        ((s.input != null && s.input! <= 0) || peak - s.buffer >= 1.5);
    if (stopped) return _say(true, s, 'imagen_parada');
    if (draining) return _say(true, s, 'bufer_bajo');
    if (!notice) return;
    // Para quitarlo: que se vea y que haya vuelto a llenarse, o que lleve un
    // rato sin bajar.
    final before = _recent.isEmpty ? s.buffer : _recent.last;
    _steady = s.buffer >= before - 0.2 ? _steady + 1 : 0;
    if (s.buffer >= noticeClear || _steady >= 3) _say(false, s, '');
  }

  void _say(bool on, LiveBufferSample s, String why) {
    if (on == notice) return;
    notice = on;
    _steady = 0;
    _log('aviso_conexion', {
      'estado': on ? 'si' : 'no',
      if (on) 'motivo': why,
      'bufer': s.buffer.toStringAsFixed(1),
    });
  }
}

/// Mira el motor cada dos segundos y le aplica lo que decide el controlador.
class LiveBufferDriver {
  LiveBufferDriver(
    this.player, {
    required int seconds,
    this.onChange,
  }) : controller = LiveBufferController(
          target: seconds,
          maxBytes: LiveBuffer.forwardBytes(seconds, plane: false),
        ) {
    _timer = Timer.periodic(LiveBufferController.every, (_) => tick());
  }

  final Player player;
  final LiveBufferController controller;

  /// Ha cambiado el aviso (o si el colchón cubre): hay que repintar.
  final VoidCallback? onChange;
  Timer? _timer;
  bool _busy = false, _disposed = false;

  bool get notice => controller.notice;
  bool get covers => controller.covers;

  static const _names = [
    'demuxer-cache-duration',
    'time-pos',
    'cache-speed',
    'demuxer-cache-state',
    'pause',
    'paused-for-cache',
    'speed',
    'audio-out-params/format',
    'demuxer-max-bytes',
    'aid',
  ];

  @visibleForTesting
  Future<void> tick() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final values = await Future.wait(_names.map((n) =>
          MpvProperties.read(player, n)
              .timeout(const Duration(seconds: 1), onTimeout: () => '')));
      if (_disposed) return;
      final p = Map.fromIterables(_names, values);
      final buffer = double.tryParse(p['demuxer-cache-duration']!);
      final position = double.tryParse(p['time-pos']!);
      // Sin canal abierto (o reabriendo) no hay nada que decidir.
      if (buffer == null || position == null) {
        controller.reopened();
        await _apply(p['speed']!);
        return;
      }
      final format = p['audio-out-params/format']!;
      final passthrough = format.startsWith('spdif');
      final user = player.state.rate != 1;
      final most = int.tryParse(p['demuxer-max-bytes']!);
      if (most != null && most > 0) controller.maxBytes = most;
      final before = (controller.notice, controller.covers);
      controller.update(LiveBufferSample(
        buffer: buffer,
        position: position,
        input: double.tryParse(p['cache-speed']!),
        forwardBytes: forwardBytesOf(p['demuxer-cache-state']!),
        userPaused: p['pause'] == 'yes',
        waiting: p['paused-for-cache'] == 'yes',
        fixedRate: user || passthrough,
        reason: user ? 'usuario' : 'passthrough',
        audioKnown: format.isNotEmpty || p['aid'] == 'no',
      ));
      await _apply(p['speed']!);
      if (before != (controller.notice, controller.covers)) onChange?.call();
    } catch (_) {
      // Sin muestra: la siguiente.
    } finally {
      _busy = false;
    }
  }

  /// Deja el motor al ritmo que dice el controlador. El que eligió el usuario
  /// es suyo: no se toca.
  Future<void> _apply(String speed) async {
    final now = double.tryParse(speed);
    if (player.state.rate != 1 || now == null) return;
    if ((now - controller.rate).abs() <= 0.001) return;
    await MpvProperties.write(
        player, 'speed', controller.rate.toStringAsFixed(2));
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}

/// `fw-bytes` de `demuxer-cache-state` (JSON), o null si no lo da.
int? forwardBytesOf(String state) {
  if (state.isEmpty) return null;
  try {
    final v = (jsonDecode(state) as Map)['fw-bytes'];
    return v is num ? v.toInt() : null;
  } catch (_) {
    return null;
  }
}
