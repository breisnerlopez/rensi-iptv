import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show BoxFit;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/playback/image_subtitles.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/plane_geometry.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// El plano no se pudo usar; el llamante sigue con textura.
class PlaneUnavailable implements Exception {
  const PlaneUnavailable(this.message, {this.closed = false});
  final String message;

  /// El reproductor se cerró mientras se preparaba: no hay que seguir con
  /// textura ni con nada, solo salir.
  final bool closed;

  @override
  String toString() => 'PlaneUnavailable: $message';
}

/// Lleva el vídeo de un [Player] a la `SurfaceView` nativa que hay debajo de
/// Flutter. Sustituye a `VideoController` de media_kit, que no puede convivir con
/// él: reescribe `wid`, `vo` y `vid` por su cuenta y pisaría la superficie.
///
/// Reparto: Kotlin (`VideoPlaneHost`) crea la superficie y engancha o suelta mpv
/// en su ciclo de vida; aquí se fijan las propiedades del motor, la geometría, la
/// vuelta a la posición y la vigilancia de lo que el plano no sabe reproducir.
///
/// Orden de uso: `create` **antes** de `player.open`, y [dispose] (o
/// `player.dispose`, que lo llama) al terminar.
class MpvPlaneController {
  MpvPlaneController._(this.player);

  static const MethodChannel channel =
      MethodChannel('info.breisner.rensi.iptv/videoplane');

  /// Solo hay una ventana y un plano: el último controlador creado manda.
  static MpvPlaneController? _current;

  @visibleForTesting
  static void resetForTests() => _current = null;

  final Player player;
  String? _hwdec;
  PlaneEngine engine = PlaneEngine.direct;

  /// Decodifica el procesador.
  bool get software => engine == PlaneEngine.software;

  /// Motivo por el que este título debe reabrirse con textura. Se fija una vez.
  final ValueNotifier<PlaneFallbackReason?> fallback = ValueNotifier(null);

  /// `true` cuando hay imagen en la superficie (también tras volver de INICIO).
  final ValueNotifier<bool> hasFrame = ValueNotifier(false);

  /// Perfil de Dolby Vision del título, si el contenedor lo declara y mpv lo dice
  /// (MP4 y TS; en MKV esta versión de mpv no lo lee). El 5 no lleva capa
  /// compatible: ni el plano ni la textura le dan los colores correctos.
  final ValueNotifier<int?> dolbyVisionProfile = ValueNotifier(null);

  /// mpv no contesta: solo reiniciar el proceso libera el decodificador. Vuelve a
  /// `false` si se recupera solo.
  final ValueNotifier<bool> blocked = ValueNotifier(false);

  /// Se han acabado los datos (corte de red): no es un bloqueo, vuelve solo.
  final ValueNotifier<bool> starved = ValueNotifier(false);

  /// Sube cuando hay que reabrir el título donde iba: se paró teniendo datos. Una
  /// vez por título, que se repone tras 5 min bien; si no, [fallback].
  final ValueNotifier<int> reopenRequests = ValueNotifier(0);
  String? _uri;
  bool _reopened = false;

  /// Ya se intentó recuperar este título reabriéndolo.
  bool get reopened => _reopened;

  /// Sube cada vez que se rechaza una pista de imagen elegida por el usuario.
  final ValueNotifier<int> refusedSubtitles = ValueNotifier(0);

  /// Con el motor propio, quien pinta los subtítulos de imagen sobre el plano. Con
  /// el de media_kit es `null` y esas pistas se rechazan o pasan a software.
  final ImageSubtitles? imageSubtitles =
      ImageSubtitles.available ? ImageSubtitles() : null;
  String? _imageCodec;
  String? _imageTrack;

  /// El procesador no llega al tamaño de este vídeo (más de 1080p).
  final ValueNotifier<bool> tooBigForSoftware = ValueNotifier(false);

  /// Perfil del códec del título, si mpv llegó a decirlo.
  String codecProfile = '';

  final Completer<void> _firstFrame = Completer<void>();
  Future<void> get firstFrame => _firstFrame.future;

  // `ignore`: si se cierra antes de que alguien lo espere, no es un error suelto.
  final Completer<void> _attachedOnce = Completer<void>()..future.ignore();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _watch;
  Size _window = Size.zero;
  Size _video = Size.zero;
  BoxFit _fit = BoxFit.contain;
  double _overscan = 0;
  int _handle = 0;
  bool _attached = false;
  bool _disposed = false;
  bool _isLive = false;

  /// ¿Da imagen el decodificador por software EN TEXTURA? Si no, los
  /// subtítulos de imagen se rechazan en vez de perder el vídeo.
  bool softwareWorks = true;
  Future<void>? _closing;
  Future<void>? _tracked;

  /// Cambia con cada título y cada enganche: una lectura pedida antes no vale.
  int _epoch = 0;
  bool _checking = false;
  int _suspicious = 0;
  bool _codecError = false;

  /// Cierra el plano anterior, si queda, y espera con límite. Para quien va a
  /// abrir por textura; [create] ya lo hace.
  static Future<void> previousReleased() async => _current?.close();

  /// `false` fuera de Android o si falta la biblioteca nativa.
  static Future<bool> isAvailable() async {
    try {
      return await channel.invokeMethod<bool>('disponible') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<MpvPlaneController> create(
    Player player, {
    BoxFit fit = BoxFit.contain,
    double overscan = 0,
    String? hwdec,
    bool isLive = false,
    bool softwareWorks = true,
    PlaneEngine engine = PlaneEngine.direct,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      throw const PlaneUnavailable('el reproductor no es libmpv');
    }
    final previous = _current;
    final c = MpvPlaneController._(player)
      .._fit = fit
      .._overscan = overscan
      .._hwdec = hwdec
      ..engine = engine
      .._isLive = isLive
      ..softwareWorks = softwareWorks;
    _current = c;
    channel.setMethodCallHandler(_onNativeCall);
    try {
      await previous?.close();
      if (VideoDecoderSession.processStuck) {
        throw const PlaneUnavailable('decodificador ocupado');
      }
      // Se corre contra el cierre: si el reproductor se destruye con una orden
      // en vuelo, media_kit no contesta nunca y esto no volvería.
      final setUp = c._setUp()..ignore();
      await Future.any([setUp, c._attachedOnce.future]).timeout(timeout);
      await c._attachedOnce.future.timeout(timeout);
      c._pulseTimer = Timer.periodic(_pulseEvery, (_) => c._pulse());
      return c;
    } catch (e) {
      final closed = c._disposed || platform.disposed;
      // Con mpv atascado el cierre puede no llegar; quien abre no debe colgarse.
      await c.close();
      throw PlaneUnavailable(
          closed
              ? 'el reproductor se cerró'
              : e is TimeoutException
                  ? 'la superficie no llegó en ${timeout.inSeconds}s'
                  : e is PlaneUnavailable
                      ? e.message
                      : e.runtimeType.toString(),
          closed: closed);
    }
  }

  Future<void> _setUp() async {
    _handle = await player.handle;
    // `player.handle` contesta también con el reproductor ya cerrado, y mpv lo
    // destruye 5 s después: enganchar ese handle acabaría en un SIGSEGV. Sin
    // esperas entre mirar y apuntarse a `release`, no queda hueco en medio.
    _throwIfClosed();
    _native.release.add(dispose);
    // Lo que `AndroidVideoController.create` fija y aquí sigue haciendo falta.
    // `vo`, `wid`, `hwdec` y `vid` los pone el lado nativo, en su orden.
    for (final e in {
      'vo': 'null',
      'force-window': 'yes',
      'hwdec-codecs': 'h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1',
      // El desentrelazado lo hace el decodificador; el filtro de mpv no sabe
      // leer búferes de MediaCodec y dejaría el título sin imagen.
      'deinterlace': software ? 'yes' : 'no',
      // La superficie ya tiene la forma del vídeo ([planeRect]).
      'keepaspect': engine.mpvPaints ? 'no' : 'yes',
    }.entries) {
      // Como orden: `setProperty` es síncrona y para el hilo principal.
      await _native.command(['set', e.key, e.value]);
      _throwIfClosed();
    }
    _listen();
    await _open();
  }

  void _throwIfClosed() {
    if (_disposed || _native.disposed) {
      throw const PlaneUnavailable('el reproductor se cerró', closed: true);
    }
  }

  Future<void> _open() async => _setWindow(
      await channel.invokeMapMethod<String, dynamic>(
          'abrir', {
        'handle': _handle,
        'hwdec': _hwdec ?? engine.hwdec,
        if (engine.mpvPaints) 'salida': engine.vo,
      }));

  NativePlayer get _native => player.platform as NativePlayer;

  /// Lee propiedades en el hilo del plano, nunca en el principal: mpv puede estar
  /// esperando justo a ese hilo mientras abre el decodificador.
  Future<Map<String, String>> _read(List<String> names) async {
    if (_disposed) return const {};
    try {
      return await channel.invokeMapMethod<String, String>(
              'leer', {'handle': _handle, 'nombres': names}) ??
          const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<void> _onNativeCall(MethodCall call) async {
    final c = _current;
    if (c == null || c._disposed) return;
    final args = (call.arguments as Map?)?.cast<String, dynamic>();
    // Un aviso del reproductor anterior puede llegar con el nuevo ya puesto.
    final from = args?['handle'];
    if (from != null && from != c._handle) return;
    switch (call.method) {
      case 'enganchado':
        await c._onAttached(ok: args?['ok'] == true);
      case 'soltado':
        c._note('plano soltado');
        c._attached = false;
        c._newEpoch();
      case 'plano_nuevo':
        c._note('plano nuevo');
        await c._open();
      case 'contenedor':
        c._setWindow(args);
        await c._applyGeometry();
    }
  }

  Future<void> _onAttached({required bool ok}) async {
    if (!ok) {
      _requestFallback(PlaneFallbackReason.surfaceUnavailable);
      if (!_attachedOnce.isCompleted) {
        _attachedOnce.completeError(const PlaneUnavailable('mpv la rechazó'));
      }
      return;
    }
    _attached = true;
    _note('plano enganchado');
    _newEpoch();
    final first = !_attachedOnce.isCompleted;
    if (first) _attachedOnce.complete();
    // Al volver, el decodificador nace a mitad de un grupo de imágenes: un salto
    // al punto actual lo coloca en un fotograma clave y pinta aunque esté en
    // pausa. En directo no hay a dónde saltar.
    if (!first && player.state.duration > Duration.zero) {
      await player.seek(player.state.position);
    }
    _startWatch();
  }

  static bool _isCodecError(String e) =>
      e.toLowerCase().contains('could not open codec');

  /// ¿Es [error] el aviso de un códec que acabará en [fallback]? Entonces quien
  /// reproduce no debe enseñarlo ni reintentar por su cuenta.
  bool absorbs(String error) =>
      !_disposed && !hasFrame.value && _isCodecError(error);

  void _note(String event, [Map<String, Object?> data = const {}]) {
    if (_isLive) LiveEvents.instance.note(event, data);
  }

  void _newEpoch() {
    _epoch++;
    _suspicious = 0;
    _still = _frozen = _noPicture = _healthy = 0;
    _lastPicture = null;
    _grace = _isLive ? _liveGrace : 0;
    hasFrame.value = false;
  }

  void _listen() {
    _subs
      ..add(player.stream.videoParams.listen((p) {
        final w = p.dw ?? 0;
        final h = p.dh ?? 0;
        if (w <= 0 || h <= 0) return;
        // Si pinta mpv, la imagen llega ya girada.
        final turned = engine.mpvPaints && (p.rotate ?? 0) % 180 != 0;
        final size = turned
            ? Size(h.toDouble(), w.toDouble())
            : Size(w.toDouble(), h.toDouble());
        // La cadencia, siempre: dos episodios del mismo tamaño pueden ir a 24 y
        // a 25 fotogramas por segundo.
        unawaited(_applyFrameRate());
        tooBigForSoftware.value =
            software && !softwareCanHandle(size.width * size.height);
        if (size == _video) return;
        _video = size;
        unawaited(_applyGeometry());
      }))
      ..add(player.stream.playing.listen(_keepScreenOn))
      ..add(player.stream.playlist.listen((list) {
        final uri = list.index >= 0 && list.index < list.medias.length
            ? QuickOpen.original(list.medias[list.index].uri)
            : null;
        if (uri != _uri) _reopened = false;
        _uri = uri;
        starved.value = tooBigForSoftware.value = false;
        _codecError = false;
        codecProfile = '';
        dolbyVisionProfile.value = null;
        _newEpoch();
        _logLevel('v');
        _startWatch();
      }))
      ..add(player.stream.error.listen((e) {
        if (!_isCodecError(e)) return;
        _codecError = true;
        _startWatch();
      }))
      ..add(player.stream.log.listen((l) {
        final m = _dolbyVision.firstMatch(l.text);
        if (m != null) dolbyVisionProfile.value = int.parse(m[1]!);
        if (kRensiQa && _openingLog.hasMatch(l.text)) {
          debugPrint('RENSI_MPV ${l.prefix}: ${scrubCredentials(l.text.trim())}');
        }
      }))
      ..add(player.stream.track.listen((t) {
        _followSubtitle(t.subtitle);
        _startWatch();
      }));
  }

  /// Enciende o apaga la capa de subtítulos de imagen según la pista elegida.
  void _followSubtitle(SubtitleTrack track) {
    final images = imageSubtitles;
    if (images == null || _disposed) return;
    final wanted =
        isImageSubtitleCodec(track.codec) ? track.codec!.toLowerCase() : null;
    final sameTrack = track.id == _imageTrack;
    _imageTrack = track.id;
    if (wanted == _imageCodec) {
      if (!sameTrack) images.restart();
      return;
    }
    _imageCodec = wanted;
    // Los de Blu-ray se colocan sobre la pantalla entera, franjas incluidas; los
    // de TDT y DVD, sobre el vídeo. Como orden, que no espera al núcleo. Que mpv
    // los dibuje (`sub-visibility`) lo enciende `CinemaSession`.
    final pgs = wanted == 'hdmv_pgs_subtitle' || wanted == 'pgssub';
    unawaited(_native.command(
        ['set', 'stretch-image-subs-to-screen', pgs ? 'yes' : 'no']));
    wanted == null ? images.stop() : images.start(_handle);
  }

  /// QA: los pasos de la apertura, para saber en cuál se va el tiempo. Nada con
  /// títulos ni direcciones.
  static final _openingLog = RegExp(
      r'^(Trying demuxer|Detected file format|Found .mov|mp4: |Selected decoder|'
      r'Using hardware|Starting playback|first (video|audio) frame|Seek|'
      r'demuxer read all|Opening done|starting (video|audio)|Decoder format|'
      r'Stream opened|Using underrun)', caseSensitive: false);

  static final _dolbyVision =
      RegExp(r'^Found Dolby Vision config record: profile (\d+)');

  /// mpv solo cuenta el perfil en el registro detallado, y este tiene coste: se
  /// pide al abrir cada título y se quita en cuanto hay imagen.
  /// En directo se dejan los avisos: FFmpeg cuenta ahí las reconexiones.
  String get _quiet => _isLive ? 'warn' : 'error';

  void _logLevel(String level) =>
      unawaited(_invoke('registro', {'handle': _handle, 'nivel': level}));

  void _setWindow(Map<String, dynamic>? size) {
    final w = (size?['ancho'] as num?)?.toDouble() ?? 0;
    final h = (size?['alto'] as num?)?.toDouble() ?? 0;
    if (w > 0 && h > 0) _window = Size(w, h);
  }

  /// Modo de pantalla (ajustar, rellenar, zoom…) y margen de sobrebarrido.
  Future<void> setFit(BoxFit fit, {double? overscan}) {
    _fit = fit;
    _overscan = overscan ?? _overscan;
    return _applyGeometry();
  }

  Future<void> _applyGeometry() async {
    if (_disposed || _window == Size.zero) return;
    final r = planeRect(
        window: _window, video: _video, fit: _fit, overscan: _overscan);
    await _invoke('geometria', {
      'x': r.left.toInt(),
      'y': r.top.toInt(),
      'ancho': r.width.toInt(),
      'alto': r.height.toInt(),
    });
  }

  Future<void> _applyFrameRate() async {
    final p = await _read(const ['container-fps']);
    final fps = double.tryParse(p['container-fps'] ?? '') ?? 0;
    if (fps <= 0) return;
    _note('cadencia', {'fps': fps.toStringAsFixed(2)});
    await _invoke('cadencia', fps);
  }

  void _keepScreenOn(bool playing) =>
      unawaited(_invoke('mantenerEncendida', playing));

  Future<void> _invoke(String method, [Object? args]) async {
    if (_disposed) return;
    try {
      await channel.invokeMethod<void>(method, args);
    } catch (_) {
      // Mejoras sobre una imagen que ya está puesta: su fallo no la quita.
    }
  }

  // Vigila hasta el primer fotograma, tarde lo que tarde (hay servidores muy
  // lentos), y 10 s más: es cuando el motor decide si puede con el título. Luego
  // no se consulta nada.
  void _startWatch() {
    _watch?.cancel();
    if (_disposed) return;
    var ticks = 0;
    _watch = Timer.periodic(const Duration(milliseconds: 250), (t) async {
      if (hasFrame.value && ++ticks > 40) t.cancel();
      // Si mpv tarda en contestar no se amontonan preguntas.
      if (_checking) return;
      _checking = true;
      try {
        await _check();
      } finally {
        _checking = false;
      }
    });
  }

  static const _watched = [
    'vo-configured',
    'video-params/w',
    'video-params/rotate',
    'vid',
    'hwdec-current',
    'current-tracks/video/codec-profile',
  ];

  static const _pulseEvery = Duration(seconds: 2);

  /// Latidos seguidos sin respuesta (6 s, como en textura), parado (10 s) o sin
  /// que llegue la primera imagen (8 s, como en textura).
  static const _maxMissed = 3;
  static const _maxStill = 5;
  static const _maxNoPicture = 4;

  /// Latidos con la misma imagen en la superficie y la posición avanzando (30 s).
  static const _maxFrozen = 15;
  Timer? _pulseTimer;
  bool _awaitingPulse = false;
  int _missed = 0;
  int _still = 0;
  int _noPicture = 0;
  int _frozen = 0;

  /// Latidos de margen tras cada enganche en directo: no se puede saltar, y la
  /// imagen espera al siguiente fotograma clave (los hay cada 14 s).
  static const _liveGrace = 5;
  int _grace = 0;

  /// Latidos seguidos avanzando bien que devuelven la oportunidad de reabrir: 5 min.
  static const _healthyBeats = 150;
  int _healthy = 0;
  int _dry = 0;
  Duration _lastPosition = Duration.zero;
  double? _lastAudio;

  static bool get _inForeground {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed;
  }

  /// Vigila durante todo el título. Con mpv bloqueado dentro del decodificador no
  /// hay error ni fin de carga: la imagen se queda quieta para siempre.
  void _pulse() {
    if (!_awaitingPulse) {
      _awaitingPulse = true;
      unawaited(_beat().whenComplete(() => _awaitingPulse = false));
      return;
    }
    // Hay una sola pregunta en vuelo: si mpv no vuelve, no se amontonan.
    if (!_inForeground) {
      _missed = 0;
    } else if (++_missed >= _maxMissed) {
      _setBlocked(true);
    }
  }

  /// Qué distingue cada parada (medido con libmpv y las opciones de la app):
  ///  - corte de red: posición y sonido quietos con `demuxer-cache-duration` a 0.
  ///    La app usa `cache-pause=no`, así que `paused-for-cache` no se activa;
  ///  - parado con datos: lo mismo con datos por delante;
  ///  - imagen perdida: `audio-pts` avanza y la posición no, porque la lleva el
  ///    último fotograma. Si mpv llega a dar el vídeo por terminado, la posición
  ///    pasa a seguir al sonido y `avsync` queda en 0. Eso solo es un indicio: un
  ///    vídeo sano da «-0.000000» en algunos fotogramas (mpv redondea a seis
  ///    decimales), y un salto puede dejar todos los latidos cayendo en uno de ellos:
  ///    2 s es también lo normal entre fotogramas clave. Lo decide si cambia la imagen
  ///    de la superficie
  ///    ([_pictureStill]), con más margen porque hay escenas quietas.
  /// `estimated-frame-number` no sirve: mpv lo calcula a partir de la posición.
  Future<void> _beat() async {
    final epoch = _epoch;
    final p = await _read(const [
      'pause',
      'paused-for-cache',
      'seeking',
      'eof-reached',
      'demuxer-cache-duration',
      'audio-pts',
      'avsync',
      'container-fps',
    ]);
    if (_disposed) return;
    _missed = 0;
    _setBlocked(false);
    final s = player.state;
    final audio = double.tryParse(p['audio-pts'] ?? '');
    final heard =
        audio != null && _lastAudio != null && audio - _lastAudio! > 0.5;
    final moved = s.position != _lastPosition;
    _lastAudio = audio;
    _lastPosition = s.position;
    final shouldAdvance = _inForeground &&
        _attached &&
        fallback.value == null &&
        s.playing &&
        !s.buffering &&
        !s.completed &&
        p['pause'] == 'no' &&
        ![p['paused-for-cache'], p['seeking'], p['eof-reached']]
            .contains('yes');
    if (!shouldAdvance) {
      _still = _frozen = _noPicture = _dry = 0;
      starved.value = false;
      return;
    }
    if (_grace > 0) {
      _grace--;
      return;
    }
    if (!hasFrame.value) {
      _noPicture = _hasVideo && (heard || moved) ? _noPicture + 1 : 0;
      if (_noPicture >= _maxNoPicture) _loseTitle(PlaneFallbackReason.noPicture);
      return;
    }
    final ending = s.duration > Duration.zero &&
        s.duration - s.position < const Duration(seconds: 30);
    // Un pase de diapositivas tarda más que esto en cambiar de fotograma.
    // Solo si el archivo lo declara: muchos no dicen su cadencia (vacía o 0).
    final fps = double.tryParse(p['container-fps'] ?? '') ?? 0;
    final slow = fps > 0 && fps < 1;
    final suspect = heard && !ending && !slow;
    final unsynced =
        suspect && moved && double.tryParse(p['avsync'] ?? '') == 0;
    if (!unsynced) _lastPicture = null;
    final still = unsynced && await _pictureStill();
    if (_disposed || epoch != _epoch) return;
    _frozen = still ? _frozen + 1 : 0;
    final pictureLost = suspect && !moved;
    // Parado del todo: en directo lo reabre ya el vigilante del reproductor.
    final stopped = !_isLive && !moved && !heard;
    final cache = double.tryParse(p['demuxer-cache-duration'] ?? '') ?? 0;
    _dry = stopped && cache < 1 ? _dry + 1 : 0;
    starved.value = _dry >= 2;
    _still = pictureLost || stopped && cache >= 1 ? _still + 1 : 0;
    _healthy = moved && !still ? _healthy + 1 : 0;
    if (_healthy >= _healthyBeats) _reopened = false;
    if (_still < _maxStill && _frozen < _maxFrozen) return;
    final noPicture = pictureLost || still;
    if (!_reopened) {
      _reopened = true;
      _still = _frozen = 0;
      debugPrint('RENSI_DEC parado salida=plano accion=reabrir'
          ' motivo=${noPicture ? 'sin_imagen' : 'posicion'}'
          ' cache=${cache.toStringAsFixed(1)}'
          ' pos=${s.position.inMilliseconds}');
      _note('plano reabre', {'motivo': noPicture ? 'sin_imagen' : 'posicion'});
      reopenRequests.value++;
    } else {
      _loseTitle(noPicture
          ? PlaneFallbackReason.noPicture
          : PlaneFallbackReason.stalled);
    }
  }

  String? _lastPicture;

  /// ¿Sigue en la superficie la misma imagen que en el latido anterior? En el
  /// primero, sin nada con que comparar, sí: hacen falta [_maxFrozen] seguidos. Si no
  /// se puede mirar, no: ante la duda no se reabre.
  Future<bool> _pictureStill() async {
    String? now;
    try {
      final s = await sample().timeout(const Duration(seconds: 1));
      if (s.code == 0) now = s.hash;
    } catch (_) {
      // Sin muestra.
    }
    final still = now != null && (_lastPicture == null || _lastPicture == now);
    _lastPicture = now;
    return still;
  }

  bool get _hasVideo => player.state.tracks.video.any((t) =>
      t.id != 'auto' && t.id != 'no' && t.image != true && t.albumart != true);

  void _loseTitle(PlaneFallbackReason reason) {
    debugPrint('RENSI_DEC respaldo salida=plano motivo=${reason.name}'
        ' pos=${player.state.position.inMilliseconds}');
    _note('plano respaldo', {'motivo': reason.name});
    _requestFallback(reason);
  }

  void _setBlocked(bool now) {
    if (blocked.value == now) return;
    blocked.value = now;
    _note(now ? 'plano bloqueado' : 'plano desbloqueado');
    debugPrint(now
        ? 'RENSI_DEC bloqueado salida=plano motivo=mpv_mudo'
            ' pos=${player.state.position.inMilliseconds}'
        : 'RENSI_DEC desbloqueo salida=plano ok=true');
  }

  /// ¿Admite este título los subtítulos de imagen?
  bool get canShowImageSubtitles =>
      imageSubtitles != null || softwareWorks && softwareKeepsUp;

  /// ¿Llega el procesador a este tamaño? Sin saberlo, sí.
  bool get softwareKeepsUp {
    var pixels = _video.width * _video.height;
    for (final t in player.state.tracks.video) {
      pixels = math.max(pixels, (t.w ?? 0) * (t.h ?? 0).toDouble());
    }
    return softwareCanHandle(pixels);
  }

  Future<void> _check() async {
    if (_disposed) return;
    final tracks = player.state.tracks;
    bool real(String id) => id != 'auto' && id != 'no';
    // Decidido el respaldo, o título sin vídeo (radio): nada más que vigilar.
    if (fallback.value != null ||
        !tracks.video.any((t) => real(t.id)) &&
            tracks.audio.any((t) => real(t.id))) {
      _watch?.cancel();
      _logLevel(_quiet);
      return;
    }
    final epoch = _epoch;
    final p = _attached ? await _read(_watched) : const <String, String>{};
    if (_disposed || epoch != _epoch) return;
    if (_attached && p.isEmpty) return;
    final profile = p['current-tracks/video/codec-profile'] ?? '';
    if (profile.isNotEmpty) codecProfile = profile;
    final state = player.state;
    if (!hasFrame.value &&
        p['vo-configured'] == 'yes' &&
        // `force-window` configura la salida aunque no haya vídeo: hace falta
        // que el decodificador haya entregado algo.
        (p['video-params/w'] ?? '').isNotEmpty &&
        (state.playing ? state.position > Duration.zero : true)) {
      hasFrame.value = true;
      if (!_firstFrame.isCompleted) _firstFrame.complete();
      _logLevel(_quiet);
      // La superficie nueva no recuerda la cadencia que tenía la anterior.
      unawaited(_applyFrameRate());
    }
    final sub = state.track.subtitle;
    final reason = planeFallbackFor(PlaneSnapshot(
      attached: _attached,
      videoTracks: state.tracks.video
          .where((t) => t.id != 'auto' && t.id != 'no')
          .length,
      vid: p['vid'] ?? '',
      hwdecCurrent: hasFrame.value ? p['hwdec-current'] ?? '' : '',
      rotate: int.tryParse(p['video-params/rotate'] ?? '') ?? 0,
      subtitleCodec: imageSubtitles == null ? sub.codec : null,
      codecErrorWithoutFrame: _codecError && !hasFrame.value,
      mpvPaints: engine.mpvPaints,
    ));
    if (reason != PlaneFallbackReason.imageSubtitles) _refused = null;
    if (reason == null) {
      _suspicious = 0;
    } else if (reason == PlaneFallbackReason.imageSubtitles &&
        !(canShowImageSubtitles &&
            EngineFeatures.current.canShowSubtitle(sub.codec))) {
      if (_refused == sub.id) return; // la orden de quitarla ya va en camino
      _refused = sub.id;
      await player.setSubtitleTrack(SubtitleTrack.no());
      if (!_disposed) refusedSubtitles.value++;
    } else if (++_suspicious >= 3 ||
        reason == PlaneFallbackReason.imageSubtitles) {
      // Tres lecturas seguidas: entre títulos `vid` pasa por «no» un instante.
      _requestFallback(reason);
    }
  }

  String? _refused;

  void _requestFallback(PlaneFallbackReason reason) {
    if (_disposed) return;
    fallback.value ??= reason;
  }

  /// Huella del fotograma que hay AHORA en la superficie; dos lecturas distintas
  /// prueban que el vídeo avanza aunque la captura de pantalla salga negra.
  Future<({int code, int luma, String hash})> sample() async {
    final m = await channel.invokeMapMethod<String, dynamic>('muestra');
    return (
      code: (m?['codigo'] as int?) ?? -9,
      luma: (m?['luma'] as int?) ?? 0,
      hash: (m?['huella'] as String?) ?? '-',
    );
  }

  /// Idempotente: todas las llamadas esperan al mismo cierre. Al completarse, mpv
  /// ya no tiene la superficie y nada nativo usa su handle; `player.dispose` lo
  /// espera, así que con mpv atascado el reproductor no se destruye debajo.
  Future<void> dispose() => _closing ??= _close();

  /// Como [dispose], pero nunca espera más de 4 s. Si vence, el decodificador
  /// queda ocupado: `VideoDecoderSession.processStuck` avisa al título siguiente,
  /// porque solo reiniciar el proceso lo libera. Quitar la Surface no sirve (en
  /// la TV real mpv siguió pidiendo búferes sin fin).
  Future<void> close() => _tracked ??=
      VideoDecoderSession.trackClose(dispose(), output: 'plano');

  Future<void> _close() async {
    _disposed = true;
    imageSubtitles?.dispose();
    _watch?.cancel();
    _pulseTimer?.cancel();
    if (!_attachedOnce.isCompleted) {
      _attachedOnce.completeError(
          const PlaneUnavailable('el reproductor se cerró', closed: true));
    }
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    // No se retira de `player.platform.release`: media_kit recorre esa lista
    // mientras nos llama, y tocarla abortaría su cierre (mpv quedaría vivo).
    try {
      if (_handle != 0) {
        await channel.invokeMethod<void>('cerrar', {'handle': _handle});
      }
    } catch (_) {}
    if (identical(_current, this)) _current = null;
  }
}
