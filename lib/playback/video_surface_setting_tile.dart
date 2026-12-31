import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/plane_hookup.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/widgets/dropdown_tile_widget.dart';

/// Fila de Ajustes «Salida de vídeo» (solo en una TV). La ventana nace opaca o
/// transparente según el ajuste, así que pasar a «Plano» puede pedir un reinicio;
/// volver a «Textura» vale desde el siguiente vídeo.
class VideoSurfaceSettingTile extends StatefulWidget {
  const VideoSurfaceSettingTile(
      {super.key, required this.value, required this.onChanged});

  final String value;
  final FutureOr<void> Function(String) onChanged;

  @override
  State<VideoSurfaceSettingTile> createState() =>
      _VideoSurfaceSettingTileState();
}

class _VideoSurfaceSettingTileState extends State<VideoSurfaceSettingTile> {
  bool? _autoPlane;

  @override
  void initState() {
    super.initState();
    planeIsDefaultHere().then((v) {
      if (mounted) setState(() => _autoPlane = v);
    });
  }

  Future<void> _save(VideoSurfaceMode? mode) async {
    if (mode == null) return;
    await widget.onChanged(mode.name);
    final plane = mode == VideoSurfaceMode.plano ||
        mode == VideoSurfaceMode.auto && await planeIsDefaultHere();
    if (!plane || await MpvPlaneController.isAvailable() || !mounted) return;
    final loc = context.loc;
    final now = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.son_surface_label),
        content: Text(loc.son_surface_restart),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(loc.son_surface_restart_later)),
          FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, true),
              child: Text(loc.son_surface_restart_now)),
        ],
      ),
    );
    if (now ?? false) await VideoDecoderService.restartApp();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final auto = switch (_autoPlane) {
      null => loc.son_surface_auto,
      true => loc.dec_auto_resolved(loc.son_surface_plane),
      false => loc.dec_auto_resolved(loc.son_surface_texture),
    };
    return DropdownTileWidget<VideoSurfaceMode>(
      icon: Icons.tv,
      label: loc.son_surface_label,
      description: _autoPlane ?? false
          ? '${loc.son_surface_description} ${loc.son_surface_texture_risk}'
          : loc.son_surface_description,
      value: VideoSurfaceMode.parse(widget.value),
      items: [
        DropdownMenuItem(value: VideoSurfaceMode.auto, child: Text(auto)),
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
