// Decisión del decodificador de video: qué modo usar en ESTE equipo y a cuál
// pasar si no sale imagen. Puro (sin Flutter ni media_kit) para poder probarlo
// sin reproductor; el cableado vive en player_widget.dart.
import 'package:rensi_iptv/utils/pre_buffer_monitor.dart'
    show isRealPlaybackAdvance;

/// Cómo se decodifica y se pinta el video.
enum VideoDecoderMode {
  /// MediaCodec directo a la Surface (`vo=mediacodec_embed`), sin copias.
  direct('hw_direct'),

  /// MediaCodec con copia a memoria + GPU (`vo=gpu`, `hwdec=auto-safe`).
  copy('hw_copy'),

  /// Sin hardware.
  software('software');

  const VideoDecoderMode(this.id);

  /// Valor persistido. `direct` y `software` coinciden con los de la
  /// preferencia `video_decoder_mode`.
  final String id;

  static VideoDecoderMode? fromId(String? id) {
    for (final m in values) {
      if (m.id == id) return m;
    }
    return null;
  }
}

/// Datos del equipo que expone `deviceInfo` en MainActivity.kt.
class DeviceVideoFacts {
  const DeviceVideoFacts({
    this.isTelevision = false,
    this.hardware = '',
    this.board = '',
    this.platform = '',
    this.socManufacturer = '',
    this.socModel = '',
    this.abis = const [],
  });

  final bool isTelevision;
  final String hardware; // Build.HARDWARE (ro.hardware)
  final String board; // Build.BOARD
  final String platform; // ro.board.platform
  final String socManufacturer; // API 31+
  final String socModel; // API 31+
  final List<String> abis;

  factory DeviceVideoFacts.fromMap(Map<Object?, Object?> map) {
    String s(String key) => (map[key] ?? '').toString();
    final abis = map['abis'];
    return DeviceVideoFacts(
      isTelevision: map['isTelevision'] == true,
      hardware: s('hardware'),
      board: s('board'),
      platform: s('platform'),
      socManufacturer: s('socManufacturer'),
      socModel: s('socModel'),
      abis: abis is List ? [for (final a in abis) '$a'] : const [],
    );
  }

  /// Identifica el equipo para la memoria del modo automático: si las
  /// preferencias aparecen en otro aparato (copia de seguridad de Android), lo
  /// aprendido allí no aplica aquí.
  String get fingerprint => [hardware, board, platform, socModel].join('|');
}

final RegExp _mediaTekChip = RegExp(r'^mt\d');

bool _isMediaTek(DeviceVideoFacts f) {
  if (f.socManufacturer.trim().toLowerCase() == 'mediatek') return true;
  for (final raw in [f.hardware, f.board, f.platform, f.socModel]) {
    final v = raw.trim().toLowerCase();
    // "merak" es la plataforma de los MT9689/MT5896 y no lleva el prefijo "mt".
    if (_mediaTekChip.hasMatch(v) || v == 'merak') return true;
  }
  return false;
}

/// Equipos donde la copia a memoria entrega basura SIN dar error: el
/// decodificador de MediaTek para TV solo escribe cuadros válidos en una
/// Surface. Verificado en Hisense U7ESG (MT9689, `c2.mtk.avc.decoder`).
///
/// Solo TV: en teléfonos MediaTek no hay evidencia del fallo, y la copia es el
/// camino que mejor convive allí con PiP y la superposición de controles.
bool isCopyBackBroken(DeviceVideoFacts? facts) =>
    facts != null && facts.isTelevision && _isMediaTek(facts);

/// Modo al que equivale "Automático" en este equipo. Sin datos → el de siempre.
VideoDecoderMode resolveAutoDecoder(DeviceVideoFacts? facts) =>
    isCopyBackBroken(facts) ? VideoDecoderMode.direct : VideoDecoderMode.copy;

/// Una pasada por los modos para un título, empezando por [start]. Nunca repite
/// un modo, así que no puede entrar en bucle.
///
/// Con [copyBroken] se salta `copy`: allí ese modo "funciona" según todas las
/// señales que ve la app (hay dimensiones y avanza) pero pinta basura, así que
/// la pasada se daría por buena y además quedaría recordada.
class DecoderFallbackPlan {
  DecoderFallbackPlan(VideoDecoderMode start, {this.copyBroken = false})
      : _current = start {
    _tried.add(start);
  }

  static const _order = [
    VideoDecoderMode.direct,
    VideoDecoderMode.copy,
    VideoDecoderMode.software,
  ];

  final bool copyBroken;
  final Set<VideoDecoderMode> _tried = {};
  VideoDecoderMode _current;

  VideoDecoderMode get current => _current;

  /// ¿Ya hubo que cambiar de modo en este título?
  bool get hasFallenBack => _tried.length > 1;

  /// Pasa al siguiente modo sin probar, o null si se agotaron.
  VideoDecoderMode? next() {
    for (final m in _order) {
      if (_tried.contains(m)) continue;
      if (copyBroken && m == VideoDecoderMode.copy) continue;
      _tried.add(m);
      return _current = m;
    }
    return null;
  }
}

/// Lo que la app puede observar del reproductor en un instante.
class DecoderSample {
  const DecoderSample({
    required this.at,
    required this.position,
    required this.playing,
    required this.hasVideoTrack,
    required this.width,
    required this.height,
    required this.bufferedSecs,
  });

  final Duration at; // reloj monótono
  final Duration position;
  final bool playing;
  final bool hasVideoTrack; // pista de video real (no carátula)
  final int width; // 0 = el decodificador aún no entregó ningún cuadro
  final int height;
  final double bufferedSecs;
}

enum DecoderVerdict { pending, working, failed }

/// Decide si el modo actual está dando video, a partir de muestras periódicas y
/// de los errores explícitos de mpv. No distingue imagen corrupta de imagen
/// correcta (nada en la app lo ve): de eso se ocupa [isCopyBackBroken].
class DecoderHealthMonitor {
  DecoderHealthMonitor({
    this.audioOnlyLimit = const Duration(seconds: 5),
    this.starvedLimit = const Duration(seconds: 10),
    this.errorGrace = const Duration(seconds: 3),
    this.confirm = const Duration(seconds: 2),
  });

  /// Audio avanzando sin una sola dimensión de video.
  final Duration audioOnlyLimit;

  /// Con datos de sobra en caché, sin video y con la posición congelada.
  final Duration starvedLimit;

  /// Tras un error explícito mpv puede recuperarse solo (cae a otro método), así
  /// que se le da este margen antes de creerlo.
  final Duration errorGrace;

  /// Avance con dimensiones válidas para dar el modo por bueno.
  final Duration confirm;

  static const double _enoughBufferSecs = 3;

  DecoderSample? _last;
  Duration _audioOnly = Duration.zero;
  Duration _starved = Duration.zero;
  Duration _good = Duration.zero;
  bool _errorNoted = false;
  Duration? _errorSeenAt;
  DecoderVerdict _verdict = DecoderVerdict.pending;

  DecoderVerdict get verdict => _verdict;

  void reset() {
    _errorNoted = false;
    _verdict = DecoderVerdict.pending;
    interrupt();
  }

  /// Olvida lo acumulado (app en segundo plano, sin Surface) sin perder un
  /// veredicto ya dado.
  void interrupt() {
    _last = null;
    _audioOnly = _starved = _good = Duration.zero;
    _errorSeenAt = null;
  }

  void noteDecoderError() {
    if (_verdict == DecoderVerdict.pending) _errorNoted = true;
  }

  DecoderVerdict add(DecoderSample s) {
    if (_verdict != DecoderVerdict.pending) return _verdict;
    final prev = _last;
    _last = s;
    final hasVideo = s.width > 0 && s.height > 0;

    // El error manda aunque no haya pista: mpv la deselecciona al fallar.
    if (_errorNoted) {
      _errorSeenAt ??= s.at;
      if (!hasVideo && s.at - _errorSeenAt! >= errorGrace) {
        return _verdict = DecoderVerdict.failed;
      }
    }
    if (prev == null || !s.hasVideoTrack || !s.playing) return _verdict;

    final dWall = s.at - prev.at;
    final dPos = s.position - prev.position;
    final advanced = isRealPlaybackAdvance(
      playing: s.playing && prev.playing,
      dPos: dPos,
      dWall: dWall,
    );

    if (hasVideo) {
      _audioOnly = _starved = Duration.zero;
      if (advanced) _good += dPos;
      if (_good >= confirm) _verdict = DecoderVerdict.working;
      return _verdict;
    }

    _good = Duration.zero;
    if (advanced) {
      _starved = Duration.zero;
      _audioOnly += dPos;
      if (_audioOnly >= audioOnlyLimit) _verdict = DecoderVerdict.failed;
    } else if (dPos == Duration.zero && s.bufferedSecs >= _enoughBufferSecs) {
      _starved += dWall;
      if (_starved >= starvedLimit) _verdict = DecoderVerdict.failed;
    } else {
      _starved = Duration.zero; // seek o falta de datos: no culpa al decoder
    }
    return _verdict;
  }
}

/// Mensajes de mpv que significan "no se pudo decodificar/pintar el video".
bool isVideoDecoderError(String text) {
  final t = text.toLowerCase();
  return t.contains('could not open codec') ||
      t.contains('failed to initialize a decoder') ||
      t.contains('cannot convert decoder/filter output') ||
      t.contains('could not initialize video chain') ||
      t.contains('initializing the selected video_out');
}
