import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/plane_hookup.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';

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
    final options = [
      (VideoSurfaceMode.auto, auto),
      (VideoSurfaceMode.plano, loc.son_surface_plane),
      (VideoSurfaceMode.textura, loc.son_surface_texture),
    ];
    final value = VideoSurfaceMode.parse(widget.value);
    final label = options.firstWhere((o) => o.$1 == value).$2;
    // En el teléfono no cabe al lado del nombre: va debajo.
    final tv = RensiFormFactor.of(context).isTv;
    return RensiListRow(
      title: loc.son_surface_label,
      value: tv ? label : null,
      // Donde el plano es lo normal, elegir textura tiene un precio: se dice aquí.
      subtitle: !tv
          ? label
          : _autoPlane ?? false
              ? loc.son_surface_texture_risk
              : null,
      subtitleLines: 3,
      onPressed: () async => _save(await remoteNavigable(context, () => showRensiChoice<VideoSurfaceMode>(
          context,
          title: loc.son_surface_label,
          options: options,
          current: value))),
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
