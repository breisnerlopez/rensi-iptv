import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

/// Lo que [VideoDecoderSession] necesita del reproductor. Existe para poder
/// probar la sesión sin libmpv.
abstract class DecoderPort {
  /// Se abrió un título (o la lista nativa pasó al siguiente).
  Stream<OpenedMedia> get opened;

  /// Cambiaron las pistas: ya se puede leer [videoCodec].
  Stream<void> get tracksChanged;

  /// Errores de mpv que no son del audio.
  Stream<String> get errors;

  /// Códec de la pista de video en uso; '' si aún no se sabe o no hay.
  String get videoCodec;

  /// Propiedad de mpv; '' si no está disponible.
  Future<String> property(String name);

  DecoderSample sample(Duration at);

  /// Deja mpv listo para abrir con [mode].
  Future<void> applyMode(VideoDecoderMode mode);

  /// Reabre el título actual en [start] (en vivo se ignora).
  Future<void> reopen(Duration start);
}

class OpenedMedia {
  const OpenedMedia(this.uri, this.start);
  final String uri;
  final Duration? start;
}

/// Decodificador de UN reproductor: elige el modo de cada título, vigila que dé
/// imagen y, si no, pasa al siguiente modo en la misma posición y lo recuerda.
///
/// Las reglas están en video_decoder_policy.dart. Cada decisión deja una línea
/// `RENSI_DEC` en logcat, también en release (sin títulos ni direcciones).
class VideoDecoderSession {
  VideoDecoderSession({
    required this.port,
    required this.facts,
    required this.titleKey,
    required this.isLive,
    this.preference = 'auto',
    this.preferenceDevice = '',
    DecoderMemory? memory,
    this.saveMemory,
    this.onFallback,
    this.onExhausted,
    this.isForeground = _appIsForeground,
    this.log = _defaultLog,
    this.sampleEvery = const Duration(milliseconds: 500),
  }) : memory = memory ?? DecoderMemory() {
    _choice = _choose();
    _plan = _newPlan(_choice.mode);
  }

  /// La del reproductor que está en pantalla, si hay.
  static VideoDecoderSession? current;

  final DecoderPort port;
  final DeviceVideoFacts? facts;

  /// Identidad del título actual, para recordar los que necesitan otro modo.
  final String Function() titleKey;

  /// En vivo no se recuerda por canal: un fallo suelto lo condenaría al software.
  final bool Function() isLive;
  final String preference;
  final String preferenceDevice;
  final DecoderMemory memory;
  final Future<void> Function(DecoderMemory memory)? saveMemory;

  /// Se pasó a otro modo porque el anterior no daba imagen.
  final VoidCallback? onFallback;

  /// Ningún modo dio imagen.
  final void Function(String lastError)? onExhausted;
  final bool Function() isForeground;
  final void Function(String line) log;
  final Duration sampleEvery;

  final _monitor = DecoderHealthMonitor();
  final _clock = Stopwatch();
  final _subs = <StreamSubscription<void>>[];
  late DecoderChoice _choice;
  late DecoderFallbackPlan _plan;
  VideoDecoderMode? _sticky; // respaldo que ya funcionó en esta misma cola
  Timer? _timer;
  String? _uri;
  Duration _start = Duration.zero; // dónde retomar si hay que reabrir
  String _codec = '';
  String _profile = '';
  String _lastError = '';
  bool _firstFrameLogged = false;
  bool _titleLogged = false; // con el códec ya conocido
  bool _switching = false;
  bool _checking = false;
  bool _exhausted = false;
  bool _disposed = false;
  bool _userSwitched = false;
  int _noOutput = 0;

  bool get _auto => preference == 'auto' || _choice.reason != 'usuario';

  VideoDecoderMode get mode => _plan.current;

  static bool _appIsForeground() {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed;
  }

  static void _defaultLog(String line) => debugPrint(line);

  void start() {
    current = this;
    _subs
      ..add(port.opened.listen(_onOpened))
      ..add(port.tracksChanged.listen((_) => unawaited(_onTracks())))
      ..add(port.errors.listen(_onError));
    _clock.start();
    _logMode();
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (identical(current, this)) current = null;
  }

  DecoderFallbackPlan _newPlan(VideoDecoderMode m) =>
      DecoderFallbackPlan(m, copyBroken: isCopyBackBroken(facts));

  DecoderChoice _choose() => chooseDecoder(
        facts: facts,
        preference: preference,
        preferenceDevice: preferenceDevice,
        codec: _codec,
        profile: _profile,
        learned: memory.modeFor(
            title: isLive() ? '' : titleKey(), codec: _codec),
      );

  void _logMode() => log(_line('modo', motivo: _choice.reason));

  String _line(String event, {String? motivo, String extra = ''}) {
    final (vo, hwdec) = switch (mode) {
      VideoDecoderMode.direct => ('mediacodec_embed', 'mediacodec'),
      VideoDecoderMode.copy => ('gpu', 'auto-safe'),
      VideoDecoderMode.software => ('gpu', 'no'),
    };
    return 'RENSI_DEC $event mode=${mode.id} vo=$vo hwdec=$hwdec'
        '${motivo == null ? '' : ' motivo=$motivo'}'
        ' plataforma=${facts?.label ?? '?'}'
        ' codec=${_codec.isEmpty ? '?' : _codec}$extra';
  }

  void _restartWatch() {
    _monitor.reset();
    _firstFrameLogged = false;
    _noOutput = 0;
    _lastError = '';
    _timer?.cancel();
    _timer = Timer.periodic(sampleEvery, (_) => unawaited(_tick()));
  }

  void _onOpened(OpenedMedia media) {
    if (_disposed) return;
    // Tras agotar los modos, un "Reintentar" vuelve a empezar por el primero.
    final newTitle = media.uri != _uri || _exhausted;
    _uri = media.uri;
    _start = media.start ?? (newTitle ? Duration.zero : _start);
    _clock.reset();
    if (newTitle) {
      _exhausted = false;
      _userSwitched = false;
      _titleLogged = false;
      _plan = _newPlan(mode);
      unawaited(_chooseForTitle());
    }
    _restartWatch();
  }

  /// El códec del título nuevo aún no se sabe: se supone el del anterior (lo
  /// normal en una serie) y lo corrige [_onTracks] si no era.
  Future<void> _chooseForTitle() async {
    final uri = _uri;
    // El reproductor escucha el mismo evento para saber en qué título está; hay
    // que dejarle terminar antes de preguntar por titleKey.
    await Future<void>.delayed(Duration.zero);
    if (_disposed || uri != _uri || _switching) return;
    _choice = _choose();
    final sticky = isLive() ? null : _sticky;
    if (sticky != null && sticky != _choice.mode) {
      _choice = DecoderChoice(sticky, 'cola');
    }
    if (_choice.mode == mode) return;
    _plan = _newPlan(_choice.mode);
    _logMode();
    await _switch();
  }

  Future<void> _onTracks() async {
    final codec = port.videoCodec.toLowerCase();
    if (_disposed || codec.isEmpty) return;
    final uri = _uri;
    final profile = await _property('current-tracks/video/codec-profile');
    if (_disposed || uri != _uri) return;
    if (codec == _codec && profile == _profile) {
      if (!_titleLogged) _logMode();
      _titleLogged = true;
      return;
    }
    _titleLogged = true;
    _codec = codec;
    _profile = profile;
    // Tras un respaldo manda lo observado, no lo que diga la tabla.
    if (_plan.hasFallenBack || _switching || _choice.reason == 'cola') return;
    _choice = _choose();
    final changes = _choice.mode != mode;
    if (changes) _plan = _newPlan(_choice.mode);
    _logMode();
    if (changes) await _switch();
  }

  /// ¿Es un error del decodificador del que ya se ocupa la sesión? Entonces no hay
  /// que enseñárselo al usuario ni reabrir por otro lado.
  bool absorbs(String error) =>
      !_disposed && !_exhausted && isVideoDecoderError(error);

  void _onError(String error) {
    if (!absorbs(error)) return;
    _lastError = error;
    _monitor.noteDecoderError();
  }

  Future<void> _tick() async {
    if (_disposed || _switching || _checking) return;
    if (!isForeground()) {
      _monitor.interrupt(); // sin Surface no hay video que esperar
      return;
    }
    final s = port.sample(_clock.elapsed);
    if (!_firstFrameLogged && s.width > 0 && s.height > 0) {
      _firstFrameLogged = true;
      unawaited(_logFirstFrame(s));
    }
    switch (_monitor.add(s)) {
      case DecoderVerdict.pending:
        return;
      case DecoderVerdict.failed:
        await _fallBack(_lastError.isEmpty ? 'sin_imagen' : 'error_decodificador');
      case DecoderVerdict.working:
        _checking = true;
        try {
          await _confirmWorking();
        } finally {
          _checking = false;
        }
    }
  }

  Future<void> _logFirstFrame(DecoderSample s) async {
    final ms = _clock.elapsedMilliseconds;
    final hwdec = await _property('hwdec-current');
    final vo = await _property('current-vo');
    if (_disposed) return;
    log(_line('primer_fotograma',
        extra: ' tam=${s.width}x${s.height} ms=$ms'
            ' vo_real=${vo.isEmpty ? '?' : vo}'
            ' hwdec_real=${hwdec.isEmpty ? '?' : hwdec}'));
  }

  /// El video avanza y tiene tamaño. Falta saber que además se pinta: con salida
  /// directa, un fotograma decodificado por software no llega a la pantalla.
  Future<void> _confirmWorking() async {
    final uri = _uri;
    final softwareInDirect = mode == VideoDecoderMode.direct &&
        await _property('hwdec-current') == 'no';
    final painted = (await _property('video-out-params/w')).isNotEmpty;
    if (_disposed || uri != _uri) return;
    if (softwareInDirect || !painted) {
      if (++_noOutput < 2) {
        _monitor.reset(); // puede ser el instante en que se recrea la Surface
        return;
      }
      return _fallBack(softwareInDirect ? 'sin_hardware' : 'no_pinta');
    }
    _timer?.cancel();
    if (_plan.hasFallenBack) {
      await _remember();
    } else if (memory.absolve(_codec)) {
      await _save();
    }
  }

  Future<void> _remember() async {
    final format = await _property('video-params/pixelformat');
    if (_disposed) return;
    if (!isLive()) _sticky = mode;
    if (!_auto) return; // lo eligió el usuario: no hay "automático" que enseñar
    memory.learn(mode,
        title: isLive() ? '' : titleKey(),
        codec: _codec,
        codecWide: isCommonPixelFormat(_codec, format) || _userSwitched,
        certain: _userSwitched);
    log(_line('aprendido', extra: ' formato=${format.isEmpty ? '?' : format}'));
    await _save();
  }

  Future<void> _save() async {
    try {
      await saveMemory?.call(memory);
    } catch (e) {
      log('RENSI_DEC memoria_no_guardada $e');
    }
  }

  Future<void> _fallBack(String reason) async {
    final error = _lastError;
    final from = mode;
    if (_plan.next() == null) {
      _timer?.cancel();
      _exhausted = true;
      log(_line('agotado', motivo: reason));
      onExhausted?.call(error);
      return;
    }
    log(_line('respaldo', motivo: reason, extra: ' desde=${from.id}'));
    onFallback?.call();
    await _switch();
  }

  Future<void> _apply(VideoDecoderMode m) async {
    try {
      await port.applyMode(m);
    } catch (e) {
      log('RENSI_DEC cambio_fallido ${e.runtimeType}');
    }
  }

  Future<void> _switch() async {
    _switching = true;
    _timer?.cancel();
    // Solo si este intento llegó a dar imagen su posición vale: justo al cambiar
    // de episodio el reproductor aún informa la del anterior.
    if (_firstFrameLogged) _start = port.sample(_clock.elapsed).position;
    try {
      await _apply(mode);
      if (!_disposed) await port.reopen(_start);
    } catch (e) {
      log('RENSI_DEC cambio_fallido ${e.runtimeType}');
    } finally {
      _switching = false;
      if (!_disposed) _restartWatch();
    }
  }

  /// "El video se ve mal": pasa al modo siguiente y lo recuerda. La app no puede
  /// ver que la imagen sale corrupta; el usuario sí. False = no quedan modos.
  Future<bool> tryNextMode() async {
    if (_disposed || _switching) return false;
    final from = mode;
    if (_plan.next() == null) return false;
    _userSwitched = true;
    _exhausted = false;
    log(_line('respaldo', motivo: 'usuario_ve_mal', extra: ' desde=${from.id}'));
    onFallback?.call();
    await _switch();
    return true;
  }

  Future<String> _property(String name) async {
    try {
      return await port
          .property(name)
          .timeout(const Duration(seconds: 2), onTimeout: () => '');
    } catch (_) {
      return '';
    }
  }
}

/// [DecoderPort] sobre media_kit.
class MediaKitDecoderPort implements DecoderPort {
  MediaKitDecoderPort(this.player, this.configuration, this._reopen)
      : controller = VideoController(player, configuration: configuration);

  final Player player;
  final SwitchableVideoConfiguration configuration;
  final VideoController controller;
  final Future<void> Function(Duration start) _reopen;

  @override
  Stream<OpenedMedia> get opened => player.stream.playlist
      .where((p) => p.index >= 0 && p.index < p.medias.length)
      .map((p) => OpenedMedia(p.medias[p.index].uri, p.medias[p.index].start));

  @override
  Stream<void> get tracksChanged => player.stream.tracks;

  @override
  Stream<String> get errors =>
      player.stream.log
      .where((l) => l.level == 'error' && l.prefix != 'ad')
      .map((l) => l.text);

  /// Pistas de video de verdad (no "auto"/"no" ni una carátula incrustada).
  Iterable<VideoTrack> get _videoTracks => player.state.tracks.video.where((t) =>
      t.id != 'auto' &&
      t.id != 'no' &&
      t.image != true &&
      t.albumart != true);

  @override
  String get videoCodec => _videoTracks.firstOrNull?.codec ?? '';

  @override
  Future<String> property(String name) async {
    final p = player.platform;
    return p is NativePlayer ? p.getProperty(name) : '';
  }

  @override
  DecoderSample sample(Duration at) {
    final s = player.state;
    final ahead = s.buffer - s.position;
    return DecoderSample(
      at: at,
      position: s.position,
      playing: s.playing,
      hasVideoTrack: s.track.video.id != 'no' && _videoTracks.isNotEmpty,
      width: s.width ?? 0,
      height: s.height ?? 0,
      bufferedSecs: ahead.isNegative ? 0 : ahead.inMilliseconds / 1000,
    );
  }

  @override
  Future<void> applyMode(VideoDecoderMode mode) async {
    configuration.mode = mode;
    final p = player.platform;
    if (p is! NativePlayer) return;
    final native = await controller.platform.future;
    await p.setProperty('vid', 'no');
    await p.setProperty('hwdec', configuration.effectiveHwdec);
    // AndroidVideoController no se exporta. Su widListener vuelve a montar la
    // salida con configuration.vo, en el orden que exige la Surface (con wid=0 el
    // vo tiene que ser null) y sin pisarse con un cambio de Surface en curso.
    // ignore: avoid_dynamic_calls
    await (native as dynamic).widListener();
    await p.setProperty('vid', 'auto');
  }

  @override
  Future<void> reopen(Duration start) => _reopen(start);
}

/// Monta la sesión de un reproductor en Android y la arranca. Null en el resto
/// de plataformas, que usan el controlador normal de media_kit.
Future<(VideoDecoderSession, VideoController)?> startVideoDecoderSession({
  required Player player,
  required String preference,
  required bool isTelevision,
  required String Function() titleKey,
  required bool Function() isLive,
  required Future<void> Function(Duration start) reopen,
  required VoidCallback onFallback,
  required void Function(String lastError) onExhausted,
}) async {
  if (kIsWeb || !Platform.isAndroid) return null;
  // Sin respuesta del canal se sigue sabiendo si es una TV, que es lo que decide.
  final facts = await VideoDecoderService.deviceFacts() ??
      DeviceVideoFacts(isTelevision: isTelevision);
  var preferenceDevice = '';
  var memory = <String, String>{};
  try {
    preferenceDevice = await UserPreferences.getVideoDecoderDevice()
        .timeout(const Duration(seconds: 2));
    memory = await UserPreferences.getVideoDecoderMemory(facts.fingerprint)
        .timeout(const Duration(seconds: 2));
  } catch (_) {}
  final configuration = SwitchableVideoConfiguration(VideoDecoderMode.copy);
  final port = MediaKitDecoderPort(player, configuration, reopen);
  final session = VideoDecoderSession(
    port: port,
    facts: facts,
    preference: preference,
    preferenceDevice: preferenceDevice,
    memory: DecoderMemory(memory),
    saveMemory: (m) =>
        UserPreferences.setVideoDecoderMemory(facts.fingerprint, m.entries),
    titleKey: titleKey,
    isLive: isLive,
    onFallback: onFallback,
    onExhausted: onExhausted,
  );
  // media_kit lee la configuración en el siguiente fotograma, no al construir.
  configuration.mode = session.mode;
  session.start();
  return (session, port.controller);
}
