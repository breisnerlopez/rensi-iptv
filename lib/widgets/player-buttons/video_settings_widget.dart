import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_panel.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/external_player_service.dart';
import 'package:rensi_iptv/utils/build_media_url.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/playback/unreadable_subtitles.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import 'cinema_touch_section.dart';
import 'package:rensi_iptv/widgets/cast/handoff_notice.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';

class VideoSettingsWidget extends StatefulWidget {
  const VideoSettingsWidget({super.key, this.remaining});

  /// Lo que queda del vídeo, para que cada velocidad diga a qué hora acabas.
  /// Null = no se dice.
  final Duration Function()? remaining;

  @override
  State<VideoSettingsWidget> createState() => _VideoSettingsWidgetState();

  static void hideOverlay() {
    _VideoSettingsWidgetState.hideOverlay();
  }
}

class _VideoSettingsWidgetState extends State<VideoSettingsWidget> {
  static OverlayEntry? _globalOverlayEntry;
  static StreamSubscription? _globalToggleSubscription;
  static BuildContext? _globalContext;

  /// Lo que queda del vídeo según el reproductor que tiene el botón montado.
  static Duration Function()? _globalRemaining;

  static void hideOverlay() {
    _globalOverlayEntry?.remove();
    _globalOverlayEntry = null;
    PlayerState.showVideoSettings = false;
  }

  @override
  void initState() {
    super.initState();
    _globalContext = context;
    _globalRemaining = widget.remaining;

    _globalToggleSubscription ??=
        EventBus().on<bool>('toggle_video_settings').listen((bool show) {
      if (show) {
        if (_globalContext != null) {
          _showSettings(_globalContext!);
        }
      } else {
        hideOverlay();
      }
    });
  }

  @override
  void dispose() {
    if (_globalRemaining == widget.remaining) _globalRemaining = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _globalContext = context;
    _globalRemaining = widget.remaining;
    return IconButton(
      tooltip: context.loc.player_settings,
      icon: const Icon(Icons.settings, color: Colors.white),
      onPressed: () {
        if (_globalOverlayEntry == null) {
          _showSettings(context);
        } else {
          hideOverlay();
        }
      },
    );
  }

  void _showSettings(BuildContext context) {
    if (_globalOverlayEntry != null) return;

    final overlayContext = _globalContext ?? context;
    OverlayState? overlay;
    try {
      overlay = Overlay.of(overlayContext, rootOverlay: true);
    } catch (e) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_globalOverlayEntry == null) {
          _showSettings(overlayContext);
        }
      });
      return;
    }

    final screenWidth = MediaQuery.of(overlayContext).size.width;
    final panelWidth = playerPanelWidth(overlayContext,
        tv: (screenWidth / 3).clamp(200.0, 400.0));

    _globalOverlayEntry = OverlayEntry(
      opaque: false,
      maintainState: true,
      builder: (context) => _VideoSettingsOverlay(
        width: panelWidth,
        onClose: hideOverlay,
      ),
    );

    overlay.insert(_globalOverlayEntry!);
    PlayerState.showVideoSettings = true;
  }
}

class _VideoSettingsOverlay extends StatefulWidget {
  final double width;
  final VoidCallback onClose;

  const _VideoSettingsOverlay({
    required this.width,
    required this.onClose,
  });

  @override
  State<_VideoSettingsOverlay> createState() => _VideoSettingsOverlayState();
}

class _VideoSettingsOverlayState extends State<_VideoSettingsOverlay> {
  late StreamSubscription subscription;
  late StreamSubscription _trackChangeSubscription;

  // When the panel is opened by a long-press of OK, that OK key is still
  // physically held on open, and its trailing key-repeats would otherwise reach
  // the auto-focused Close button and dismiss the panel the instant it appears.
  // So we swallow OK/Enter until that opening press is released — BUT only when
  // OK was actually held at open. The panel can also be opened by Menu / the
  // audio-track key / a tap (no held OK); arming immediately there keeps the
  // first deliberate OK from being eaten. Decided in initState.
  bool _activateArmed = true;

  late List<VideoTrack> videoTracks;
  late List<AudioTrack> audioTracks;
  late List<SubtitleTrack> subtitleTracks;

  late String selectedVideoTrack;
  late String selectedAudioTrack;
  late String selectedSubtitleTrack;

  @override
  void initState() {
    super.initState();
    // If OK is physically held right now, the panel was opened by a long-press
    // of OK → disarm so its trailing repeats can't dismiss it; otherwise (Menu /
    // audio-track key / tap) arm immediately so the first OK works.
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final okHeld = pressed.contains(LogicalKeyboardKey.select) ||
        pressed.contains(LogicalKeyboardKey.enter) ||
        pressed.contains(LogicalKeyboardKey.numpadEnter);
    _activateArmed = !okHeld;
    _loadTracks();

    // Fix #7: the panel can open before `player_tracks` last fired (fast long-OK
    // right after start) → the synchronous read above would show empty lists. If
    // so, re-read PlayerState after the first frame so the latest detected tracks
    // appear without waiting for the next track change.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stale = audioTracks.isEmpty && subtitleTracks.isEmpty;
      final fresh = PlayerState.audios.isNotEmpty ||
          PlayerState.subtitles.isNotEmpty ||
          PlayerState.videos.isNotEmpty;
      if (stale && fresh) setState(_loadTracks);
    });

    subscription = EventBus().on<Tracks>('player_tracks').listen((Tracks data) {
      if (mounted) {
        setState(() {
          videoTracks = data.video;
          audioTracks = data.audio;
          subtitleTracks = data.subtitle;
        });
      }
    });

    _trackChangeSubscription =
        EventBus().on<dynamic>('player_track_changed').listen((_) {
      if (mounted) {
        setState(() {
          selectedVideoTrack = PlayerState.selectedVideo.id;
          selectedAudioTrack = PlayerState.shownAudioId;
          selectedSubtitleTrack = PlayerState.selectedSubtitle.id;
        });
      }
    });
  }

  void _loadTracks() {
    videoTracks = PlayerState.videos;
    audioTracks = PlayerState.audios;
    subtitleTracks = PlayerState.subtitles;

    selectedVideoTrack = PlayerState.selectedVideo.id;
    selectedAudioTrack = PlayerState.shownAudioId;
    selectedSubtitleTrack = PlayerState.selectedSubtitle.id;
  }

  @override
  void dispose() {
    subscription.cancel();
    _trackChangeSubscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final backgroundColor = Colors.black.withOpacity(0.95);

    // The overlay lives in the root Overlay (outside the player's Focus), so it
    // must GRAB focus on open or the D-pad keeps driving the video behind it.
    // FocusScope + autofocus pulls focus into the panel; BACK closes it.
    return Positioned.fill(
      child: FocusScope(
        child: Focus(
          // canRequestFocus:false so this full-screen wrapper does NOT trap the
          // directional traversal — it only bubbles BACK to close. The first
          // actionable item (the close button) autofocuses to pull focus in.
          canRequestFocus: false,
          onKeyEvent: (node, event) {
            final key = event.logicalKey;
            if (event is KeyDownEvent &&
                (key == LogicalKeyboardKey.goBack ||
                    key == LogicalKeyboardKey.escape ||
                    key == LogicalKeyboardKey.browserBack)) {
              // Fix #10b: this BACK closes the panel; if the platform ALSO fires
              // the route pop for the same press, the player's PopScope consumes
              // this one-shot flag to swallow it instead of leaving playback.
              PlayerState.overlayClosedByBack = true;
              widget.onClose();
              return KeyEventResult.handled;
            }
            // Swallow the still-held opening OK press (down + repeats) until it
            // is released, so it can't activate the auto-focused Close button
            // and flash the panel shut. Returning `handled` stops the event
            // bubbling to the app-level select→Activate shortcut.
            final isActivate = key == LogicalKeyboardKey.select ||
                key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.numpadEnter;
            if (isActivate && !_activateArmed) {
              if (event is KeyUpEvent) _activateArmed = true;
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: TouchPanelDismiss(
            onClose: widget.onClose,
            child: Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: backgroundColor,
              elevation: 8,
              child: Container(
                width: widget.width,
                height: double.infinity,
                decoration: BoxDecoration(
                  color: backgroundColor,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.2),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: TouchPanelSafeArea(child: _buildMainSettings(context)),
              ),
            ),
          ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainSettings(BuildContext context) {
    final cardColor = Colors.black.withOpacity(0.8);
    const textColor = Colors.white;
    final dividerColor = Colors.grey[800]!;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardColor,
            border: Border(
              bottom: BorderSide(color: dividerColor, width: 1),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.loc.settings,
                  style: TextStyle(
                    fontSize: AppThemes.bodySize,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
              ),
              IconButton(
                autofocus: true,
                icon: Icon(Icons.close, color: textColor, size: 20),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildScreenFitSection(context),
                const SizedBox(height: 16),
                if (ExternalPlayerService.isSupported &&
                    PlayerState.currentContent != null) ...[
                  _buildExternalPlayerRow(context),
                  const SizedBox(height: 16),
                ],
                _buildHandoffPending(context),
                if (PlayerState.currentContent != null &&
                    canHandoff(PlayerState.currentContent!)) ...[
                  _buildHandoffRow(context),
                  const SizedBox(height: 16),
                ],
                _buildTrackSectionGeneric<VideoTrack>(
                  context,
                  icon: Icons.video_settings,
                  title: context.loc.video_track,
                  tracks: videoTracks,
                  labelBuilder: _formatVideoTrack,
                  isSelected: (track) => track.id == selectedVideoTrack,
                  onTrackSelected: (track) {
                    EventBus().emit('video_track_changed', track);
                    if (mounted) {
                      setState(() {
                        selectedVideoTrack = track.id;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
                _buildTrackSectionGeneric<AudioTrack>(
                  context,
                  icon: Icons.audiotrack,
                  title: context.loc.audio_track,
                  tracks: audioTracks,
                  labelBuilder: _formatAudioTrack,
                  isSelected: (track) => track.id == selectedAudioTrack,
                  onTrackSelected: (track) {
                    EventBus().emit('audio_track_changed', track);
                    if (mounted) {
                      setState(() {
                        selectedAudioTrack = track.id;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
                _buildTrackSectionGeneric<SubtitleTrack>(
                  context,
                  icon: Icons.subtitles,
                  title: context.loc.subtitle_track,
                  tracks: subtitleTracks,
                  labelBuilder: _formatSubtitleTrack,
                  isSelected: (track) => track.id == selectedSubtitleTrack,
                  isEnabled: (track) =>
                      EngineFeatures.current.canShowSubtitle(track.codec),
                  note: hasOnlyUnreadableSubtitles(subtitleTracks)
                      ? context.loc.son_subs_only_unsupported
                      : null,
                  onTrackSelected: (track) {
                    EventBus().emit('subtitle_track_changed', track);
                    if (mounted) {
                      setState(() {
                        selectedSubtitleTrack = track.id;
                      });
                    }
                  },
                ),
                const SizedBox(height: 16),
                _buildExternalSubtitleButton(context),
                const SizedBox(height: 16),
                CinemaTouchSection(
                    isLive: PlayerState.currentContent?.contentType ==
                        ContentType.liveStream),
                const SizedBox(height: 16),
                _buildSpeedSection(context),
                if (AssistantSettings.instance.on.value) ...[
                  const SizedBox(height: 16),
                  _buildAssistantRow(context),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExternalSubtitleButton(BuildContext context) {
    return InkWell(
      onTap: () async {
        final controller = TextEditingController();
        final url = await showDialog<String>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(context.loc.external_subtitle),
            content: TvFieldTraversal(
              child: TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'https://…/subtitulo.srt',
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: Text(context.loc.cancel)),
              FilledButton(
                  onPressed: () => Navigator.pop(c, controller.text.trim()),
                  child: Text(context.loc.load)),
            ],
          ),
        );
        if (url != null && url.isNotEmpty) {
          EventBus().emit('load_external_subtitle_uri', url);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.subtitles_outlined, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Flexible(
              child: Text(context.loc.external_subtitle_url,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: AppThemes.labelSize)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpeedSection(BuildContext context) {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    // Con los detalles, cada velocidad dice a qué hora acabas (nunca en directo).
    final left = _VideoSettingsWidgetState._globalRemaining?.call();
    // La compuerta (`alma_detalles`) va dentro de la fachada.
    final alma = left != null &&
            PlayerState.currentContent?.contentType != ContentType.liveStream
        ? Alma.of(context)
        : null;
    String name(double s) {
      final own = s == 1.0 ? context.loc.normal : '${s}x';
      return alma?.speedEnd(own, left!, speed: s) ?? own;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.speed, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Flexible(
              child: Text(context.loc.speed,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: AppThemes.labelSize,
                      fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final s in speeds)
              ActionChip(
                // Dos líneas como mucho: en una pantalla estrecha la hora
                // baja a la segunda en vez de cortarse.
                label: Text(name(s), maxLines: 2),
                backgroundColor: Colors.white.withValues(alpha: 0.12),
                labelStyle: const TextStyle(color: Colors.white),
                onPressed: () {
                  EventBus().emit('playback_speed_changed', s);
                  // Al tocar, las horas se recalculan (sin temporizador).
                  if (alma != null &&
                      mounted &&
                      Alma.permite(AlmaPieza.hora)) {
                    setState(() {});
                  }
                },
              ),
          ],
        ),
      ],
    );
  }

  /// "Screen fit" control: Fit (contain) / Zoom (cover) / Stretch (fill). Writes
  /// to the reactive [PlayerState.videoFit] (the video rebuilds live) and
  /// persists the choice.
  Widget _buildScreenFitSection(BuildContext context) {
    final loc = context.loc;
    final current = PlayerState.videoFit.value;
    final options = <(BoxFit, String)>[
      (BoxFit.contain, loc.fit_contain),
      (BoxFit.cover, loc.fit_cover),
      (BoxFit.fill, loc.fit_fill),
    ];
    void select(BoxFit fit) {
      PlayerState.videoFit.value = fit; // reactive → video rebuilds
      UserPreferences.setVideoFit(PlayerState.videoFitToString(fit));
      if (mounted) setState(() {});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.aspect_ratio, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                loc.screen_fit,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: AppThemes.bodySmallSize,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (fit, label) in options)
              _fitChip(label, current == fit, () => select(fit)),
          ],
        ),
      ],
    );
  }

  // Panel-local chip: this settings panel renders over the dark video scrim and
  // is intentionally theme-independent (white on translucent), so it does NOT
  // use RensiChip / rensi(context) — that would need the app ThemeExtension the
  // over-video panel never carries.
  Widget _fitChip(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? Colors.black : Colors.white,
            fontSize: AppThemes.bodySmallSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  /// "Open in external player" row: launches the current stream in VLC/MX via an
  /// ACTION_VIEW intent. Android-only (gated by the caller).
  /// Abre el asistente en un panel al lado, sin cortar el vídeo.
  Widget _buildAssistantRow(BuildContext context) => RensiDarkScope(
        child: RensiListRow(
          key: const ValueKey('f:reproductor:asistente'),
          title: context.loc.asi_title,
          icon: RensiIcons.assistant,
          chevron: true,
          onPressed: () {
            // El panel se cierra y su contexto muere: se abre sobre el
            // navegador, que sigue ahí.
            final navigator = appNavigatorKey.currentContext ??
                Navigator.maybeOf(context, rootNavigator: true)?.context;
            VideoSettingsWidget.hideOverlay();
            if (navigator != null && navigator.mounted) {
              openAssistantPanel(navigator);
            }
          },
        ),
      );

  /// «Deshacer» de lo recién recibido de otro aparato, mientras siga
  /// disponible: el aviso no toma el foco, así que su acción se repite aquí.
  Widget _buildHandoffPending(BuildContext context) {
    final notices = AppHandoffNotices.instance;
    return ValueListenableBuilder<HandoffPending?>(
      valueListenable: notices.pending,
      builder: (context, pending, _) {
        if (pending == null) return const SizedBox.shrink();
        final device = handoffName(pending.device);
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: KeyedSubtree(
            key: const ValueKey('f:reproductor:enviar-deshacer'),
            child: _TrackItem(
              title: pending.kind == HandoffPendingKind.undo
                  ? context.loc.env_undo_row(device)
                  : context.loc.env_stay_here_row(device),
              isSelected: false,
              onTap: () {
                widget.onClose();
                notices.run(pending);
              },
            ),
          ),
        );
      },
    );
  }

  /// «Enviar a {aparato}» (o «Enviar este canal a…») y «Traer aquí», con la
  /// misma fila y el mismo foco que el resto del panel.
  Widget _buildHandoffRow(BuildContext context) {
    final live =
        PlayerState.currentContent?.contentType == ContentType.liveStream;
    void run(void Function(BuildContext anchor) then) {
      final anchor = _VideoSettingsWidgetState._globalContext;
      if (anchor == null || !anchor.mounted) return;
      widget.onClose();
      then(anchor);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyedSubtree(
          key: const ValueKey('f:reproductor:enviar-aparato'),
          child: _TrackItem(
            title: handoffSendLabel(context.loc, live: live),
            isSelected: false,
            onTap: () => run(sendFromPlayer),
          ),
        ),
        const SizedBox(height: 6),
        KeyedSubtree(
          key: const ValueKey('f:reproductor:traer-aqui'),
          child: _TrackItem(
            title: context.loc.env_bring,
            isSelected: false,
            onTap: () => run((anchor) => bringHere(
                Navigator.of(anchor, rootNavigator: true).context,
                overVideo: true)),
          ),
        ),
      ],
    );
  }

  /// "Open in external player" row: launches the current stream in VLC/MX via an
  /// ACTION_VIEW intent. Android-only (gated by the caller).
  Widget _buildExternalPlayerRow(BuildContext context) {
    final loc = context.loc;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        final content = PlayerState.currentContent;
        if (content == null) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        try {
          await ExternalPlayerService.open(buildMediaUrl(content),
              title: content.name);
        } catch (_) {
          messenger?.showSnackBar(
            SnackBar(content: Text(loc.external_player_failed)),
          );
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            const Icon(Icons.open_in_new, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                loc.open_external_player,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: AppThemes.bodySmallSize,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackSectionGeneric<T>(
    BuildContext context, {
    required IconData icon,
    required String title,
    required List<T> tracks,
    required String Function(T) labelBuilder,
    required Function(T) onTrackSelected,
    required bool Function(T) isSelected,
    bool Function(T)? isEnabled,
    String? note,
  }) {
    const textColor = Colors.white;
    const secondaryTextColor = Colors.grey;
    final dividerColor = Colors.grey[800]!;
    const primaryColor = Colors.blue;
    final cardBackground = Colors.white.withOpacity(0.05);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: dividerColor,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: primaryColor),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppThemes.labelSize,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
          if (tracks.isNotEmpty) ...[
            const SizedBox(height: 12),
            ...tracks.map((track) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildTrackItem(
                    context,
                    title: isEnabled?.call(track) ?? true
                        ? labelBuilder(track)
                        : '${labelBuilder(track)} • '
                            '${context.loc.son_subs_unsupported}',
                    isSelected: isSelected(track),
                    onTap: isEnabled?.call(track) ?? true
                        ? () => onTrackSelected(track)
                        : null,
                  ),
                )),
            if (note != null)
              Text(note,
                  style: TextStyle(
                      fontSize: AppThemes.tenFoot(context, 12),
                      color: secondaryTextColor)),
          ] else
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 32, top: 8),
              child: Text(
                context.loc.no_tracks_available,
                style: TextStyle(
                  fontSize: AppThemes.tenFoot(context, 12),
                  color: secondaryTextColor,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTrackItem(
    BuildContext context, {
    required String title,
    required bool isSelected,
    required VoidCallback? onTap,
  }) {
    return _TrackItem(title: title, isSelected: isSelected, onTap: onTap);
  }

  String _formatVideoTrack(VideoTrack track) {
    if (track.id == 'auto') return context.loc.rep_auto;
    if (track.id == 'no') return context.loc.rep_off;

    final parts = <String>[];

    if (track.title != null && track.title!.isNotEmpty) {
      parts.add(track.title!);
    }

    if (track.w != null && track.h != null && track.w! > 0 && track.h! > 0) {
      parts.add('${track.w}x${track.h}');
    }

    if (track.fps != null && track.fps! > 0) {
      parts.add('${track.fps!.toStringAsFixed(2)} fps');
    }

    if (track.codec != null && track.codec!.isNotEmpty) {
      parts.add(track.codec!);
    }

    if (track.bitrate != null && track.bitrate! > 0) {
      parts.add('${(track.bitrate! / 1000).round()} kbps');
    }

    if (parts.isEmpty) return context.loc.rep_track_n(track.id);
    return parts.join(' • ');
  }

  String _formatAudioTrack(AudioTrack track) {
    if (track.id == 'auto') return context.loc.rep_auto;
    if (track.id == 'no') return context.loc.rep_off;

    final parts = <String>[];

    if (track.title != null && track.title!.isNotEmpty) {
      parts.add(track.title!);
    }

    if (track.language != null && track.language!.isNotEmpty) {
      parts.add(track.language!);
    }

    if (track.codec != null && track.codec!.isNotEmpty) {
      parts.add(track.codec!);
    }

    if (track.channelscount != null && track.channelscount! > 0) {
      parts.add('${track.channelscount}ch');
    }

    if (track.samplerate != null && track.samplerate! > 0) {
      parts.add('${track.samplerate} Hz');
    }

    if (track.bitrate != null && track.bitrate! > 0) {
      parts.add('${(track.bitrate! / 1000).round()} kbps');
    }

    if (parts.isEmpty) return context.loc.rep_track_n(track.id);
    return parts.join(' • ');
  }

  String _formatSubtitleTrack(SubtitleTrack track) {
    if (track.id == 'auto') return context.loc.rep_auto;
    if (track.id == 'no') return context.loc.rep_off;

    final parts = <String>[];

    if (track.title != null && track.title!.isNotEmpty) {
      parts.add(track.title!);
    }

    if (track.language != null && track.language!.isNotEmpty) {
      parts.add(track.language!);
    }

    if (track.codec != null && track.codec!.isNotEmpty) {
      parts.add(track.codec!);
    }

    if (parts.isEmpty) return context.loc.rep_track_n(track.id);
    return parts.join(' • ');
  }
}

/// A track row in the audio/subtitle panel with a STRONG D-pad focus highlight.
/// The default InkWell focus tint was almost invisible on a TV, so the user
/// couldn't tell which option the remote was on. When focused it fills a bright
/// background and a thick white border; the blue "selected" (currently active)
/// state is drawn independently via a check + tint.
class _TrackItem extends StatefulWidget {
  const _TrackItem({
    required this.title,
    required this.isSelected,
    required this.onTap,
  });

  final String title;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  State<_TrackItem> createState() => _TrackItemState();
}

class _TrackItemState extends State<_TrackItem> {
  bool _focused = false;

  // Brand accent used for the D-pad focus ring: a bright, warm colour that is
  // unmistakable AND clearly distinct from the blue "selected" (currently active)
  // tint, so on a TV the viewer can always tell which row the remote is on.
  static const Color _focusAccent = Color(0xFFD2603A);

  @override
  Widget build(BuildContext context) {
    const textColor = Colors.white;
    final dividerColor = Colors.grey[800]!;
    const primaryColor = Colors.blue;
    final selectedBackground = Colors.blue.withOpacity(0.18);
    final unselectedBackground = Colors.white.withOpacity(0.03);

    // Focus wins visually over everything: a strong accent fill + thick accent
    // border + glow. Selected (not focused) keeps its subtler blue tint.
    final Color bg = _focused
        ? _focusAccent.withOpacity(0.32)
        : (widget.isSelected ? selectedBackground : unselectedBackground);
    final Color borderColor = _focused
        ? _focusAccent
        : (widget.isSelected ? primaryColor : dividerColor);
    final double borderWidth = _focused
        ? 3.0
        : (widget.isSelected ? 1.5 : 0.5);

    return InkWell(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(6),
      onFocusChange: (f) {
        if (f != _focused) setState(() => _focused = f);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderColor, width: borderWidth),
          boxShadow: _focused
              ? [
                  BoxShadow(
                    color: _focusAccent.withOpacity(0.55),
                    blurRadius: 12,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                style: TextStyle(
                  fontSize: AppThemes.tenFoot(context, 13),
                  fontWeight: (widget.isSelected || _focused)
                      ? FontWeight.w600
                      : FontWeight.normal,
                  color: widget.onTap == null
                      ? textColor.withOpacity(0.6)
                      : textColor,
                ),
              ),
            ),
            if (widget.isSelected)
              const Icon(Icons.check_circle, color: primaryColor, size: 18),
          ],
        ),
      ),
    );
  }
}
