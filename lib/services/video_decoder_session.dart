import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

/// Lo que [VideoDecoderSession] necesita del reproductor. Existe para poder
/// probar la sesión sin libmpv.
abstract class DecoderPort {
  /// Empezó OTRO título (también si la lista nativa pasó al siguiente). media_kit
  /// no avisa cuando se reabre el mismo.
  Stream<OpenedMedia> get opened;

  /// Cambiaron las pistas: ya se puede leer [videoCodec].
  Stream<void> get tracksChanged;

  /// Errores de mpv que no son del audio.
  Stream<String> get errors;

  /// Códec de la pista de video en uso; '' si aún no se sabe o no hay.
  String get videoCodec;

  /// Propiedad de mpv; '' si no está disponible.
  Future<String> property(String name);

  /// Estado del título abierto AHORA. Mientras mpv no lo tenga cargado, vacío:
  /// nunca datos del anterior.
  Future<DecoderSample> sample(Duration at);

  /// Última posición conocida aunque mpv ya haya cerrado el archivo. Puede ser
  /// del título anterior si este aún no ha avanzado.
  Duration get lastPosition;

  /// Deja mpv listo para abrir con [mode].
  Future<void> applyMode(VideoDecoderMode mode);

  /// Reabre el título actual en [start] (en vivo se ignora).
  Future<void> reopen(Duration start);

  /// Suelta el decodificador y después la Surface, en ese orden y con límite de
  /// tiempo. Hay que llamarlo antes de cerrar el reproductor: hay televisores con
  /// un solo decodificador, y mientras siga ocupado no se ve nada más.
  Future<DecoderRelease> release();

  /// Termina cuando mpv suelta el decodificador, aunque [release] se cansara.
  Future<void> get freed;

  /// Imágenes de vídeo que retiene Flutter, para el registro.
  Future<String> heldImages();

  /// Saca a mpv de un bloqueo dentro del decodificador. False = sigue sin responder.
  Future<bool> unblock();

  /// Número de reproductor desde que arrancó la app.
  int get number;
}

enum DecoderRelease {
  clean, // mpv lo soltó
  forced, // hubo que devolverle las imágenes que retenía Flutter
  stuck, // sigue ocupado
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

  /// Reproductores que aún no han soltado el decodificador.
  static int _alive = 0;

  /// Un reproductor anterior no soltó el decodificador. Abrir otro no serviría:
  /// tampoco daría imagen y se sumaría a los atascados. Solo queda reiniciar.
  static bool get processStuck => _stuck > 0;
  static int _stuck = 0;

  @visibleForTesting
  static void resetForTests() {
    _alive = _stuck = 0;
    _closing = null;
  }

  static Future<void>? _closing; // null: nada se ha cerrado aún

  /// Espera a que el reproductor anterior suelte el decodificador.
  static Future<void> previousReleased() async {
    try {
      await _closing?.timeout(const Duration(seconds: 5), onTimeout: () {});
    } catch (_) {}
  }

  /// Cierre de una salida que no lleva sesión (el plano de vídeo): cuenta como el
  /// de cualquier reproductor para [previousReleased] y [processStuck]. [freed]
  /// termina cuando mpv suelta el decodificador; aquí se espera con límite.
  static Future<void> trackClose(Future<void> freed,
      {required String output, Duration limit = const Duration(seconds: 4)}) {
    final previous = _closing;
    return _closing = () async {
      final clock = Stopwatch()..start();
      final ok = await freed
          .then((_) => true)
          .timeout(limit, onTimeout: () => false);
      if (!ok) {
        _stuck++;
        unawaited(freed.then((_) {
          _stuck--;
          _defaultLog('RENSI_DEC liberado_tarde salida=$output');
        }));
      }
      _defaultLog('RENSI_DEC cierre salida=$output liberado=$ok'
          ' ms=${clock.elapsedMilliseconds}');
      await previous;
    }();
  }

  final DecoderPort port;
  final DeviceVideoFacts? facts;

  /// Identidad del título actual, para recordar los que necesitan otro modo.
  final String Function() titleKey;

  /// En vivo no se recuerda por canal: un fallo suelto lo condenaría al software.
  final bool Function() isLive;
  final String preference;
  final DecoderMemory memory;
  final Future<void> Function(DecoderMemory memory)? saveMemory;

  /// Se pasó a otro modo porque el anterior no daba imagen.
  final VoidCallback? onFallback;

  /// Ningún modo dio imagen, o ([dead]) mpv dejó de responder y solo reiniciar la
  /// app lo arregla.
  final void Function(String lastError, {required bool dead})? onExhausted;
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
  Duration? _paintedAt; // primera posición vista con la salida ya montada
  bool _titleLogged = false; // con el códec ya conocido
  bool _switching = false;
  bool _checking = false;
  bool _exhausted = false;
  bool _disposed = false;
  bool _userSwitched = false;
  int _noOutput = 0;
  bool _worked = false; // este título ya dio imagen en el modo actual
  int _retries = 0;
  int _watch = 0; // descarta lecturas pedidas para una vigilancia anterior
  String? _claimed; // último error del que se ocupa la sesión
  static const int _maxRetries = 2;

  bool get _auto => preference == 'auto' || _choice.reason != 'usuario';

  VideoDecoderMode get mode => _plan.current;

  static bool _appIsForeground() {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed;
  }

  static void _defaultLog(String line) => debugPrint(line);

  void start() {
    current = this;
    // vivos > 1: alguno anterior no soltó el decodificador.
    log('RENSI_DEC crear n=${port.number} vivos=${++_alive}');
    _subs
      ..add(port.opened.listen(_onOpened))
      ..add(port.tracksChanged.listen((_) => unawaited(_onTracks())))
      ..add(port.errors.listen(_onError));
    _clock.start();
    _pulseTimer = Timer.periodic(_pulseEvery, (_) => _pulse());
    _logMode();
  }

  static const _pulseEvery = Duration(seconds: 2);

  /// Latidos seguidos sin respuesta (6 s) para dar a mpv por bloqueado.
  static const _maxMissed = 3;
  Timer? _pulseTimer;
  bool _awaitingPulse = false;
  int _missed = 0;
  bool _recovering = false;
  int _recoveries = 0; // en este título

  /// Se cambió de modo por un bloqueo, no porque el equipo no pueda con el
  /// formato: vale para este título y para ninguno más.
  bool _fellBackBlocked = false;

  /// Vigila que mpv responda. Con el núcleo bloqueado no hay error ni fin de
  /// carga: sin esto el usuario se queda ante una pantalla negra para siempre.
  void _pulse() {
    if (_recovering || _exhausted) return;
    if (!_awaitingPulse) {
      _missed = 0;
      _awaitingPulse = true;
      port.property('pause').whenComplete(() => _awaitingPulse = false).ignore();
      return;
    }
    if (!isForeground()) {
      _missed = 0;
      return;
    }
    if (++_missed >= _maxMissed) unawaited(_recover());
  }

  Future<void> _recover() async {
    _recovering = true;
    _timer?.cancel();
    log(_line('bloqueado', extra: ' n=${port.number} vivos=$_alive'));
    unawaited(_logImages('bloqueo'));
    final clock = Stopwatch()..start();
    var ok = false;
    try {
      ok = await port
          .unblock()
          .timeout(const Duration(seconds: 6), onTimeout: () => false);
    } catch (e) {
      log('RENSI_DEC desbloqueo_fallido ${e.runtimeType}');
    }
    _recovering = false;
    _missed = 0;
    if (_disposed) return;
    log('RENSI_DEC desbloqueo n=${port.number} ok=$ok'
        ' ms=${clock.elapsedMilliseconds}');
    if (!ok) return giveUp();
    // La primera vez, el mismo modo; si se repite, el siguiente.
    if (++_recoveries > 1) return _fallBack('bloqueado');
    await _switch();
  }

  Future<void> _logImages(String when) async => log(
      'RENSI_DEC imagenes n=${port.number} momento=$when ${await port.heldImages()}');

  /// mpv no responde ni devolviéndole búferes: en este proceso no va a volver.
  bool get isDead => _dead;

  /// Aún comprueba si hay imagen, o está cambiando de modo.
  bool get isWatching => _switching || (_timer?.isActive ?? false);
  bool _dead = false;

  void giveUp() {
    _dead = true;
    _exhausted = true;
    _switching = false; // la orden en curso no va a terminar
    onExhausted?.call('', dead: true);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _pulseTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (identical(current, this)) current = null;
  }

  /// Cierra la sesión y suelta el decodificador. Después ya se puede cerrar el
  /// reproductor. No lanza y está acotado en el tiempo.
  Future<void> close() => _closed ??= _close();
  Future<void>? _closed;

  Future<void> _close() {
    final previous = _closing;
    dispose();
    return _closing = () async {
      final clock = Stopwatch()..start();
      var how = DecoderRelease.stuck;
      try {
        how = await port.release().timeout(const Duration(seconds: 5),
            onTimeout: () => DecoderRelease.stuck);
      } catch (e) {
        log('RENSI_DEC cierre_fallido n=${port.number} ${e.runtimeType}');
      }
      if (how == DecoderRelease.stuck) {
        _stuck++;
        unawaited(port.freed.then((_) {
          _stuck--;
          _alive--;
          log('RENSI_DEC liberado_tarde n=${port.number}');
        }));
      } else {
        _alive--;
      }
      log('RENSI_DEC cierre n=${port.number}'
          ' liberado=${how != DecoderRelease.stuck}'
          ' forzado=${how == DecoderRelease.forced}'
          ' vivos=$_alive ms=${clock.elapsedMilliseconds}');
      await previous;
    }();
  }

  DecoderFallbackPlan _newPlan(VideoDecoderMode m) =>
      DecoderFallbackPlan(m,
          skipCopy: facts?.isTelevision ?? false,
          skipSoftware: !mpvPaintsOnTexture(facts));

  DecoderChoice _choose() => chooseDecoder(
        facts: facts,
        preference: preference,
        codec: _codec,
        profile: _profile,
        learned: memory.modeFor(
            title: isLive() ? '' : titleKey(), codec: _codec),
        forTexture: true,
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
    _watch++;
    _clock.reset();
    _monitor.reset();
    _firstFrameLogged = false;
    _paintedAt = null;
    _noOutput = 0;
    _lastError = '';
    _timer?.cancel();
    _timer = Timer.periodic(sampleEvery, (_) => unawaited(_tick()));
  }

  void _onOpened(OpenedMedia media) {
    if (_disposed || media.uri == _uri) return;
    _uri = media.uri;
    _start = media.start ?? Duration.zero;
    _beginTitle();
  }

  /// El usuario pidió reintentar el título: se empieza de cero, por el modo que
  /// toca. Las reaperturas automáticas (el directo reabre cada 20 s) no pasan por
  /// aquí, así que tras agotar los modos no repiten la pasada.
  void restart() {
    if (!_disposed) _beginTitle();
  }

  void _beginTitle() {
    _exhausted = false;
    _worked = false;
    _retries = 0;
    _recoveries = 0;
    _fellBackBlocked = false;
    _claimed = null;
    _userSwitched = false;
    _titleLogged = false;
    _plan = _newPlan(mode);
    _restartWatch();
    unawaited(_chooseForTitle());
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
    if (_exhausted ||
        _plan.hasFallenBack ||
        _switching ||
        _choice.reason == 'cola') {
      return;
    }
    _choice = _choose();
    final changes = _choice.mode != mode;
    if (changes) _plan = _newPlan(_choice.mode);
    _logMode();
    if (changes) await _switch();
  }

  /// ¿Se está ocupando ya la sesión de [error]? Entonces no hay que enseñárselo al
  /// usuario ni reabrir por otro lado. Un error igual pero del audio no pasa por
  /// [DecoderPort.errors], así que no cuenta.
  bool absorbs(String error) =>
      !_disposed && !_exhausted && error == _claimed;

  void _onError(String error) {
    if (_disposed || _exhausted || !isVideoDecoderError(error)) return;
    _claimed = error;
    // Con el modo ya dado por bueno no hay vigilancia en marcha: se retoma.
    if (!(_timer?.isActive ?? false) && !_switching) {
      unawaited(_savePosition());
      _restartWatch();
    }
    _lastError = error;
    _monitor.noteDecoderError();
  }

  Future<void> _tick() async {
    if (_disposed || _switching || _checking) return;
    if (!isForeground()) {
      _monitor.interrupt(); // sin Surface no hay video que esperar
      return;
    }
    _checking = true;
    try {
      final watch = _watch;
      final s = await port.sample(_clock.elapsed);
      if (_disposed || _switching || watch != _watch) return;
      if (!_firstFrameLogged) await _logFirstFrame(s);
      if (_disposed || _switching || watch != _watch) return;
      switch (_monitor.add(s)) {
        case DecoderVerdict.pending:
          break;
        case DecoderVerdict.failed:
          await _onFailed();
        case DecoderVerdict.working:
          await _confirmWorking();
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> _onFailed() async {
    final reason = _lastError.isEmpty ? 'sin_imagen' : 'error_decodificador';
    // Se veía y dejó de verse (típico al recrearse la Surface): antes de bajar de
    // modo, reabrir en el mismo.
    if (_worked && _retries < _maxRetries) {
      _retries++;
      _worked = false;
      log(_line('reintento', motivo: reason));
      return _switch();
    }
    await _fallBack(reason);
  }

  /// Imagen de verdad: con salida montada y avanzando. El tamaño del vídeo no
  /// basta, mpv lo sabe segundos antes de tener dónde pintar.
  Future<void> _logFirstFrame(DecoderSample s) async {
    if (s.width <= 0 || s.height <= 0 || s.position <= Duration.zero) return;
    final watch = _watch;
    final ms = _clock.elapsedMilliseconds;
    final vo = await _property('current-vo');
    if (vo == 'null' || await _property('vo-configured') == 'no') {
      _paintedAt = null;
      return;
    }
    final from = _paintedAt ??= s.position;
    if (s.position <= from) return;
    final hwdec = await _property('hwdec-current');
    if (_disposed || _firstFrameLogged || watch != _watch) return;
    _firstFrameLogged = true;
    log(_line('primer_fotograma',
        extra: ' tam=${s.width}x${s.height} ms=$ms'
            ' vo_real=${vo.isEmpty ? '?' : vo}'
            ' hwdec_real=${hwdec.isEmpty ? '?' : hwdec}'));
  }

  /// El video avanza y tiene tamaño. Falta saber que además se pinta: con salida
  /// directa, un fotograma decodificado por software no llega a la pantalla.
  Future<void> _confirmWorking() async {
    final watch = _watch;
    // Suena, pero la Surface aún no está montada: en la TV tarda hasta 3 s.
    final noOutputYet = await _property('current-vo') == 'null';
    final softwareInDirect = !noOutputYet &&
        mode == VideoDecoderMode.direct &&
        await _property('hwdec-current') == 'no';
    final notPainted =
        noOutputYet || await _property('vo-configured') == 'no';
    if (_disposed || watch != _watch) return;
    if (softwareInDirect || notPainted) {
      if (++_noOutput < (noOutputYet ? 5 : 2)) {
        _monitor.reset(); // puede ser el instante en que se recrea la Surface
        return;
      }
      return _fallBack(softwareInDirect ? 'sin_hardware' : 'no_pinta');
    }
    _timer?.cancel();
    if (!_worked) unawaited(_logImages('estable'));
    _worked = true;
    if (_plan.hasFallenBack) {
      await _remember();
    } else if (memory.absolve(_codec)) {
      await _save();
    }
  }

  Future<void> _remember() async {
    final format = await _property('video-params/pixelformat');
    if (_disposed) return;
    if (!isLive() && !_fellBackBlocked) _sticky = mode;
    if (!_auto) return; // lo eligió el usuario: no hay "automático" que enseñar
    memory.learn(mode,
        title: isLive() ? '' : titleKey(),
        codec: _codec,
        codecWide: _userSwitched ||
            (!_fellBackBlocked && isCommonPixelFormat(_codec, format)),
        byUser: _userSwitched);
    log(_line('aprendido', extra: ' formato=${format.isEmpty ? '?' : format}'));
    await _save();
  }

  Future<void> _save() async {
    try {
      await saveMemory?.call(memory);
    } catch (e) {
      log('RENSI_DEC memoria_no_guardada ${e.runtimeType}');
    }
  }

  Future<void> _fallBack(String reason) async {
    final error = _lastError;
    final from = mode;
    if (_plan.next() == null) {
      _timer?.cancel();
      _exhausted = true;
      if (_monitor.audioWithoutVideo) {
        // Suena: taparlo con una pantalla de error sería peor.
        log(_line('solo_audio', motivo: reason));
        return;
      }
      log(_line('agotado', motivo: reason));
      onExhausted?.call(error, dead: false);
      return;
    }
    if (reason == 'bloqueado') _fellBackBlocked = true;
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
    try {
      await _savePosition();
      await _apply(mode);
      // Desde aquí los errores ya son del modo nuevo.
      _restartWatch();
      if (!_disposed) await port.reopen(_start);
    } catch (e) {
      log('RENSI_DEC cambio_fallido ${e.runtimeType}');
    } finally {
      _switching = false;
      if (_disposed) _timer?.cancel();
    }
  }

  /// Dónde retomar. Sin dato (aún cargando) se conserva el punto de partida.
  Future<void> _savePosition() async {
    final uri = _uri;
    // Si este título ya se vio, la última posición es suya; hace falta porque mpv
    // cierra el archivo al quedarse sin salida.
    final known = _worked ? port.lastPosition : Duration.zero;
    final s = await port.sample(_clock.elapsed);
    if (uri != _uri) return;
    final at = s.position > Duration.zero ? s.position : known;
    if (at > Duration.zero) _start = at;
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
      // media_kit lee la configuración en el siguiente fotograma, no aquí.
      : controller = VideoController(player, configuration: configuration);

  static int _created = 0;

  /// Número de reproductor desde que arrancó la app (para los registros).
  @override
  final int number = ++_created;
  void Function(String line) log = debugPrint;

  final Player player;
  final SwitchableVideoConfiguration configuration;
  final VideoController controller;
  final Future<void> Function(Duration start) _reopen;

  @override
  Stream<OpenedMedia> get opened => player.stream.playlist
      .where((p) => p.index >= 0 && p.index < p.medias.length)
      .map((p) => OpenedMedia(QuickOpen.original(p.medias[p.index].uri),
          p.medias[p.index].start));

  @override
  Stream<void> get tracksChanged => player.stream.tracks;

  @override
  Stream<String> get errors =>
      player.stream.log
      // mpv marca como 'fatal' que no haya podido montar la salida de video.
      .where((l) =>
          (l.level == 'error' || l.level == 'fatal') && l.prefix != 'ad')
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
  Future<String> property(String name) => MpvProperties.read(player, name);

  @override
  Duration get lastPosition => player.state.position;

  Future<double> _number(String name) async =>
      double.tryParse(await property(name)) ?? 0;

  // Se lee de mpv y no de player.state: al pasar de episodio dentro de la lista,
  // media_kit conserva el tamaño y la posición del anterior.
  @override
  Future<DecoderSample> sample(Duration at) async {
    final s = player.state;
    final loaded = int.tryParse(await property('playlist-playing-pos')) ==
        s.playlist.index;
    Future<double> read(String name) async => loaded ? await _number(name) : 0;
    return DecoderSample(
      at: at,
      position: Duration(milliseconds: (await read('time-pos') * 1000).round()),
      playing: s.playing,
      hasVideoTrack:
          loaded && s.track.video.id != 'no' && _videoTracks.isNotEmpty,
      width: (await read('video-params/w')).round(),
      height: (await read('video-params/h')).round(),
      bufferedSecs: await read('demuxer-cache-duration'),
      idle: await property('idle-active') == 'yes',
    );
  }

  @override
  Future<void> applyMode(VideoDecoderMode mode) async {
    configuration.mode = mode;
    if (_android == null) await controller.platform.future;
    await _set('vid', 'no');
    await _set('hwdec', configuration.effectiveHwdec);
    await _fitSurface();
    await _mountOutput(selectTrack: false);
    await _set('vid', 'auto');
  }

  static const _timeout = Duration(seconds: 5);

  /// Única salida de las órdenes que montan la imagen. Se mira aquí, y no solo al
  /// empezar, porque se puede salir a mitad: una orden que llegara después de
  /// [release] volvería a crear el decodificador recién soltado.
  Future<void> _set(String name, String value) async {
    if (_released) return;
    await write(name, value).timeout(_timeout, onTimeout: () {});
  }

  @visibleForTesting
  Future<void> write(String name, String value) =>
      MpvProperties.write(player, name, value);

  // AndroidVideoController no se exporta: se usa como dynamic.
  dynamic _android;

  /// Se queda con el montaje de la Surface, que media_kit hace con llamadas
  /// síncronas a mpv (ver [MpvProperties]).
  ///
  /// False si mpv no llegó a arrancar: pasa cuando un reproductor anterior se quedó
  /// bloqueado dentro del decodificador.
  Future<bool> takeOverSurface() async {
    final dynamic android;
    try {
      android = await controller.platform.future.timeout(_timeout);
    } catch (e) {
      log('RENSI_DEC superficie_fallida n=$number ${e.runtimeType}');
      return e is! TimeoutException;
    }
    attachSurface(android);
    await mountEarly();
    return true;
  }

  @visibleForTesting
  void attachSurface(dynamic android) {
    // ignore: avoid_dynamic_calls
    android.wid.removeListener(android.widListener);
    // ignore: avoid_dynamic_calls
    android.wid.addListener(_onSurfaceChanged);
    _android = android;
    // ignore: avoid_dynamic_calls
    if (android.wid.value != null) _onSurfaceChanged();
    // El tamaño de la Surface también lo lleva esta clase (ver [mountEarly]).
    // ignore: avoid_dynamic_calls
    unawaited(android.videoParamsSubscription?.cancel() as Future<void>?);
    _params = player.stream.videoParams.listen((p) {
      final (w, h) =
          (p.rotate ?? 0) % 180 == 0 ? (p.dw, p.dh) : (p.dh, p.dw);
      final size = Size((w ?? 0).toDouble(), (h ?? 0).toDouble());
      if (size.isEmpty || size == _video) return;
      _video = size;
      unawaited(_fitSurface());
    });
  }

  StreamSubscription<VideoParams>? _params;
  Size? _video; // null hasta que mpv sabe el tamaño
  Size? _surface;

  /// Monta la salida directa ANTES de abrir el título, con un tamaño cualquiera.
  ///
  /// media_kit espera a saber el tamaño del vídeo, y poner entonces la salida
  /// obliga a mpv a volver a empezar en la posición actual: otra conexión con el
  /// proveedor, varios segundos. MediaCodec impone su propio tamaño a los búferes,
  /// así que aquí el de la Surface da igual; `vo=gpu` sí dibuja a su medida.
  Future<void> mountEarly() async {
    final dynamic android = _android;
    if (android == null || configuration.mode != VideoDecoderMode.direct) return;
    final mounted = Completer<void>();
    void check() {
      if (_wid != '0' && !mounted.isCompleted) mounted.complete();
    }

    // ignore: avoid_dynamic_calls
    android.wid.addListener(check);
    try {
      await _resizeSurface(const Size(1920, 1080));
      check();
      await mounted.future.timeout(const Duration(seconds: 2));
      // Las órdenes de montaje ya están en la cola de este cerrojo.
      // ignore: avoid_dynamic_calls
      await android.lock.synchronized(() async {}).timeout(_timeout);
    } catch (e) {
      // Se montará al saber el tamaño, como hace media_kit.
      _surface = null;
      log('RENSI_DEC superficie_tarde n=$number ${e.runtimeType}');
    } finally {
      // ignore: avoid_dynamic_calls
      android.wid.removeListener(check);
    }
  }

  Future<void> _resizeSurface(Size size) async {
    _surface = size;
    await resizeSurface(
        await (player.platform as NativePlayer).handle, size);
  }

  @visibleForTesting
  Future<void> resizeSurface(int handle, Size size) =>
      const MethodChannel('com.alexmercerind/media_kit_video')
          .invokeMethod('VideoOutputManager.SetSurfaceSize', {
        'handle': '$handle',
        'width': '${size.width.toInt()}',
        'height': '${size.height.toInt()}',
      });

  /// Ajusta lo que ve Flutter al tamaño del vídeo y, si hace falta, la Surface.
  Future<void> _fitSurface() async {
    final dynamic android = _android;
    final video = _video;
    if (android == null || video == null) return;
    // ignore: avoid_dynamic_calls
    await android.lock.synchronized(() async {
      if (_released) return;
      if (_surface != video &&
          (_surface == null || configuration.mode != VideoDecoderMode.direct)) {
        await _resizeSurface(video);
      }
      _showVideoSize();
      // ignore: avoid_dynamic_calls
      final first = android.waitUntilFirstFrameRenderedCompleter as Completer;
      if (!first.isCompleted) first.complete();
    });
  }

  void _showVideoSize() {
    final video = _video;
    if (video == null) return;
    // ignore: avoid_dynamic_calls
    _android.rect.value = Offset.zero & video;
  }

  void _onSurfaceChanged() {
    // Al recrearse, la Surface anuncia su tamaño, que no tiene por qué ser el del
    // vídeo.
    _showVideoSize();
    log('RENSI_DEC superficie n=$number montada=${_wid != '0'}');
    unawaited(_mountOutput(selectTrack: true));
  }

  // ignore: avoid_dynamic_calls
  String get _wid => (_android?.wid.value as int?)?.toString() ?? '0';

  /// Lo mismo que `AndroidVideoController.widListener`, sin bloquear: con wid=0
  /// el vo tiene que ser null, y android-surface-size va antes que vo.
  ///
  /// Y sin su `seek` final: vaciaba el decodificador a los pocos milisegundos de
  /// crearlo, y MediaCodec a veces no volvía a entregar búferes de entrada. mpv
  /// los espera sin límite, así que el reproductor quedaba colgado en negro. No
  /// hace falta: al reactivar la pista mpv ya retoma en la posición actual.
  Future<void> _mountOutput({required bool selectTrack}) async {
    final dynamic android = _android;
    if (android == null) return;
    // ignore: avoid_dynamic_calls
    await android.lock.synchronized(() async {
      if (_released) return;
      final wid = _wid;
      // ignore: avoid_dynamic_calls
      final rect = android.rect.value as Rect?;
      final size = '${rect?.width.toInt() ?? 1}x${rect?.height.toInt() ?? 1}';
      await _set('vo', 'null');
      await _set('android-surface-size', size);
      await _set('wid', wid);
      await _set('vo', wid == '0' ? 'null' : configuration.vo!);
      if (selectTrack && configuration.mode == VideoDecoderMode.direct) {
        await _set('vid', wid == '0' ? 'no' : 'auto');
      }
    });
  }

  bool _released = false;

  /// Devuelve al decodificador las imágenes que retiene Flutter hasta que
  /// [answer] llegue. Es la única forma conocida de que mpv vuelva en sí: quitarle
  /// la Surface lo empeora, porque el decodificador no da error, reintenta sin fin
  /// y mpv espera con él.
  Future<bool> _rescue(Future<void> answer, Duration limit) async {
    final clock = Stopwatch()..start();
    var first = true;
    while (clock.elapsed < limit) {
      final held = await freeImages();
      if (first) log('RENSI_DEC imagenes n=$number momento=rescate $held');
      first = false;
      if (await _finishes(answer, const Duration(milliseconds: 250))) return true;
    }
    return false;
  }

  @override
  Future<String> heldImages() => VideoDecoderService.videoImages();

  @visibleForTesting
  Future<String> freeImages() => VideoDecoderService.videoImages(free: true);

  final _freed = Completer<void>();
  @override
  Future<void> get freed => _freed.future;

  static Future<bool> _finishes(Future<void> work, Duration limit) => work
      .then((_) => true)
      .timeout(limit, onTimeout: () => false)
      .catchError((_) => false);

  @override
  Future<DecoderRelease> release() async {
    if (_released) return DecoderRelease.clean;
    _released = true;
    unawaited(_params?.cancel());
    final done = () async {
      await write('vid', 'no');
      // Si algo reactivara la pista mientras se cierra, que no pida el hardware.
      await write('hwdec', 'no');
      await write('vo', 'null');
      await write('wid', '0');
      _freed.complete();
    }();
    if (await _finishes(done, const Duration(milliseconds: 1500))) {
      return DecoderRelease.clean;
    }
    return await _rescue(done, const Duration(milliseconds: 2500))
        ? DecoderRelease.forced
        : DecoderRelease.stuck;
  }

  @override
  Future<bool> unblock() =>
      _rescue(MpvProperties.read(player, 'pause'), const Duration(seconds: 4));

  @override
  Future<void> reopen(Duration start) => _reopen(start);
}

/// Reproductor de pruebas para recorrer la sesión dentro de PlayerWidget en una
/// máquina que no es Android.
@visibleForTesting
MediaKitDecoderPort Function(
    Player player, Future<void> Function(Duration start) reopen)? debugDecoderPort;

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
  required void Function(String lastError, {required bool dead}) onExhausted,
}) async {
  final debugPort = debugDecoderPort;
  if (debugPort == null && (kIsWeb || !Platform.isAndroid)) return null;
  // Sin respuesta del canal se sigue sabiendo si es una TV, que es lo que decide.
  final facts = await VideoDecoderService.deviceFacts() ??
      DeviceVideoFacts(isTelevision: isTelevision);
  var memory = <String, String>{};
  try {
    // Sin saber qué equipo es, ni se usa lo aprendido ni se pisa.
    if (facts.isKnown) {
      memory = await UserPreferences.getVideoDecoderMemory(facts.fingerprint)
          .timeout(const Duration(seconds: 2));
    }
  } catch (_) {}
  final port = debugPort?.call(player, reopen) ??
      MediaKitDecoderPort(
          player, SwitchableVideoConfiguration(VideoDecoderMode.copy), reopen);
  final session = VideoDecoderSession(
    port: port,
    facts: facts,
    preference: preference,
    memory: DecoderMemory(memory),
    saveMemory: facts.isKnown
        ? (m) =>
            UserPreferences.setVideoDecoderMemory(facts.fingerprint, m.entries)
        : null,
    titleKey: titleKey,
    isLive: isLive,
    onFallback: onFallback,
    onExhausted: onExhausted,
  );
  port.configuration.mode = session.mode;
  await VideoDecoderSession.previousReleased();
  final alive = debugPort != null || await port.takeOverSurface();
  session.start();
  if (!alive) session.giveUp();
  return (session, port.controller);
}
