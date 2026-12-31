import 'dart:async';
import 'package:rensi_iptv/widgets/player/mobile/touch_panel.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../models/content_type.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

class VideoInfoWidget extends StatefulWidget {
  const VideoInfoWidget({super.key});

  @override
  State<VideoInfoWidget> createState() => _VideoInfoWidgetState();

  static void hideOverlay() {
    _VideoInfoWidgetState.hideOverlay();
  }
}

class _VideoInfoWidgetState extends State<VideoInfoWidget> {
  static OverlayEntry? _globalOverlayEntry;
  static StreamSubscription? _globalToggleSubscription;
  static BuildContext? _globalContext;

  static void hideOverlay() {
    _globalOverlayEntry?.remove();
    _globalOverlayEntry = null;
    PlayerState.showVideoInfo = false;
  }

  @override
  void initState() {
    super.initState();

    _globalContext = context;

    if (_globalToggleSubscription == null) {
      _globalToggleSubscription = EventBus()
          .on<bool>('toggle_video_info')
          .listen((bool show) {
            if (show) {
              if (_globalContext != null) {
                _showVideoInfo(_globalContext!);
              }
            } else {
              _hideVideoInfo();
            }
          });
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _globalContext = context;

    return IconButton(
      tooltip: context.loc.video_info,
      icon: const Icon(Icons.info_outline, color: Colors.white),
      onPressed: () {
        if (_globalOverlayEntry == null) {
          _showVideoInfo(context);
        } else {
          _hideVideoInfo();
        }
      },
    );
  }

  void _showVideoInfo(BuildContext context) {
    if (_globalOverlayEntry != null) return;

    final currentContent = PlayerState.currentContent;
    if (currentContent == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.loc.video_info_not_found),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    final overlayContext = _globalContext ?? context;

    OverlayState? overlay;
    try {
      overlay = Overlay.of(overlayContext, rootOverlay: true);
    } catch (e) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_globalOverlayEntry == null) {
          _showVideoInfo(overlayContext);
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
      builder: (context) => _buildOverlay(context, currentContent, panelWidth),
    );

    overlay.insert(_globalOverlayEntry!);
    PlayerState.showVideoInfo = true;
  }

  void _hideVideoInfo() {
    _globalOverlayEntry?.remove();
    _globalOverlayEntry = null;
    PlayerState.showVideoInfo = false;
  }

  Widget _buildOverlay(
    BuildContext context,
    ContentItem currentContent,
    double panelWidth,
  ) {
    if (_globalOverlayEntry == null) {
      return const SizedBox.shrink();
    }

    return Positioned.fill(
      child: FocusScope(
        child: Focus(
          // canRequestFocus:false so this wrapper doesn't trap directional
          // traversal; the close button autofocuses to pull focus into the panel.
          canRequestFocus: false,
          onKeyEvent: (node, event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.goBack ||
                    event.logicalKey == LogicalKeyboardKey.escape ||
                    event.logicalKey == LogicalKeyboardKey.browserBack)) {
              // Fix #10b: swallow a same-press trailing route pop (see
              // PlayerState.overlayClosedByBack).
              PlayerState.overlayClosedByBack = true;
              EventBus().emit('toggle_video_info', false);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            color: Colors.black.withOpacity(0.3),
            child: TouchPanelDismiss(
              onClose: _hideVideoInfo,
              child: Align(
              alignment: Alignment.centerRight,
              child: Material(
                color: Colors.black.withOpacity(0.95),
                elevation: 8,
            child: Container(
              width: panelWidth,
              height: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.95),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.5),
                    blurRadius: 10,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: TouchPanelSafeArea(child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.8),
                      border: Border(
                        bottom: BorderSide(color: Colors.grey[800]!, width: 1),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            context.loc.video_info,
                            style: const TextStyle(
                              fontSize: AppThemes.bodySize,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        IconButton(
                          autofocus: true,
                          icon: const Icon(
                            Icons.close,
                            color: Colors.white,
                            size: 20,
                          ),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: _hideVideoInfo,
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
                          _buildInfoRow(
                            context,
                            context.loc.name,
                            currentContent.name,
                            Icons.title,
                          ),
                          const SizedBox(height: 12),
                          _buildInfoRow(
                            context,
                            context.loc.content_type,
                            _getContentTypeDisplayName(
                              context,
                              currentContent.contentType,
                            ),
                            Icons.category,
                          ),
                          if (currentContent.containerExtension != null &&
                              currentContent.containerExtension!.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.format,
                              currentContent.containerExtension!.toUpperCase(),
                              Icons.extension,
                            ),
                          ],
                          if (currentContent.description != null &&
                              currentContent.description!.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.description,
                              currentContent.description!,
                              Icons.description,
                              isMultiline: true,
                            ),
                          ],
                          if (currentContent.duration != null) ...[
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.duration_label,
                              _formatDuration(context, currentContent.duration),
                              Icons.access_time,
                            ),
                          ],
                          if (currentContent.vodStream != null) ...[
                            if (currentContent.vodStream!.rating.isNotEmpty &&
                                currentContent.vodStream!.rating != '0') ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.rating,
                                currentContent.vodStream!.rating,
                                Icons.star,
                              ),
                            ],
                            if (currentContent.vodStream!.genre != null &&
                                currentContent
                                    .vodStream!
                                    .genre!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.genre,
                                currentContent.vodStream!.genre!,
                                Icons.movie,
                              ),
                            ],
                            if (currentContent.vodStream!.createdAt != null) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.creation_date,
                                DateFormat('dd.MM.yyyy HH:mm').format(
                                  currentContent.vodStream!.createdAt!,
                                ),
                                Icons.calendar_today,
                              ),
                            ],
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.stream_id,
                              currentContent.vodStream!.streamId,
                              Icons.fingerprint,
                              isCopyable: true,
                            ),
                          ],
                          if (currentContent.seriesStream != null) ...[
                            if (currentContent.seriesStream!.plot != null &&
                                currentContent
                                    .seriesStream!
                                    .plot!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.plot,
                                currentContent.seriesStream!.plot!,
                                Icons.article,
                                isMultiline: true,
                              ),
                            ],
                            if (currentContent.seriesStream!.cast != null &&
                                currentContent
                                    .seriesStream!
                                    .cast!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.cast,
                                currentContent.seriesStream!.cast!,
                                Icons.people,
                              ),
                            ],
                            if (currentContent.seriesStream!.director != null &&
                                currentContent
                                    .seriesStream!
                                    .director!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.director,
                                currentContent.seriesStream!.director!,
                                Icons.person,
                              ),
                            ],
                            if (currentContent.seriesStream!.genre != null &&
                                currentContent
                                    .seriesStream!
                                    .genre!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.genre,
                                currentContent.seriesStream!.genre!,
                                Icons.movie,
                              ),
                            ],
                            if (currentContent.seriesStream!.releaseDate !=
                                    null &&
                                currentContent
                                    .seriesStream!
                                    .releaseDate!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.release_date,
                                currentContent.seriesStream!.releaseDate!,
                                Icons.calendar_today,
                              ),
                            ],
                            if (currentContent.seriesStream!.rating != null &&
                                currentContent
                                    .seriesStream!
                                    .rating!
                                    .isNotEmpty &&
                                currentContent.seriesStream!.rating != '0') ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.rating,
                                currentContent.seriesStream!.rating!,
                                Icons.star,
                              ),
                            ],
                            if (currentContent.seriesStream!.episodeRunTime !=
                                    null &&
                                currentContent
                                    .seriesStream!
                                    .episodeRunTime!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.episode_duration,
                                '${currentContent.seriesStream!.episodeRunTime} ${context.loc.minutes}',
                                Icons.timer,
                              ),
                            ],
                            if (currentContent.seriesStream!.lastModified !=
                                    null &&
                                currentContent
                                    .seriesStream!
                                    .lastModified!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildInfoRow(
                                context,
                                context.loc.last_update,
                                _formatTimestamp(
                                  currentContent.seriesStream!.lastModified!,
                                ),
                                Icons.update,
                              ),
                            ],
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.series_id,
                              currentContent.seriesStream!.seriesId,
                              Icons.fingerprint,
                              isCopyable: true,
                            ),
                          ],
                          if (currentContent.liveStream != null &&
                              currentContent
                                  .liveStream!
                                  .epgChannelId
                                  .isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.epg_channel_id,
                              currentContent.liveStream!.epgChannelId,
                              Icons.live_tv,
                            ),
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.stream_id,
                              currentContent.liveStream!.streamId,
                              Icons.fingerprint,
                              isCopyable: true,
                            ),
                          ],
                          if (currentContent.m3uItem != null &&
                              currentContent.m3uItem!.groupTitle != null &&
                              currentContent.m3uItem!.groupTitle!.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _buildInfoRow(
                              context,
                              context.loc.category,
                              currentContent.m3uItem!.groupTitle!,
                              Icons.folder,
                            ),
                          ],
                          const SizedBox(height: 12),
                          _buildInfoRow(
                            context,
                            context.loc.url,
                            // Xtream puts the subscription user/password inside
                            // the stream path, so the raw URL is a credential.
                            scrubUrlForDisplay(currentContent.url),
                            Icons.link,
                            isCopyable: true,
                            copyValue: currentContent.url,
                          ),
                          ..._buildStreamInfoRows(context),
                        ],
                      ),
                    ),
                  ),
                ],
              )),
            ),
          ),
        ),
        ),
      ),
        ),
      ),
    );
  }

  /// Rows describing the currently-decoded stream — resolution, fps, video
  /// codec, audio codec/channels, audio bitrate. All rows are gated on the
  /// data being available so unknown values don't render as "null".
  List<Widget> _buildStreamInfoRows(BuildContext context) {
    final video = PlayerState.selectedVideo;
    final audio = PlayerState.selectedAudio;

    final rows = <Widget>[];

    String? resolution;
    if (video.w != null && video.h != null && video.w! > 0 && video.h! > 0) {
      resolution = '${video.w}x${video.h}';
    }
    String? fps;
    if (video.fps != null && video.fps! > 0) {
      fps = '${video.fps!.toStringAsFixed(2)} fps';
    }
    final videoCodec =
        (video.codec != null && video.codec!.isNotEmpty) ? video.codec : null;
    final audioCodec =
        (audio.codec != null && audio.codec!.isNotEmpty) ? audio.codec : null;
    String? channels;
    if (audio.channelscount != null && audio.channelscount! > 0) {
      channels = '${audio.channelscount}ch';
    }
    String? bitrate;
    if (audio.bitrate != null && audio.bitrate! > 0) {
      bitrate = '${(audio.bitrate! / 1000).round()} kbps';
    }

    final hasAnything = resolution != null ||
        fps != null ||
        videoCodec != null ||
        audioCodec != null ||
        channels != null ||
        bitrate != null;
    if (!hasAnything) return const <Widget>[];

    rows.add(const SizedBox(height: 20));
    rows.add(
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
        child: Text(
          context.loc.stream_info,
          style: TextStyle(
            color: Colors.grey[400],
            fontSize: AppThemes.tenFoot(context, 13),
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );

    void add(String label, String? value, IconData icon) {
      if (value == null) return;
      if (rows.length > 2) rows.add(const SizedBox(height: 12));
      rows.add(_buildInfoRow(context, label, value, icon));
    }

    add(context.loc.resolution, resolution, Icons.aspect_ratio);
    add(context.loc.frames_per_second, fps, Icons.speed);
    add(context.loc.video_codec, videoCodec, Icons.movie_filter);
    add(context.loc.audio_codec, audioCodec, Icons.audiotrack);
    add(context.loc.audio_channels, channels, Icons.surround_sound);
    add(context.loc.bitrate, bitrate, Icons.equalizer);

    return rows;
  }

  String _getContentTypeDisplayName(BuildContext context, ContentType contentType) {
    switch (contentType) {
      case ContentType.liveStream:
        return context.loc.live_stream_content_type;
      case ContentType.vod:
        return context.loc.movie_content_type;
      case ContentType.series:
        return context.loc.series_content_type;
    }
  }

  String _formatDuration(BuildContext context, Duration? duration) {
    if (duration == null) return context.loc.duration_unknown;
    // Reloj neutro H:MM:SS / MM:SS (antes usaba abreviaturas turcas s/dk/sn).
    final hours = duration.inHours;
    final minutes =
        duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds =
        duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  String _formatTimestamp(String timestamp) {
    if (timestamp.isEmpty) return '';
    try {
      // Try parsing as integer (Unix timestamp in seconds)
      final seconds = int.tryParse(timestamp);
      if (seconds != null) {
        final date = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
        return DateFormat('dd.MM.yyyy HH:mm').format(date);
      }
      return timestamp;
    } catch (e) {
      return timestamp;
    }
  }

  Widget _buildInfoRow(
    BuildContext context,
    String label,
    String value,
    IconData icon, {
    bool isMultiline = false,
    bool isCopyable = false,
    // What "copy" yields when it differs from what is shown. The URL row
    // displays a masked stream URL but must still copy the real one — copying
    // "http://h/live/***/***/1.ts" is silently useless.
    String? copyValue,
  }) {
    const textColor = Colors.white;
    const secondaryTextColor = Colors.grey;
    final dividerColor = Colors.grey[800]!;
    const primaryColor = Colors.blue;

    return InkWell(
      onTap: isCopyable
          ? () {
              Clipboard.setData(ClipboardData(text: copyValue ?? value));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.loc.url_copied_to_clipboard),
                  duration: const Duration(seconds: 2),
                ),
              );
            }
          : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: dividerColor, width: 1),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: primaryColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: AppThemes.tenFoot(context, 12),
                      color: secondaryTextColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: TextStyle(fontSize: AppThemes.labelSize, color: textColor),
                    maxLines: isMultiline ? null : 2,
                    overflow: isMultiline
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (isCopyable)
              Icon(Icons.copy, size: 18, color: secondaryTextColor),
          ],
        ),
      ),
    );
  }
}
