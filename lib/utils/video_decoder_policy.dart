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

/// Un decodificador de video de `MediaCodecList`.
class VideoCodecInfo {
  const VideoCodecInfo(this.name, this.mime, {required this.hardware});

  final String name;
  final String mime;
  final bool hardware;

  /// `nombre|mime|1` (1 = hardware), como lo manda VideoDeviceInfo.kt.
  static VideoCodecInfo? parse(String raw) {
    final p = raw.split('|');
    if (p.length != 3) return null;
    return VideoCodecInfo(p[0], p[1], hardware: p[2] == '1');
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
    this.sdk = 0,
    this.decoders = const [],
  });

  final bool isTelevision;
  final String hardware; // Build.HARDWARE (ro.hardware)
  final String board; // Build.BOARD
  final String platform; // ro.board.platform
  final String socManufacturer; // API 31+
  final String socModel; // API 31+
  final List<String> abis;
  final int sdk;
  final List<VideoCodecInfo> decoders; // MediaCodecList; vacía = no se sabe

  factory DeviceVideoFacts.fromMap(Map<Object?, Object?> map) {
    String s(String key) => (map[key] ?? '').toString();
    final abis = map['abis'];
    final sdk = map['sdk'];
    final decoders = map['decoders'];
    return DeviceVideoFacts(
      isTelevision: map['isTelevision'] == true,
      hardware: s('hardware'),
      board: s('board'),
      platform: s('platform'),
      socManufacturer: s('socManufacturer'),
      socModel: s('socModel'),
      abis: abis is List ? [for (final a in abis) '$a'] : const [],
      sdk: sdk is int ? sdk : 0,
      decoders: decoders is List
          ? [for (final d in decoders) ?VideoCodecInfo.parse('$d')]
          : const [],
    );
  }

  /// Etiqueta corta para el registro.
  String get label => !isKnown
      ? 'sin_datos'
      : platform.isNotEmpty
          ? platform
          : hardware;

  /// False si el canal nativo no respondió: solo se sabe si es una TV.
  bool get isKnown =>
      '$hardware$board$platform$socManufacturer$socModel'.isNotEmpty ||
      decoders.isNotEmpty;

  /// Identifica el equipo para la memoria del modo automático: si las
  /// preferencias aparecen en otro aparato (copia de seguridad de Android), lo
  /// aprendido allí no aplica aquí. Incluye la versión de Android: un firmware
  /// nuevo puede traer decodificadores distintos.
  String get fingerprint =>
      [hardware, board, platform, socModel, sdk].join('|');
}

final RegExp _mediaTekChip = RegExp(r'^mt\d');

bool _isMediaTek(DeviceVideoFacts f) =>
    _hasMediaTekChip(f) ||
    f.decoders.any((d) {
      final n = d.name.toLowerCase();
      return n.startsWith('c2.mtk.') || n.startsWith('omx.mtk.');
    });

bool _hasMediaTekChip(DeviceVideoFacts f) {
  if (f.socManufacturer.trim().toLowerCase() == 'mediatek') return true;
  for (final raw in [f.hardware, f.board, f.platform, f.socModel]) {
    final v = raw.trim().toLowerCase();
    // "merak" es la plataforma de los MT9689/MT5896 y no lleva el prefijo "mt".
    if (_mediaTekChip.hasMatch(v) || v == 'merak') return true;
  }
  return false;
}

/// ¿Es una TV MediaTek reconocida? De fábrica el vídeo va por el plano de hardware
/// solo en ellas. Al revés que en [isCopyBackBroken], ante la duda es que no: en
/// otros chips el plano no se ha probado.
///
/// `MediaTekTv.kt` aplica la misma regla al nacer la ventana. No mira los códecs
/// porque allí listarlos retrasaría el arranque, y si una dijera que sí y la otra
/// que no, la ventana saldría opaca con el plano pedido.
bool isMediaTekTv(DeviceVideoFacts? facts) =>
    facts != null && facts.isTelevision && _hasMediaTekChip(facts);

bool _isEmulator(DeviceVideoFacts f) =>
    const {'ranchu', 'goldfish', 'cutf_cvm'}.contains(f.hardware.toLowerCase());

/// Equipos donde la copia a memoria entrega basura SIN dar error: el
/// decodificador de MediaTek para TV solo escribe cuadros válidos en una
/// Surface. Verificado en Hisense U7ESG (MT9689, `c2.mtk.avc.decoder`).
///
/// Solo TV: en teléfonos MediaTek no hay evidencia del fallo.
///
/// Una TV de la que no se sabe nada cuenta como una de estas: suponer que no lo es
/// daría imagen corrupta sin que la app pudiera notarlo.
bool isCopyBackBroken(DeviceVideoFacts? facts) =>
    facts != null &&
    facts.isTelevision &&
    (!facts.isKnown || _isMediaTek(facts));

/// ¿Se ve lo que mpv pinta (`vo=gpu`) en una textura de Flutter? En TV MediaTek no:
/// sale negro o azul, con cualquier decodificador y sin que mpv dé error (medido en
/// la TV de 65). Ahí la textura solo sirve con el hardware directo.
bool mpvPaintsOnTexture(DeviceVideoFacts? facts) => !isMediaTekTv(facts);

/// TV que quizá sea MediaTek sin estar reconocida (solo lo dicen sus códecs, o no se
/// sabe nada de ella): va por textura y el software podría salir en negro.
bool softwareMayBeBlack(DeviceVideoFacts? facts) =>
    isCopyBackBroken(facts) && !isMediaTekTv(facts);

/// Códecs que mpv entrega a MediaCodec (`hwdec-codecs` de media_kit) y su MIME
/// de Android. Para cualquier otro no existe camino de hardware.
const Map<String, String> _hardwareCodecs = {
  'h264': 'video/avc',
  'hevc': 'video/hevc',
  'mpeg2video': 'video/mpeg2',
  'mpeg4': 'video/mp4v-es',
  'vp8': 'video/x-vnd.on2.vp8',
  'vp9': 'video/x-vnd.on2.vp9',
  'av1': 'video/av01',
};

/// ¿Puede el hardware de este equipo con el códec? La salida directa no admite
/// fotogramas de software, así que un "no" obliga a otro modo de antemano.
/// Códec o lista desconocidos → se supone que sí (el respaldo cubre el error).
bool canDecodeInHardware(DeviceVideoFacts? facts, String codec, String profile) {
  if (codec.isEmpty) return true;
  final mime = _hardwareCodecs[codec.toLowerCase()];
  if (mime == null) return false;
  final p = profile.toLowerCase();
  final unsupported = switch (codec.toLowerCase()) {
    'h264' => p.contains('10') || p.contains('4:2:2') || p.contains('4:4:4'),
    'hevc' => p.contains('rext'),
    'mpeg4' => p.contains('advanced simple'),
    _ => false,
  };
  if (unsupported) return false;
  final known = facts?.decoders ?? const <VideoCodecInfo>[];
  return known.isEmpty ||
      known.any((d) => d.hardware && d.mime.toLowerCase() == mime);
}

/// Modo elegido y por qué (el motivo va al registro `RENSI_DEC`).
class DecoderChoice {
  const DecoderChoice(this.mode, this.reason);
  final VideoDecoderMode mode;
  final String reason;

  @override
  String toString() => '${mode.id} ($reason)';
}

/// Valores válidos de la preferencia `video_decoder_mode`.
const List<String> videoDecoderPreferences = [
  'auto',
  'hw_direct',
  'hw_copy',
  'software',
];

/// Qué modo usar. Determinista: solo depende de sus argumentos. [forTexture]: se va
/// a pintar en una textura.
///
/// [preference] es el ajuste del usuario. Puede venir de otro aparato (copia
/// de seguridad, sincronización): quien lo recibe lo valida antes de
/// guardarlo (`DeviceFit`).
DecoderChoice chooseDecoder({
  required DeviceVideoFacts? facts,
  String preference = 'auto',
  String codec = '',
  String profile = '',
  VideoDecoderMode? learned,
  bool forTexture = false,
}) {
  if (forTexture && !mpvPaintsOnTexture(facts)) {
    return const DecoderChoice(VideoDecoderMode.direct, 'tv_mediatek');
  }
  final copyBroken = isCopyBackBroken(facts);
  final manual = VideoDecoderMode.fromId(preference);

  final DecoderChoice base;
  if (manual != null) {
    base = DecoderChoice(manual, 'usuario');
  } else if (facts != null && _isEmulator(facts)) {
    return const DecoderChoice(VideoDecoderMode.software, 'emulador');
  } else if (learned != null &&
      !(learned == VideoDecoderMode.copy && facts!.isTelevision)) {
    return DecoderChoice(learned, 'aprendido');
  } else if (facts == null || !facts.isTelevision) {
    base = const DecoderChoice(VideoDecoderMode.copy, 'movil');
  } else {
    base = DecoderChoice(
        VideoDecoderMode.direct,
        copyBroken ? 'tv_mediatek' : 'tv');
  }
  if (base.mode == VideoDecoderMode.direct &&
      !canDecodeInHardware(facts, codec, profile)) {
    return const DecoderChoice(VideoDecoderMode.software, 'codec_sin_hardware');
  }
  return base;
}

/// ¿Es [pixelFormat] el habitual del códec? Un H.264 de 10 bits que obliga a
/// usar software no dice nada del resto de los H.264.
bool isCommonPixelFormat(String codec, String pixelFormat) {
  const eightBit = {'yuv420p', 'yuvj420p', 'nv12'};
  const tenBit = {'yuv420p10', 'yuv420p10le', 'p010', 'p010le'};
  if (eightBit.contains(pixelFormat)) return true;
  return const {'hevc', 'vp9', 'av1'}.contains(codec) &&
      tenBit.contains(pixelFormat);
}

/// Lo aprendido por "Automático" en este equipo: qué modo dio imagen cuando el
/// que tocaba falló. Por título (basta una vez) y por códec (hacen falta dos
/// títulos distintos: un fallo suelto no debe condenar a todos al software).
///
/// Caduca: el fallo pudo ser pasajero, así que cada [maxAgeDays] se vuelve a
/// probar el modo que toca. Lo que dijo el usuario no caduca, porque la app no
/// puede comprobar por sí misma si la imagen se sigue viendo mal.
///
/// Cada valor es `modo@día` (`modo?título@día` = sospecha; `modo@*` = usuario).
class DecoderMemory {
  DecoderMemory([Map<String, String>? entries, int Function()? today])
      : entries = {...?entries},
        _today = today ?? _epochDay {
    this.entries.removeWhere((_, v) => _expired(v));
  }

  final Map<String, String> entries;
  final int Function() _today;
  static const int maxAgeDays = 14;
  static const int _maxTitles = 100;

  static int _epochDay() =>
      DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  static String _title(String key) => 't:$key';
  static String _codec(String codec) => 'c:$codec';

  static (String, String) _split(String v) {
    final at = v.lastIndexOf('@');
    return at < 0 ? (v, '') : (v.substring(0, at), v.substring(at + 1));
  }

  bool _expired(String v) {
    final (_, day) = _split(v);
    if (day == '*') return false;
    final d = int.tryParse(day);
    if (d == null) return true;
    final age = _today() - d;
    return age < 0 || age >= maxAgeDays; // <0: el reloj de la TV cambió
  }

  String? _value(String key) {
    final v = entries[key];
    return v == null || _expired(v) ? null : _split(v).$1;
  }

  VideoDecoderMode? modeFor({required String title, required String codec}) =>
      (title.isEmpty ? null : VideoDecoderMode.fromId(_value(_title(title)))) ??
      (codec.isEmpty ? null : VideoDecoderMode.fromId(_value(_codec(codec))));

  /// [mode] dio imagen en [title] después de que fallara el que tocaba.
  void learn(VideoDecoderMode mode,
      {required String title,
      required String codec,
      required bool codecWide,
      bool byUser = false}) {
    final day = byUser ? '*' : '${_today()}';
    if (title.isNotEmpty) {
      entries.remove(_title(title));
      entries[_title(title)] = '${mode.id}@$day';
      final titles = entries.keys.where((k) => k.startsWith('t:')).toList();
      if (titles.length > _maxTitles) {
        titles.take(titles.length - _maxTitles).forEach(entries.remove);
      }
    }
    if (codec.isEmpty || !codecWide) return;
    final suspicion = '${mode.id}?$title';
    final previous = _value(_codec(codec));
    final confirmed = byUser ||
        previous == mode.id ||
        (title.isNotEmpty &&
            previous != null &&
            previous.startsWith('${mode.id}?') &&
            previous != suspicion);
    entries[_codec(codec)] = '${confirmed ? mode.id : suspicion}@$day';
  }

  /// El modo que tocaba funcionó con este códec: se retira la sospecha.
  /// Devuelve true si cambió algo.
  bool absolve(String codec) {
    final v = _value(_codec(codec));
    if (v == null || !v.contains('?')) return false;
    entries.remove(_codec(codec));
    return true;
  }
}

/// Una pasada por los modos para un título, empezando por [start]. Nunca repite
/// un modo, así que no puede entrar en bucle.
///
/// Con [skipCopy] (cualquier TV) no pasa por `copy`: si pinta basura, todas las
/// señales que ve la app dirían que funciona (hay dimensiones y avanza).
class DecoderFallbackPlan {
  DecoderFallbackPlan(VideoDecoderMode start,
      {this.skipCopy = false, this.skipSoftware = false})
      : _current = start {
    _tried.add(start);
  }

  static const _order = [
    VideoDecoderMode.direct,
    VideoDecoderMode.copy,
    VideoDecoderMode.software,
  ];

  final bool skipCopy;

  /// Donde lo que pinta mpv no se ve ([mpvPaintsOnTexture]): mejor un error que
  /// sonido sin imagen.
  final bool skipSoftware;
  final Set<VideoDecoderMode> _tried = {};
  VideoDecoderMode _current;

  VideoDecoderMode get current => _current;

  /// ¿Ya hubo que cambiar de modo en este título?
  bool get hasFallenBack => _tried.length > 1;

  /// Pasa al siguiente modo sin probar, o null si se agotaron.
  VideoDecoderMode? next() {
    for (final m in _order) {
      if (_tried.contains(m)) continue;
      if (skipCopy && m == VideoDecoderMode.copy) continue;
      if (skipSoftware && m == VideoDecoderMode.software) continue;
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
    this.idle = false,
  });

  final Duration at; // reloj monótono
  final Duration position;
  final bool playing;
  final bool hasVideoTrack; // pista de video real (no carátula)
  final int width; // 0 = el decodificador aún no entregó ningún cuadro
  final int height;
  final double bufferedSecs;
  final bool idle; // mpv cerró el archivo
}

enum DecoderVerdict { pending, working, failed }

/// Decide si el modo actual está dando video, a partir de muestras periódicas y
/// de los errores explícitos de mpv. No distingue imagen corrupta de imagen
/// correcta (nada en la app lo ve): de eso se ocupa [isCopyBackBroken].
class DecoderHealthMonitor {
  DecoderHealthMonitor({
    this.audioOnlyLimit = const Duration(seconds: 8),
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
  static const double _someBufferSecs = 1;

  DecoderSample? _last;
  Duration _audioOnly = Duration.zero;
  Duration _starved = Duration.zero;
  Duration _good = Duration.zero;
  bool _errorNoted = false;
  Duration _errorFor = Duration.zero;
  bool _audioWithoutVideo = false;
  DecoderVerdict _verdict = DecoderVerdict.pending;

  DecoderVerdict get verdict => _verdict;

  /// El fallo fue que suena pero no llega video, sin ningún error de mpv: puede
  /// ser una radio que declara una pista vacía.
  bool get audioWithoutVideo => _audioWithoutVideo && !_errorNoted;

  void reset() {
    _errorNoted = false;
    _audioWithoutVideo = false;
    _verdict = DecoderVerdict.pending;
    interrupt();
  }

  /// Olvida lo acumulado (app en segundo plano, sin Surface) sin perder un
  /// veredicto ya dado.
  void interrupt() {
    _last = null;
    _audioOnly = _starved = _good = _errorFor = Duration.zero;
  }

  void noteDecoderError() {
    if (_verdict == DecoderVerdict.pending) _errorNoted = true;
  }

  DecoderVerdict add(DecoderSample s) {
    if (_verdict != DecoderVerdict.pending) return _verdict;
    final prev = _last;
    _last = s;
    final hasVideo = s.width > 0 && s.height > 0;

    if (prev == null) return _verdict;
    final dWall = s.at - prev.at;
    final dPos = s.position - prev.position;
    final advanced = isRealPlaybackAdvance(
      playing: s.playing && prev.playing,
      dPos: dPos,
      dWall: dWall,
    );

    // El error manda aunque no haya pista: mpv la deselecciona al fallar. Solo
    // corre el margen si había con qué pintar: sin datos o en pausa, que no haya
    // fotograma no dice nada.
    if (_errorNoted) {
      final couldPaint =
          s.playing && (advanced || s.bufferedSecs >= _someBufferSecs);
      if (hasVideo) {
        _errorFor = Duration.zero;
      } else if (couldPaint || s.idle) {
        _errorFor += dWall;
        if (_errorFor >= errorGrace) return _verdict = DecoderVerdict.failed;
      }
    }
    if (!s.hasVideoTrack || !s.playing) return _verdict;

    if (hasVideo) {
      _audioOnly = Duration.zero;
      if (advanced) {
        _starved = Duration.zero;
        _good += dPos;
        if (_good >= confirm) return _verdict = DecoderVerdict.working;
      }
      return _checkStarved(s, dPos, dWall);
    }

    _good = Duration.zero;
    if (advanced) {
      _starved = Duration.zero;
      _audioOnly += dPos;
      if (_audioOnly >= audioOnlyLimit) {
        _audioWithoutVideo = true;
        _verdict = DecoderVerdict.failed;
      }
      return _verdict;
    }
    return _checkStarved(s, dPos, dWall);
  }

  DecoderVerdict _checkStarved(DecoderSample s, Duration dPos, Duration dWall) {
    if (dPos == Duration.zero && s.bufferedSecs >= _enoughBufferSecs) {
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
