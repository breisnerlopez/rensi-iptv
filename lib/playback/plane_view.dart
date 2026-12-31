import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show SubtitleViewConfiguration;
import 'package:rensi_iptv/playback/image_subtitles.dart';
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
    this.subtitleLift,
    this.pauseInBackground = true,
    this.resumeOnReturn = true,
  });

  final MpvPlaneController controller;
  final SubtitleViewConfiguration subtitles;
  final BoxFit fit;

  /// Cuánto suben los subtítulos mientras los controles ocupan la parte baja.
  final ValueListenable<double>? subtitleLift;

  /// Al salir a INICIO: pausar y seguir al volver (lo que hacía `Video`). Con
  /// `false` sigue sonando sin imagen.
  final bool pauseInBackground;

  /// Falso cuando quien lo coloca ya reanuda al volver: aquí se haría antes de
  /// saber si hay que pedir el PIN.
  final bool resumeOnReturn;

  @override
  State<PlaneVideoView> createState() => _PlaneVideoViewState();
}

class _PlaneVideoViewState extends State<PlaneVideoView>
    with WidgetsBindingObserver {
  static final ValueNotifier<double> _noLift = ValueNotifier(0);
  bool _resume = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(widget.controller.setFit(widget.fit));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final player = widget.controller.player;
    // `paused` y no `hidden`: este último se emite también en el camino de vuelta.
    if (state == AppLifecycleState.paused && widget.pauseInBackground) {
      _resume = widget.resumeOnReturn && player.state.playing;
      unawaited(player.pause());
    } else if (state == AppLifecycleState.resumed && _resume) {
      _resume = false;
      unawaited(player.play());
    }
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
          if (widget.controller.imageSubtitles case final images?)
            ImageSubtitleView(
                picture: images.picture, lift: widget.subtitleLift),
          ValueListenableBuilder<double>(
            valueListenable: widget.subtitleLift ?? _noLift,
            builder: (_, lift, child) => Padding(
                padding: EdgeInsets.only(bottom: lift), child: child),
            child: PlaneSubtitles(
              lines: widget.controller.player.stream.subtitle,
              initial: widget.controller.player.state.subtitle,
              configuration: widget.subtitles,
            ),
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
