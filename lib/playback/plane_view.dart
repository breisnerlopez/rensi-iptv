import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show SubtitleViewConfiguration;
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';

/// Abre el hueco por el que se ve el plano: borra (pone transparente) lo que
/// las pantallas de debajo hayan pintado en este rectángulo.
///
/// Se borra en vez de exigir fondos transparentes porque el reproductor se abre
/// desde una decena de pantallas, cada una con su `Scaffold` negro: así ninguna
/// tiene que saber del plano, y toda la app sigue siendo opaca fuera de aquí.
/// Dentro de una capa con opacidad (la transición de entrada) no llega al fondo:
/// se ve negro hasta que termina, que es lo deseado.
class PlaneHole extends LeafRenderObjectWidget {
  const PlaneHole({super.key});

  @override
  RenderBox createRenderObject(BuildContext context) => _RenderPlaneHole();
}

class _RenderPlaneHole extends RenderBox {
  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) => context.canvas
      .drawRect(offset & size, Paint()..blendMode = BlendMode.clear);
}

/// Ocupa el sitio del widget `Video` cuando el vídeo va en el plano: el hueco y,
/// encima, los subtítulos de texto.
class PlaneVideoView extends StatefulWidget {
  const PlaneVideoView({
    super.key,
    required this.controller,
    required this.subtitles,
    this.fit = BoxFit.contain,
  });

  final MpvPlaneController controller;
  final SubtitleViewConfiguration subtitles;
  final BoxFit fit;

  @override
  State<PlaneVideoView> createState() => _PlaneVideoViewState();
}

class _PlaneVideoViewState extends State<PlaneVideoView> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.setFit(widget.fit));
  }

  @override
  void didUpdateWidget(PlaneVideoView old) {
    super.didUpdateWidget(old);
    if (old.fit != widget.fit || old.controller != widget.controller) {
      unawaited(widget.controller.setFit(widget.fit));
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          const PlaneHole(),
          PlaneSubtitles(
            lines: widget.controller.player.stream.subtitle,
            initial: widget.controller.player.state.subtitle,
            configuration: widget.subtitles,
          ),
        ],
      );
}

/// Subtítulos de texto sobre el plano, con el estilo elegido por el usuario y el
/// mismo escalado que `SubtitleView` de media_kit (que exige `VideoController`).
class PlaneSubtitles extends StatelessWidget {
  const PlaneSubtitles({
    super.key,
    required this.lines,
    required this.configuration,
    this.initial = const [],
  });

  final Stream<List<String>> lines;
  final List<String> initial;
  final SubtitleViewConfiguration configuration;

  @override
  Widget build(BuildContext context) {
    if (!configuration.visible) return const SizedBox.expand();
    return StreamBuilder<List<String>>(
      stream: lines,
      initialData: initial,
      builder: (context, snapshot) {
        final text = [
          for (final l in snapshot.data ?? const <String>[])
            if (l.trim().isNotEmpty) l.trim(),
        ].join('\n');
        if (text.isEmpty) return const SizedBox.expand();
        return LayoutBuilder(
          builder: (context, box) => IgnorePointer(
            child: Padding(
              padding: configuration.padding,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Text(
                  text,
                  style: configuration.style,
                  textAlign: configuration.textAlign,
                  textScaler: configuration.textScaler ??
                      TextScaler.linear(math.sqrt(
                          (box.maxWidth * box.maxHeight / (1920 * 1080))
                              .clamp(0.0, 1.0))),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
