import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

import 'audio_plan.dart';
import 'cinema_device.dart';
import 'engine_features.dart';

/// Lleva los ajustes de sonido al reproductor: envolvente, modo noche, diálogos
/// y el retraso de cada equipo. Con todo de fábrica no escribe nada en mpv.
class CinemaAudio {
  CinemaAudio(this.player,
      {this.onSurroundFailed,
      this.onDialogueFailed,
      this.reopenLive,
      this.isRecording});

  final Player player;

  /// El envolvente no sonó y se ha vuelto a estéreo.
  final VoidCallback? onSurroundFailed;

  /// El filtro de los diálogos no arrancó y se ha quitado.
  final VoidCallback? onDialogueFailed;

  /// Solo en directo: reabre el canal. Quitar y poner la pista lo dejaría mudo
  /// todo lo que haya adelantado, y luego con la imagen parada otro tanto.
  final VoidCallback? reopenLive;

  /// Se está grabando el canal: reabrirlo partiría la grabación.
  final bool Function()? isRecording;

  bool get _live => reopenLive != null;

  /// Cuánto se achaca un silencio al cambio de pista EN CALIENTE que acaba de
  /// hacer el usuario, y no al equipo: mpv calla lo que tenía adelantado (hasta
  /// un minuto) porque de la pista que no estaba puesta no guardó nada.
  static const userGrace = Duration(seconds: 90);
  Timer? _graceTimer;

  /// El usuario acaba de cambiar de pista en un canal SIN reabrirlo (grabando
  /// no se puede). Si «no suena» dentro de [userGrace], no es el equipo: ni se
  /// pasa a estéreo ni se apunta como fallido. Con el canal reabierto, o al
  /// volver de «Sin audio», no se llama: ahí un silencio sí es un fallo.
  void userSwitchedTrackHot() {
    if (!_live || _disposed) return;
    _graceTimer?.cancel();
    _graceTimer = Timer(userGrace, () => _graceTimer = null);
    _startWatch();
  }

  /// Retraso del equipo que suena, en ms.
  final ValueNotifier<int> delayMs = ValueNotifier(0);
  final ValueNotifier<bool> night = ValueNotifier(false);
  final ValueNotifier<int> dialogue = ValueNotifier(0);

  final Map<String, String> _applied = Map.of(AudioPlan.factory);
  int _appliedDelay = 0;
  AudioPlan _plan = AudioPlan.stereo;
  bool _nightEffect = false;
  bool _disposed = false;
  Timer? _watchTimer;
  Timer? _filterTimer;
  bool _filterBroken = false;

  /// Equipos que han callado con este reproductor abierto.
  final Set<String> _silent = {};
  List<StreamSubscription<dynamic>> _subs = const [];
  (String?, String) _playing = (null, '');
  Future<void> _turn = Future.value();

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Antes de abrir el primer título.
  Future<void> prepare() async {
    CinemaDevice.output.addListener(_onOutput);
    _subs = [
      player.stream.playlist.listen((_) => _onTitle()),
      player.stream.track.listen((_) => _onTitle()),
    ];
    await refresh(reload: false);
  }

  /// Otro título u otra pista pueden no sonar aunque la anterior sí.
  void _onTitle() {
    final list = player.state.playlist;
    final now = (
      list.medias.elementAtOrNull(list.index)?.uri,
      player.state.track.audio.id,
    );
    if (now == _playing) return;
    _playing = now;
    _startWatch();
  }

  void _onOutput() => unawaited(refresh());

  /// Vuelve a leer los ajustes y aplica lo que haya cambiado. Con [reload], se
  /// reabre la pista de sonido si el cambio solo se lee al abrirla.
  Future<void> refresh({bool reload = true}) => _turn =
      _turn.then((_) => _refresh(reload)).catchError((Object e) {
        debugPrint('RENSI_CINE sonido sin aplicar: ${e.runtimeType}');
      });

  Future<void> _refresh(bool reload) async {
    if (_disposed) return;
    final output = CinemaDevice.output.value;
    night.value = await audioNightPref.read();
    dialogue.value = await audioDialoguePref.read();
    delayMs.value = await audioDelayPref.of(output.id).read();
    if (_disposed) return;
    await _writeDelay();
    if (!_android) return;
    final surround = await audioPassthroughPref.read();
    final failed =
        _silent.contains(output.id) ||
        (await audioSurroundFailedPref.read()).contains(output.id);
    AudioPlan plan({required int session}) => planAudio(
          surround: surround,
          output: output,
          canPassthrough: surround == 'passthrough' &&
              EngineFeatures.current.passthrough,
          night: night.value,
          dialogue: dialogue.value,
          session: session,
          failed: failed,
          canFilter: EngineFeatures.current.equalizer && !_filterBroken,
        );
    // Una sesión propia solo hace falta para el modo noche.
    var next = plan(
        session: night.value ? await CinemaDevice.audioSession() : 0);
    if (next.nightEffect != _nightEffect) {
      final ok = await CinemaDevice.nightEffect(next.nightEffect);
      if (next.nightEffect && !ok) next = plan(session: 0);
      _nightEffect = next.nightEffect;
    }
    if (_disposed) return;
    await _apply(next, reload: reload);
  }

  Future<void> _apply(AudioPlan plan, {required bool reload}) async {
    _plan = plan;
    final changed = <String>[];
    // `ao` va el último del mapa: al cambiarlo mpv lee los demás.
    final order = [
      ...plan.properties.keys.where((k) => k != 'ao'),
      'ao',
    ];
    for (final name in order) {
      final value = plan.properties[name]!;
      if (_applied[name] == value) continue;
      await MpvProperties.write(player, name, value);
      _applied[name] = value;
      changed.add(name);
    }
    if (changed.isEmpty) return;
    debugPrint('RENSI_CINE sonido salida=${CinemaDevice.output.value.kind}'
        ' ao=${plan.ao} canales=${plan.properties['audio-channels']}'
        ' directo=${plan.properties['audio-spdif']}'
        ' noche=${plan.nightEffect ? 'efecto' : plan.properties['ad-lavc-ac3drc']}');
    const onlyAtOpen = {
      'ad-lavc-ac3drc',
      'audio-swresample-o',
      'audio-normalize-downmix',
      'audio-spdif',
      // Solo al abrirla se sabe si el filtro arranca.
      'af',
    };
    if (reload && changed.any(onlyAtOpen.contains)) await _reopenTrack();
    _startWatch();
  }

  /// mpv apaga la pista (`aid` = no) si no consigue que suene.
  bool get _wantsSound =>
      player.state.track.audio.id != 'no' &&
      player.state.tracks.audio.any((t) => t.id != 'auto' && t.id != 'no');

  /// mpv solo mira estas opciones al abrir la pista.
  Future<void> _reopenTrack({bool evenPaused = false}) async {
    final s = player.state;
    if (!evenPaused && (!s.playing || s.position <= Duration.zero)) return;
    if (reopenLive case final reopen?) {
      // En un canal nunca se quita y pone la pista (lo deja mudo y con la imagen
      // parada). Grabando tampoco se reabre: el ajuste entra en la siguiente
      // apertura.
      if (isRecording?.call() ?? false) {
        debugPrint('RENSI_CINE sonido reapertura=aplazada motivo=grabando');
        return;
      }
      return reopen();
    }
    var id = await MpvProperties.read(player, 'aid');
    if (_disposed) return;
    if (int.tryParse(id) == null) {
      if (id.isEmpty || !_wantsSound) return;
      id = s.track.audio.id;
    }
    await MpvProperties.write(player, 'aid', 'no');
    await MpvProperties.write(player, 'aid', id);
  }

  void _startWatch() {
    _watchFilter();
    _watchTimer?.cancel();
    if (!_plan.needsWatch || _disposed) return;
    var watch = AudioWatch();
    var asking = false, tick = 0;
    _watchTimer = Timer.periodic(const Duration(seconds: 2), (t) async {
      final s = player.state;
      if (asking || !s.playing || s.buffering || s.position <= Duration.zero) {
        return;
      }
      if (watch.done) {
        // Ya sonó: basta con mirar cada 10 s. Cerca del final no: muchas pistas
        // de sonido acaban antes que la imagen.
        if (++tick % 5 != 0) return;
        if (s.duration > Duration.zero && s.position > s.duration * .9) return;
      }
      asking = true;
      try {
        final ao = await MpvProperties.read(player, 'current-ao');
        final track = await MpvProperties.read(player, 'aid');
        final pts = await MpvProperties.read(player, 'audio-pts');
        if (_disposed || !t.isActive || !player.state.playing) return;
        final silent = watch.beat(
            currentAo: ao,
            audioTrack: track == 'no' && _wantsSound ? 'auto' : track,
            audioPts: double.tryParse(pts));
        if (silent && _graceTimer != null) {
          debugPrint('RENSI_CINE sonido calla motivo=cambio_de_pista');
          watch = AudioWatch();
          return;
        }
        if (silent) {
          t.cancel();
          await surroundFailed(remember: !watch.done);
        }
      } finally {
        asking = false;
      }
    });
  }

  /// Si el filtro no arranca, mpv deja el vídeo sin sonido y no lo cuenta. Se
  /// mira al abrir cada pista, dos veces por segundo, y se quita enseguida.
  void _watchFilter() {
    _filterTimer?.cancel();
    if (_disposed || _plan.properties['af']!.isEmpty) return;
    var bad = 0, asking = false;
    _filterTimer = Timer.periodic(const Duration(milliseconds: 500), (t) async {
      if (asking || !_wantsSound || player.state.buffering) return;
      asking = true;
      try {
        final track = await MpvProperties.read(player, 'aid');
        final ao = await MpvProperties.read(player, 'current-ao');
        if (_disposed || !t.isActive) return;
        if (int.tryParse(track) != null) {
          bad = 0;
          if (ao.isNotEmpty) t.cancel(); // abierta y con salida
        } else if (track == 'no' && ++bad >= 2) {
          t.cancel();
          await _filterFailed();
        }
      } finally {
        asking = false;
      }
    });
  }

  /// Verdadero si [error] es que el filtro no arrancó: ya se está arreglando.
  bool absorbs(String error) {
    if (!error.contains('Audio filter initialized failed') ||
        _plan.properties['af']!.isEmpty) {
      return false;
    }
    unawaited(_filterFailed());
    return true;
  }

  Future<void> _filterFailed() async {
    if (_filterBroken || _disposed) return;
    _filterTimer?.cancel();
    debugPrint('RENSI_CINE sonido filtro=quitado motivo=no_arranca');
    _filterBroken = true;
    await refresh(reload: false);
    if (_disposed) return;
    final list = player.state.playlist;
    if (_wantsSound || list.medias.isEmpty) {
      await _reopenTrack(evenPaused: true);
    } else if (player.state.track.audio.id != 'no') {
      // Una radio no tiene imagen que siga: mpv ya ha cerrado el archivo.
      await player.open(list, play: true);
    }
    onDialogueFailed?.call();
  }

  /// No suena: estéreo ya, y con este equipo no se vuelve a intentar mientras el
  /// reproductor siga abierto. Con [remember], hasta que el usuario toque el
  /// ajuste: si antes sí sonaba, el equipo vale y el problema es del vídeo.
  @visibleForTesting
  Future<void> surroundFailed({bool remember = true}) async {
    final id = CinemaDevice.output.value.id;
    debugPrint('RENSI_CINE sonido vuelve=estereo motivo=no_suena');
    _silent.add(id);
    if (remember) {
      final known = await audioSurroundFailedPref.read();
      if (!known.contains(id)) {
        await audioSurroundFailedPref.write([...known, id]);
      }
    }
    if (_disposed) return;
    await refresh(reload: false);
    await _reopenTrack(evenPaused: true);
    onSurroundFailed?.call();
  }

  Future<void> setDelay(int ms) async {
    final key = audioDelayPref.of(CinemaDevice.output.value.id);
    delayMs.value = key.coerce(ms)!;
    await _writeDelay();
    await key.write(delayMs.value);
  }

  Future<void> _writeDelay() async {
    if (delayMs.value == _appliedDelay) return;
    _appliedDelay = delayMs.value;
    await MpvProperties.write(
        player, 'audio-delay', (delayMs.value / 1000).toStringAsFixed(3));
  }

  Future<void> setNight(bool on) async {
    night.value = on;
    await audioNightPref.write(on);
    await refresh();
  }

  Future<void> setDialogue(int level) async {
    dialogue.value = level;
    await audioDialoguePref.write(level);
    await refresh();
  }

  void dispose() {
    _disposed = true;
    _watchTimer?.cancel();
    _filterTimer?.cancel();
    _graceTimer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    CinemaDevice.output.removeListener(_onOutput);
    if (_nightEffect) unawaited(CinemaDevice.nightEffect(false));
  }
}
