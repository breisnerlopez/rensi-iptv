import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../diagnostics/live_events.dart';
import '../services/mpv_properties.dart';
import 'live_start.dart';

/// El colchón de la TV en vivo: cuántos segundos de emisión se guardan por
/// delante de lo que se ve, para que un corte corto no llegue a la pantalla.
///
/// Un proveedor de TS continuo manda una ráfaga al conectar (10–19 s, medido) y
/// después entrega a tiempo real: el colchón se queda donde lo dejó la ráfaga.
/// Pedirle más al motor no lo hace crecer, y el directo se ve SIEMPRE a 1,00×
/// (ir más despacio para ganarlo se notaba: fotogramas repetidos a tirones en
/// un panel de 60 Hz). A 1,00× un directo solo gana colchón por la ráfaga o
/// cuando se pausa o se retrocede; el ajuste es el TOPE de lo que entonces se
/// guarda por delante, no un objetivo que se persiga.
abstract final class LiveBuffer {
  static const choices = [15, 30, 60];

  /// De fábrica, 60 s (decisión del dueño): quien nunca tocó el ajuste los
  /// lleva; lo elegido a mano se respeta, también 15.
  ///
  /// El colchón no puede ser mayor que el retraso con que se ve el canal:
  /// en directo puro es el que deja la ráfaga del proveedor, y otra ráfaga no
  /// lo aumenta (trae emisión ya pasada, no futura).
  ///
  /// Ojo para quien toque el relevo: su vigilante de silencio usa un techo de
  /// 12 s pensado para un colchón de ~15 s; con 60 s corta antes de lo que
  /// haría falta. No se ha tocado.
  static const defaultSeconds = 60;

  /// Tras vaciarse el colchón, lo que se espera a tener antes de seguir.
  static const refillSeconds = LiveStart.refillSeconds;

  /// El valor de antes de existir el ajuste.
  static const legacySeconds = 15;

  /// La opción más cercana a un valor guardado (una copia de otra versión).
  static int nearest(int seconds) => choices.reduce(
      (a, b) => (b - seconds).abs() < (a - seconds).abs() ? b : a);

  /// Con 15 s (elegidos a mano) no hay nada de esto (ni caché distinta, ni
  /// aviso nuevo): el directo va exactamente como antes del ajuste.
  static bool paced(int seconds) => seconds > legacySeconds;

  /// Lo que se reserva por segundo: un canal 4K a 20 Mbps.
  static const _bytesPerSecond = 20 * 1000 * 1000 ~/ 8;
  static const _mib = 1024 * 1024;

  /// Con el plano de vídeo (TV de 32 bits) el tope ya medido es 96 MiB; sin él,
  /// 128. Con 96 MiB, 60 s caben hasta ~13 Mbps; un 4K a 20 Mbps se queda en
  /// unos 40 s: mpv deja de leer al llenarlo.
  static int forwardBytes(int seconds, {required bool plane}) {
    if (!paced(seconds)) return (plane ? 96 : 128) * _mib;
    final want = (seconds * _bytesPerSecond / _mib).ceil();
    return want.clamp(32, plane ? 96 : 128) * _mib;
  }

  /// El tope del canal abierto, para quien ajusta el tope al enganchar el
  /// plano.
  static int current = defaultSeconds;

  /// LA función que decide la caché de mpv en directo. [rewind]: con el
  /// retroceso en directo encendido, lo guardado va a un archivo y los topes
  /// de memoria pasan a contar solo el índice ([LiveRewindCache]); lo demás
  /// (pausa para rellenar, lectura por delante) sigue siendo lo del tope.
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
      // Algo más que el tope: mpv deja de leer al llegar aquí.
      'demuxer-readahead-secs': '${seconds + readaheadMargin}',
      // Con el colchón a cero, una parada antes que ir a trompicones: se
      // espera a tener [refillSeconds] de emisión (o, mientras siga llegando,
      // lo que [LiveStartGate] vea que hace falta con este proveedor) y se
      // sigue. Nunca hasta llenar el tope, y nunca al abrir.
      'cache-pause': 'yes',
      'cache-pause-wait': '$refillSeconds',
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
}

/// Decide el aviso de conexión. Sin motor ni reloj propios: se le da una
/// muestra cada [every] y contesta. El ritmo no se toca nunca: el directo va a
/// 1,00×.
///
/// Aviso solo si quedan menos de [noticeBelow] s y se está vaciando, o si la
/// imagen se ha parado. Mientras el colchón cubra el corte, silencio.
class LiveBufferController {
  LiveBufferController({
    required this.limit,
    required this.maxBytes,
    void Function(String event, Map<String, Object?> data)? log,
  }) : _log = log ?? LiveEvents.instance.note;

  /// El tope elegido: segundos que como mucho se guardan por delante.
  final int limit;

  /// El tope de la caché por delante; con el plano de vídeo baja.
  int maxBytes;
  final void Function(String event, Map<String, Object?> data) _log;

  static const every = Duration(seconds: 2);
  static const noticeBelow = 3.0;
  static const noticeClear = 5.0;

  /// Por debajo de esto, y vaciándose, se avisa a la primera mirada; entre
  /// esto y [noticeBelow] hacen falta dos seguidas. Un canal a ráfagas baja de
  /// [noticeBelow] un par de segundos en cada pausa y se repone: avisar ahí
  /// era encender y apagar el cartel en cada ráfaga (23 veces en 7 min, medido
  /// en TV, sin que la imagen se parase).
  static const noticeNow = 1.5;

  /// Con baches que se repiten (dos avisos o paradas en [repeatWindow]
  /// miradas), el aviso no se quita hasta [calmSamples] miradas sin otro
  /// (2 min y 1 min), tampoco por haber colchón: un proveedor a 0,9× se para
  /// cada 20–40 s, y uno a ráfagas apura en cada pausa; quitarlo y ponerlo
  /// cada vez es un parpadeo. Un bache aislado se quita como siempre: con
  /// colchón ([noticeClear]) o tras un rato sin bajar.
  static const repeatWindow = 60, calmSamples = 30;

  /// Una parada a menos miradas que esto del aviso que la anunció es el mismo
  /// bache.
  static const _sameBump = 5;

  /// El aviso, como se REGISTRA (`aviso_conexion`): con baches repetidos se
  /// queda puesto (pegado) para no alternar. Lo que se pinta es [shown].
  bool notice = false;

  /// El cartel en pantalla («Se perdió la conexión. Reintentando…»). Con un
  /// bache aislado, lo mismo que [notice]. Pegado, el texto sería falso sobre
  /// una imagen que no se para: se pinta en el primer y el segundo bache y,
  /// desde ahí, solo mientras la imagen esté parada de verdad.
  bool get shown => notice && (!_sticky || _showBump || _stoppedNow);

  /// La imagen se mueve y queda colchón: lo que pase con la conexión no se ve.
  bool get covers => _played && !shown && _still == 0;

  /// mpv está parado rellenando (`paused-for-cache`), según la última mirada.
  bool refilling = false;

  bool _announced = false;
  bool _played = false;
  int _still = 0, _steady = 0, _samples = 0, _low = 0;
  int _lastOn = -1000, _lastBump = -1000;
  bool _wasWaiting = false;

  /// Pegado: ha habido dos baches en [repeatWindow]. Dura hasta que el aviso
  /// se quita, aunque el primero salga ya de la ventana.
  bool _sticky = false;

  /// El bache en curso es de los que se pintan; la imagen está parada.
  bool _showBump = false, _stoppedNow = false;

  /// En qué mirada empezó cada bache reciente (aviso encendido, o parada con
  /// el aviso ya puesto de antes).
  final List<int> _stops = [];
  double? _lastPosition, _logged;
  final List<double> _recent = [];

  void update(LiveBufferSample s) {
    refilling = s.waiting;
    _samples++;
    // Una parada con el aviso ya puesto de antes es otro bache; si el aviso
    // está apagado, lo cuenta al encenderse.
    if (s.waiting &&
        !_wasWaiting &&
        !s.userPaused &&
        notice &&
        _samples - _lastOn > _sameBump) {
      _bump();
    }
    _wasWaiting = s.waiting;
    _picture(s);
    if (!_announced) {
      // En cada apertura, y no al crearlo: el registro solo apunta con el
      // canal abierto.
      _announced = true;
      _log('bufer tope=$limit', {
        'ritmo': '1.00',
        'tope_mb': maxBytes ~/ (1024 * 1024),
      });
    }
    _level(s);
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

  /// [LiveStartGate] avisa: la imagen lleva unos segundos parada rellenando
  /// tras un vaciado. Se dice ya, sin esperar a la mirada siguiente y aunque
  /// aquí aún no constara que el canal se veía (un vaciado a los pocos
  /// segundos de abrir: antes esa primera parada pasaba entera sin aviso). Lo
  /// quita lo de siempre: colchón rehecho o un rato sin bajar.
  void held() {
    _played = true;
    _wasWaiting = true;
    _stoppedNow = true;
    _say(
      true,
      LiveBufferSample(buffer: 0, position: _lastPosition ?? 0, waiting: true),
      'parada_vaciado',
    );
  }

  /// Otra apertura (cambio de canal, recarga): lo visto hasta aquí no cuenta.
  void reopened() {
    // Pegado y sin pintar (la imagen no estaba parada): al soltarse el pegado
    // el cartel saldría de la nada. Se apaga. Uno que se está viendo (un corte
    // con sus recargas) sigue puesto.
    if (notice && !shown) {
      _say(
        false,
        LiveBufferSample(
            buffer: _recent.isEmpty ? 0 : _recent.last,
            position: _lastPosition ?? 0),
        '',
      );
    }
    _played = false;
    refilling = false;
    _still = _steady = 0;
    _lastPosition = null;
    _recent.clear();
    _stops.clear();
    // El pegado era de aquel canal (o de aquella apertura).
    _sticky = _showBump = _stoppedNow = false;
    _lastBump = -1000;
    _low = 0;
    _lastOn = -1000;
    _wasWaiting = false;
    _announced = false;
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

  void _notice(LiveBufferSample s) {
    if (s.userPaused) {
      _stoppedNow = false;
      return _say(false, s, '');
    }
    if (!_played) return;
    final stopped = s.waiting || _still >= 2;
    _stoppedNow = stopped;
    final peak = _recent.fold<double>(0, (a, b) => a > b ? a : b);
    final draining = s.buffer < noticeBelow &&
        ((s.input != null && s.input! <= 0) || peak - s.buffer >= 1.5);
    _low = draining ? _low + 1 : 0;
    if (stopped) return _say(true, s, 'imagen_parada');
    if (draining) {
      // Apurado de verdad, o bajo dos miradas seguidas: se dice. Bajo una
      // sola mirada puede ser la pausa de un canal a ráfagas, que se repone.
      if (s.buffer < noticeNow || _low >= 2) {
        // Con el aviso ya puesto, otro bache: cuenta para no quitarlo.
        if (notice && _samples - _lastBump > _sameBump) _bump();
        _say(true, s, 'bufer_bajo');
      }
      return;
    }
    // Ni parado ni apurando: el bache, si lo había, ha pasado.
    _showBump = false;
    if (!notice) return;
    // Para quitarlo: que se vea y que haya vuelto a llenarse, o que lleve un
    // rato sin bajar.
    final before = _recent.isEmpty ? s.buffer : _recent.last;
    _steady = s.buffer >= before - 0.2 ? _steady + 1 : 0;
    if (_sticky) {
      // Se repite: hasta que pase un rato sin otro bache, se queda.
      if (_samples - _lastBump >= calmSamples &&
          (s.buffer >= noticeClear || _steady >= 3)) {
        _say(false, s, '');
      }
      return;
    }
    if (s.buffer >= noticeClear || _steady >= 3) _say(false, s, '');
  }

  /// Otro bache (aviso que se enciende, o parada o apuro con él ya puesto).
  void _bump() {
    _stops.removeWhere((n) => _samples - n > repeatWindow);
    _stops.add(_samples);
    _lastBump = _samples;
    if (_stops.length >= 2) _sticky = true;
    _showBump = _stops.length <= 2;
  }

  void _say(bool on, LiveBufferSample s, String why) {
    if (on == notice) return;
    notice = on;
    _steady = 0;
    if (on) {
      _lastOn = _samples;
      _bump();
    } else {
      _sticky = _showBump = false;
    }
    _log('aviso_conexion', {
      'estado': on ? 'si' : 'no',
      if (on) 'motivo': why,
      'bufer': s.buffer.toStringAsFixed(1),
    });
  }
}

/// Mira el motor cada dos segundos para el aviso de conexión. Solo lee: no
/// escribe nada en el motor (tampoco `speed`).
class LiveBufferDriver {
  LiveBufferDriver(
    this.player, {
    required int seconds,
    this.onChange,
  }) : controller = LiveBufferController(
          limit: seconds,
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

  /// El cartel en pantalla ([LiveBufferController.shown]).
  bool get shown => controller.shown;
  bool get covers => controller.covers;

  static const _names = [
    'demuxer-cache-duration',
    'time-pos',
    'cache-speed',
    'demuxer-cache-state',
    'pause',
    'paused-for-cache',
    'demuxer-max-bytes',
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
        return;
      }
      final most = int.tryParse(p['demuxer-max-bytes']!);
      if (most != null && most > 0) controller.maxBytes = most;
      final before = (controller.shown, controller.covers);
      controller.update(LiveBufferSample(
        buffer: buffer,
        position: position,
        input: double.tryParse(p['cache-speed']!),
        forwardBytes: forwardBytesOf(p['demuxer-cache-state']!),
        userPaused: p['pause'] == 'yes',
        waiting: p['paused-for-cache'] == 'yes',
      ));
      if (before != (controller.shown, controller.covers)) onChange?.call();
    } catch (_) {
      // Sin muestra: la siguiente.
    } finally {
      _busy = false;
    }
  }

  /// La parada por vaciado ya dura: el aviso, ahora ([LiveBufferController.held]).
  void held() {
    // Con el aviso pegado y sin pintar, también: la parada lo pinta ya.
    if (_disposed || controller.shown) return;
    controller.held();
    onChange?.call();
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
