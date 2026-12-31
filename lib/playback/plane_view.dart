import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart'
    show SubtitleViewConfiguration;
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';

/// Cuántas pantallas piden ahora mismo ver el plano a través de Flutter.
final ValueNotifier<int> planeHoles = ValueNotifier(0);

/// Fondo opaco de toda la app mientras nadie muestre el plano.
///
/// Con la vista de Flutter transparente, cualquier pantalla que deje un píxel
/// sin pintar enseñaría lo que hay detrás. Puesto una vez alrededor del
/// navegador (`MaterialApp.builder`), lo garantiza para todas las rutas, las
/// de hoy y las futuras.
class PlaneBackdrop extends StatelessWidget {
  const PlaneBackdrop({super.key, required this.child, this.color = Colors.black});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: planeHoles,
        // Mismo árbol en los dos casos: solo cambia el color, la app no se rehace.
        builder: (_, holes, child) => ColoredBox(
          color: holes > 0 ? Colors.transparent : color,
          child: child,
        ),
        child: child,
      );
}

/// Ocupa el sitio del widget `Video` cuando el vídeo va en el plano: no pinta
/// nada (es el hueco) salvo los subtítulos de texto.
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
    // Fuera de la fase de construcción: el fondo que escucha está más arriba.
    WidgetsBinding.instance.addPostFrameCallback((_) => planeHoles.value++);
  }

  @override
  void didUpdateWidget(PlaneVideoView old) {
    super.didUpdateWidget(old);
    if (old.fit != widget.fit || old.controller != widget.controller) {
      unawaited(widget.controller.setFit(widget.fit));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => planeHoles.value--);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.expand(
        child: PlaneSubtitles(
          lines: widget.controller.player.stream.subtitle,
          initial: widget.controller.player.state.subtitle,
          configuration: widget.subtitles,
        ),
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
