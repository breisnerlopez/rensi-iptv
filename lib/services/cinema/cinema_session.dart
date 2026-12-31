import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_choice.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_delays.dart';

import 'cinema_audio.dart';
import 'cinema_device.dart';
import 'engine_features.dart';
import 'frame_rate.dart';

/// Todo lo de «cine en casa» de un reproductor abierto. Lo crea `PlayerWidget`;
/// los paneles lo encuentran en [current].
class CinemaSession {
  CinemaSession(
    this.player, {
    required bool isLive,
    required String Function() titleKey,
    VoidCallback? onSurroundFailed,
  })  : _titleKey = titleKey,
        audio = CinemaAudio(player, onSurroundFailed: onSurroundFailed),
        _frameRate = FrameRateMatcher(player, isLive: isLive),
        _isLive = isLive {
    current = this;
    _subs = [
      player.stream.track.listen((t) => _showImages(t.subtitle)),
      EventBus()
          .on<dynamic>('player_content_item')
          .listen((_) => unawaited(_loadSubtitleDelay())),
    ];
  }

  static CinemaSession? current;

  final Player player;
  final CinemaAudio audio;
  final FrameRateMatcher _frameRate;
  final bool _isLive;
  final String Function() _titleKey;
  late final List<StreamSubscription<dynamic>> _subs;

  /// Retraso de los subtítulos del título, en ms.
  final ValueNotifier<int> subtitleDelayMs = ValueNotifier(0);
  int _appliedSubtitleDelay = 0;
  bool _imagesOn = false;
  bool _disposed = false;

  /// Carpetas junto al vídeo donde también se buscan subtítulos.
  static const subtitleFolders = 'Subs:subs:Subtitles:subtitles:Subtítulos';

  /// Antes de abrir el primer título. Nunca lanza ni tarda más de 3 s.
  Future<void> prepare() async {
    try {
      await _prepare().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('RENSI_CINE sin preparar: ${e.runtimeType}');
    }
  }

  Future<void> _prepare() async {
    await CinemaDevice.load();
    await FrameRateMatcher.modeFor(isLive: _isLive);
    // Solo vale para archivos del aparato: mpv no lista carpetas de la red.
    await MpvProperties.write(player, 'sub-auto', 'fuzzy');
    await MpvProperties.write(player, 'sub-file-paths', subtitleFolders);
    await audio.prepare();
    await _loadSubtitleDelay();
  }

  // --- Subtítulos -------------------------------------------------------------

  /// La pista que toca encender sola en el título que se acaba de abrir.
  Future<SubtitleTrack> initialSubtitle(List<SubtitleTrack> tracks,
          {bool Function(SubtitleTrack)? canShow}) async =>
      chooseSubtitle(
        tracks: tracks,
        preferred: await UserPreferences.getSubtitleTrack(),
        second: await subtitleSecondPref.read(),
        forced: await subtitleForcedPref.read(),
        audioLanguage: _audioLanguage(),
        flags: SubtitleFlags.parse(
            await MpvProperties.read(player, 'track-list')
                .timeout(const Duration(seconds: 2), onTimeout: () => '')),
        canShow: (t) =>
            EngineFeatures.current.canShowSubtitle(t.codec) &&
            (canShow?.call(t) ?? true),
      );

  /// Con «Automático» suena la primera pista, que es la del idioma por defecto.
  String? _audioLanguage() {
    final s = player.state;
    if (s.track.audio.id != 'auto') return s.track.audio.language;
    return s.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .firstOrNull
        ?.language;
  }

  /// media_kit apaga los subtítulos de mpv porque los de texto los pinta Flutter.
  /// Los de imagen solo puede pintarlos mpv: sin esto, elegirlos no enseña nada.
  void _showImages(SubtitleTrack t) {
    final on = isImageSubtitleCodec(t.codec);
    if (on == _imagesOn || _disposed) return;
    _imagesOn = on;
    unawaited(
        MpvProperties.write(player, 'sub-visibility', on ? 'yes' : 'no'));
  }

  Future<void> _loadSubtitleDelay() async {
    if (_isLive) return;
    subtitleDelayMs.value = await SubtitleDelays.of(_titleKey());
    await _writeSubtitleDelay();
  }

  Future<void> setSubtitleDelay(int ms) async {
    subtitleDelayMs.value = ms.clamp(-5000, 5000);
    await _writeSubtitleDelay();
    if (!_isLive) await SubtitleDelays.save(_titleKey(), subtitleDelayMs.value);
  }

  Future<void> _writeSubtitleDelay() async {
    final ms = subtitleDelayMs.value;
    if (_disposed || ms == _appliedSubtitleDelay) return;
    _appliedSubtitleDelay = ms;
    await MpvProperties.write(
        player, 'sub-delay', (ms / 1000).toStringAsFixed(3));
  }

  void dispose() {
    _disposed = true;
    if (identical(current, this)) current = null;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    audio.dispose();
    _frameRate.dispose();
  }
}
