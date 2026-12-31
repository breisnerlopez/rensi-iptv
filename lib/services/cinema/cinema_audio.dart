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
  CinemaAudio(this.player, {this.onSurroundFailed});

  final Player player;

  /// El envolvente no sonó y se ha vuelto a estéreo.
  final VoidCallback? onSurroundFailed;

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
  Future<void> _turn = Future.value();

  static bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Antes de abrir el primer título.
  Future<void> prepare() async {
    CinemaDevice.output.addListener(_onOutput);
    await refresh(reload: false);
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
    };
    if (reload && changed.any(onlyAtOpen.contains)) await _reopenTrack();
    _startWatch();
  }

  /// mpv solo mira estas opciones al abrir la pista.
  Future<void> _reopenTrack() async {
    if (!player.state.playing || player.state.position <= Duration.zero) return;
    final id = await MpvProperties.read(player, 'aid');
    if (_disposed || int.tryParse(id) == null) return;
    await MpvProperties.write(player, 'aid', 'no');
    await MpvProperties.write(player, 'aid', id);
  }

  void _startWatch() {
    _watchTimer?.cancel();
    if (!_plan.needsWatch) return;
    final watch = AudioWatch();
    var asking = false;
    _watchTimer = Timer.periodic(const Duration(seconds: 2), (t) async {
      final s = player.state;
      if (asking || !s.playing || s.buffering || s.position <= Duration.zero) {
        return;
      }
      asking = true;
      try {
        final ao = await MpvProperties.read(player, 'current-ao');
        final track = await MpvProperties.read(player, 'aid');
        final pts = await MpvProperties.read(player, 'audio-pts');
        if (_disposed || !t.isActive || !player.state.playing) return;
        if (watch.beat(
            currentAo: ao,
            audioTrack: track,
            audioPts: double.tryParse(pts))) {
          t.cancel();
          await surroundFailed();
        } else if (watch.done) {
          debugPrint('RENSI_CINE sonido bien ao=$ao');
          t.cancel();
        }
      } finally {
        asking = false;
      }
    });
  }

  /// No suena: estéreo ya, y con este equipo no se vuelve a intentar hasta que
  /// el usuario toque el ajuste.
  @visibleForTesting
  Future<void> surroundFailed() async {
    final id = CinemaDevice.output.value.id;
    debugPrint('RENSI_CINE sonido vuelve=estereo motivo=no_suena');
    final known = await audioSurroundFailedPref.read();
    if (!known.contains(id)) {
      await audioSurroundFailedPref.write([...known, id]);
    }
    if (_disposed) return;
    await refresh();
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
    CinemaDevice.output.removeListener(_onOutput);
    if (_nightEffect) unawaited(CinemaDevice.nightEffect(false));
  }
}
