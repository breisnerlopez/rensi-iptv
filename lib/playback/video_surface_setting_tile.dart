import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/dropdown_tile_widget.dart';

/// Fila de Ajustes «Salida de vídeo». Solo existe en una TV: en el resto el
/// vídeo va siempre por textura y la opción no haría nada.
class VideoSurfaceSettingTile extends StatefulWidget {
  const VideoSurfaceSettingTile({super.key});

  @override
  State<VideoSurfaceSettingTile> createState() =>
      _VideoSurfaceSettingTileState();
}

class _VideoSurfaceSettingTileState extends State<VideoSurfaceSettingTile> {
  VideoSurfaceMode _mode = VideoSurfaceMode.auto;

  @override
  void initState() {
    super.initState();
    loadVideoSurfaceMode().then((m) {
      if (mounted) setState(() => _mode = m);
    });
  }

  void _save(VideoSurfaceMode? mode) {
    if (mode == null) return;
    setState(() => _mode = mode);
    UserPreferences.setVideoSurface(mode.name);
  }

  @override
  Widget build(BuildContext context) {
    if (!ResponsiveHelper.isTenFoot(context)) return const SizedBox.shrink();
    final loc = context.loc;
    return DropdownTileWidget<VideoSurfaceMode>(
      icon: RensiIcons.live,
      label: loc.son_surface_label,
      description: loc.son_surface_description,
      value: _mode,
      items: [
        DropdownMenuItem(
            value: VideoSurfaceMode.auto, child: Text(loc.son_surface_auto)),
        DropdownMenuItem(
            value: VideoSurfaceMode.plano, child: Text(loc.son_surface_plane)),
        DropdownMenuItem(
            value: VideoSurfaceMode.textura,
            child: Text(loc.son_surface_texture)),
      ],
      onChanged: _save,
    );
  }
}

/// Aviso que ve el usuario al reabrir un título fuera del plano.
String planeFallbackMessage(BuildContext context, PlaneFallbackReason reason) =>
    switch (reason) {
      PlaneFallbackReason.imageSubtitles => context.loc.son_fallback_image_subs,
      PlaneFallbackReason.codecUnsupported => context.loc.son_fallback_software,
      _ => context.loc.son_fallback_format,
    };
