import 'dart:math' as math;

import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_gestures.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_player_layer.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/player-buttons/back_button_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_channel_selector_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_favorite_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_info_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_next_episode_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/sleep_timer_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_settings_widget.dart';
import 'package:rensi_iptv/widgets/player-buttons/video_title_widget.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

class VideoWidget extends StatefulWidget {
  final VideoController controller;
  final SubtitleViewConfiguration subtitleViewConfiguration;

  const VideoWidget({
    super.key,
    required this.controller,
    required this.subtitleViewConfiguration,
    this.resumeOnReturn = true,
  });

  /// Falso cuando quien lo coloca ya reanuda al volver a la app: aquí se haría
  /// antes de saber si hay que pedir el PIN.
  final bool resumeOnReturn;

  @override
  State<VideoWidget> createState() => _VideoWidgetState();
}

class _VideoWidgetState extends State<VideoWidget> {
  bool _brightnessGesture = false;
  bool _volumeGesture = false;
  bool _seekGesture = false;
  bool _speedUpOnLongPress = true;
  bool _seekOnDoubleTap = true;
  TouchGestureSettings _gestures = const TouchGestureSettings();
  bool _isLoading = true;
  // Screen-fit, kept in sync with the reactive PlayerState.videoFit notifier so
  // the video rebuilds when the user changes it from the "screen fit" control.
  BoxFit _fit = PlayerState.videoFit.value;

  @override
  void initState() {
    super.initState();
    PlayerState.videoFit.addListener(_onFitChanged);
    _loadSettings();
  }

  @override
  void dispose() {
    PlayerState.videoFit.removeListener(_onFitChanged);
    super.dispose();
  }

  void _onFitChanged() {
    if (mounted) setState(() => _fit = PlayerState.videoFit.value);
  }

  Future<void> _loadSettings() async {
    final brightnessGesture = await UserPreferences.getBrightnessGesture();
    final volumeGesture = await UserPreferences.getVolumeGesture();
    final seekGesture = await UserPreferences.getSeekGesture();
    final speedUpOnLongPress = await UserPreferences.getSpeedUpOnLongPress();
    final seekOnDoubleTap = await UserPreferences.getSeekOnDoubleTap();
    final step = await UserPreferences.getSeekStepSeconds();
    final fit = await UserPreferences.getVideoFit();
    // Publish to the shared notifier so the settings control and the video agree.
    PlayerState.videoFit.value = PlayerState.videoFitFromString(fit);
    if (mounted) {
      setState(() {
        _brightnessGesture = brightnessGesture;
        _volumeGesture = volumeGesture;
        _seekGesture = seekGesture;
        _speedUpOnLongPress = speedUpOnLongPress;
        _seekOnDoubleTap = seekOnDoubleTap;
        _gestures = TouchGestureSettings(
          brightness: brightnessGesture,
          volume: volumeGesture,
          seek: seekGesture,
          doubleTap: seekOnDoubleTap,
          speedOnHold: speedUpOnLongPress,
          step: Duration(seconds: step),
        );
        _fit = PlayerState.videoFit.value;
        _isLoading = false;
      });
    }
  }

  /// Con las barras a la vista, el subtítulo sube por encima de ellas.
  void _liftSubtitles(VideoState state, bool shown) {
    final base = widget.subtitleViewConfiguration.padding;
    state.setSubtitleViewPadding(shown
        ? base.copyWith(
            bottom: math.max(
                base.bottom, 112 + MediaQuery.paddingOf(context).bottom))
        : base);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    // Keep the on-video controls clear of the status bar / gesture-nav area
    // when playing inline (non-fullscreen) on a phone.
    final insets = MediaQuery.of(context).padding;

    // Live has no real timeline — hide the seek bar so it doesn't animate
    // constantly (and waste battery redrawing) when controls are shown.
    final isLive =
        PlayerState.currentContent?.contentType == ContentType.liveStream;

    // Teléfono y tableta: capa táctil propia. La TV sigue con lo de siempre.
    final platform = Theme.of(context).platform;
    if ((platform == TargetPlatform.android ||
            platform == TargetPlatform.iOS) &&
        !ResponsiveHelper.isTenFoot(context)) {
      return ColoredBox(
        color: RensiColors.dark(amoled: true).bg,
        child: Video(
          controller: widget.controller,
          fit: _fit,
          controls: (state) => TouchPlayerLayer(
            player: widget.controller.player,
            settings: _gestures,
            onChromeChanged: (shown) => _liftSubtitles(state, shown),
          ),
          resumeUponEnteringForegroundMode: widget.resumeOnReturn,
          pauseUponEnteringBackgroundMode: !PlayerState.backgroundPlay,
          subtitleViewConfiguration: widget.subtitleViewConfiguration,
        ),
      );
    }

    switch (platform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
        return MaterialVideoControlsTheme(
          normal: MaterialVideoControlsThemeData().copyWith(
            brightnessGesture: _brightnessGesture,
            volumeGesture: _volumeGesture,
            seekGesture: _seekGesture,
            speedUpOnLongPress: _speedUpOnLongPress,
            seekOnDoubleTap: _seekOnDoubleTap,
            topButtonBar: [
            BackButtonWidget(),
            Expanded(child: VideoTitleWidget()),
            VideoInfoWidget(),
            VideoChannelSelectorWidget(
              queue: PlayerState.queue,
              currentIndex: PlayerState.currentIndex,
            ),
            const VideoNextEpisodeWidget(),
            VideoFavoriteWidget(),
            SleepTimerWidget(),
            VideoSettingsWidget(),
          ],
          displaySeekBar: !isLive,
          topButtonBarMargin:
              EdgeInsets.only(top: insets.top + 8, left: 8, right: 8),
          bottomButtonBar: isLive
              ? const [Spacer(), _LiveBadge()]
              : const [MaterialPositionIndicator()],
          bottomButtonBarMargin:
              EdgeInsets.only(left: 16, right: 16, bottom: insets.bottom + 8),
          seekBarMargin:
              EdgeInsets.only(left: 16, right: 16, bottom: insets.bottom + 8),
        ),
        fullscreen: MaterialVideoControlsThemeData().copyWith(
          brightnessGesture: _brightnessGesture,
          volumeGesture: _volumeGesture,
          seekGesture: _seekGesture,
          speedUpOnLongPress: _speedUpOnLongPress,
          seekOnDoubleTap: _seekOnDoubleTap,
          topButtonBar: [
            BackButtonWidget(),
            Expanded(child: VideoTitleWidget()),
            VideoInfoWidget(),
            VideoChannelSelectorWidget(
              queue: PlayerState.queue,
              currentIndex: PlayerState.currentIndex,
            ),
            const VideoNextEpisodeWidget(),
            VideoFavoriteWidget(),
            SleepTimerWidget(),
            VideoSettingsWidget(),
          ],
          displaySeekBar: !isLive,
          bottomButtonBar: isLive
              ? const [Spacer(), _LiveBadge()]
              : const [MaterialPositionIndicator()],
          seekBarMargin: EdgeInsets.fromLTRB(0, 0, 0, 10),
        ),
        child: Scaffold(
          body: Video(
            controller: widget.controller,
            fit: _fit,
            resumeUponEnteringForegroundMode: widget.resumeOnReturn,
            pauseUponEnteringBackgroundMode: !PlayerState.backgroundPlay,
            subtitleViewConfiguration: widget.subtitleViewConfiguration,
          ),
        ),
      );
      case TargetPlatform.macOS:
      case TargetPlatform.windows:
      case TargetPlatform.linux:
        return MaterialDesktopVideoControlsTheme(
          normal: MaterialDesktopVideoControlsThemeData().copyWith(
            modifyVolumeOnScroll: false,
            toggleFullscreenOnDoublePress: true,
            topButtonBar: [
              BackButtonWidget(),
              Expanded(child: VideoTitleWidget()),
              VideoInfoWidget(),
              VideoChannelSelectorWidget(
                queue: PlayerState.queue,
                currentIndex: PlayerState.currentIndex,
              ),
              const VideoNextEpisodeWidget(),
              VideoFavoriteWidget(),
              SleepTimerWidget(),
              VideoSettingsWidget(),
            ],
          ),
          fullscreen: MaterialDesktopVideoControlsThemeData().copyWith(
            modifyVolumeOnScroll: false,
            toggleFullscreenOnDoublePress: true,
            topButtonBar: [
              BackButtonWidget(),
              Expanded(child: VideoTitleWidget()),
              VideoInfoWidget(),
              VideoChannelSelectorWidget(
                queue: PlayerState.queue,
                currentIndex: PlayerState.currentIndex,
              ),
              const VideoNextEpisodeWidget(),
              VideoFavoriteWidget(),
              SleepTimerWidget(),
              VideoSettingsWidget(),
            ],
          ),
          child: Scaffold(
            body: Video(
              controller: widget.controller,
            fit: _fit,
              resumeUponEnteringForegroundMode: widget.resumeOnReturn,
              pauseUponEnteringBackgroundMode: !PlayerState.backgroundPlay,
              subtitleViewConfiguration: widget.subtitleViewConfiguration,
            ),
          ),
        );
      default:
        return Video(
          controller: widget.controller,
          fit: _fit,
          controls: NoVideoControls,
          resumeUponEnteringForegroundMode: widget.resumeOnReturn,
          pauseUponEnteringBackgroundMode: !PlayerState.backgroundPlay,
          subtitleViewConfiguration: widget.subtitleViewConfiguration,
        );
    }
  }
}

// Backward compatibility wrapper
Widget getVideo(
  BuildContext context,
  VideoController controller,
  SubtitleViewConfiguration subtitleViewConfiguration, {
  bool resumeOnReturn = true,
}) {
  return VideoWidget(
    controller: controller,
    subtitleViewConfiguration: subtitleViewConfiguration,
    resumeOnReturn: resumeOnReturn,
  );
}

/// Small static "EN VIVO" badge used instead of the seek bar for live
/// streams (which have no meaningful timeline).
class _LiveBadge extends StatelessWidget {
  const _LiveBadge();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xE0E0563E),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.fiber_manual_record, size: 10, color: Colors.white),
          SizedBox(width: 6),
          Text(context.loc.live,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: AppThemes.tenFoot(context, 12),
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
