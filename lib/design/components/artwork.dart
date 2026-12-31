import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Imagen remota decodificada al tamaño al que se pinta, con la carátula
/// tipográfica ([RensiTitleArt]) cuando falta o falla. Rellena su hueco: dale
/// tamaño desde fuera.
class RensiArtwork extends StatelessWidget {
  const RensiArtwork({
    super.key,
    required this.url,
    required this.title,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.radius = RensiRadius.image,
    this.circle = false,
    this.logo = false,
    this.maxDecodeWidth = 960,
    this.imageProvider,
    this.titleInset = 0,
  });

  final String? url;

  /// Nombre de la obra; se pinta si no hay imagen.
  final String title;
  final BoxFit fit;
  final Alignment alignment;
  final double radius;
  final bool circle;

  /// Logo de canal: sin recorte, con aire, y las iniciales si falta.
  final bool logo;

  /// Tope en píxeles del ancho decodificado (fondos: 960 en TV).
  final int maxDecodeWidth;

  /// Imagen ya resuelta (galería y tests).
  final ImageProvider? imageProvider;

  /// Aire bajo el título de la carátula tipográfica (insignias, progreso).
  final double titleInset;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final fallback = RensiTitleArt(
        title: title, compact: logo || circle, bottomInset: titleInset);
    final provider = imageProvider;
    final address = url?.trim() ?? '';
    if (!circle &&
        !logo &&
        fit == BoxFit.cover &&
        (provider != null || address.isNotEmpty) &&
        ResponsiveHelper.isTenFoot(context)) {
      return _flat(context, c, fallback, provider, address);
    }
    Widget image;
    if (provider != null) {
      image = Image(image: provider, fit: fit, alignment: alignment);
    } else if (url == null || url!.trim().isEmpty) {
      image = fallback;
    } else {
      image = LayoutBuilder(builder: (context, box) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = box.maxWidth.isFinite ? box.maxWidth * dpr : 0.0;
        return CachedNetworkImage(
          imageUrl: url!.trim(),
          fit: logo ? BoxFit.contain : fit,
          alignment: alignment,
          memCacheWidth:
              w > 0 ? w.round().clamp(1, maxDecodeWidth) : maxDecodeWidth,
          fadeInDuration: RensiMotion.resolve(context, RensiMotion.image),
          fadeOutDuration: Duration.zero,
          // Mientras carga, el tinte sin título: el título apareciendo y
          // desapareciendo se leería como un parpadeo.
          placeholder: (_, __) =>
              RensiTitleArt(title: title, compact: logo, showTitle: false),
          errorWidget: (_, __, ___) => fallback,
        );
      });
    }
    return _framed(c, image);
  }

  /// En TV la imagen se dibuja ya redondeada: sin recorte, sin capa de fundido y
  /// sin trazo. Con treinta carátulas a la vista, eso son treinta máscaras y
  /// treinta trazos menos en cada cuadro.
  Widget _flat(BuildContext context, RensiColors c, Widget fallback,
          ImageProvider? provider, String address) =>
      LayoutBuilder(builder: (context, box) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = box.maxWidth.isFinite ? (box.maxWidth * dpr).round() : 0;
        return Image(
          image: provider ??
              ResizeImage.resizeIfNeeded(
                  w > 0 ? w.clamp(1, maxDecodeWidth) : maxDecodeWidth,
                  null,
                  CachedNetworkImageProvider(address)),
          fit: fit,
          alignment: alignment,
          filterQuality: FilterQuality.low,
          excludeFromSemantics: true,
          errorBuilder: (_, __, ___) => _framed(c, fallback),
          frameBuilder: (_, child, frame, __) {
            if (child is! RawImage) return child; // el hueco de error
            if (child.image == null) {
              return _framed(
                  c, RensiTitleArt(title: title, showTitle: false));
            }
            return _RoundedImage(child,
                radius: radius,
                edge: Color.alphaBlend(c.hairline, c.surface2));
          },
        );
      });

  Widget _framed(RensiColors c, Widget image) {
    // Recorte de rectángulo redondeado y no de trazado (el de `Container` con
    // `ShapeDecoration`): con treinta carátulas a la vista, Impeller tenía que
    // teselar treinta trazados por cuadro.
    return Container(
      foregroundDecoration: ShapeDecoration(
        shape: circle
            ? CircleBorder(side: BorderSide(color: c.hairline))
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius),
                side: BorderSide(color: c.hairline),
              ),
      ),
      child: circle
          ? ClipOval(child: ColoredBox(color: c.surface2, child: image))
          : ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: ColoredBox(color: c.surface2, child: image)),
    );
  }
}

/// Carátula tipográfica: tinte estable por título, la inicial enorme al 12 % y
/// el nombre abajo. Un carril sin carátulas sigue pareciendo un catálogo.
class RensiTitleArt extends StatelessWidget {
  const RensiTitleArt({
    super.key,
    required this.title,
    this.compact = false,
    this.showTitle = true,
    this.bottomInset = 0,
  });

  final String title;

  /// Solo la inicial (logos, reparto, miniaturas pequeñas).
  final bool compact;
  final bool showTitle;
  final double bottomInset;

  static const List<Color> tints = [
    Color(0xFF3A2219),
    Color(0xFF33291A),
    Color(0xFF1F2B26),
    Color(0xFF232838),
    Color(0xFF33202B),
    Color(0xFF2B2622),
  ];

  /// `hashCode` de String no es estable entre ejecuciones: se suma a mano.
  static Color tintOf(String title) {
    var h = 0;
    for (final u in title.codeUnits) {
      h = (h * 31 + u) & 0x3fffffff;
    }
    return tints[h % tints.length];
  }

  @override
  Widget build(BuildContext context) {
    final text = RensiColors.dark().text;
    final clean = title.trim();
    final initial = clean.isEmpty ? '' : clean.characters.first.toUpperCase();
    return ColoredBox(
      color: tintOf(clean),
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth.isFinite ? box.maxWidth : 110.0;
        final h = box.maxHeight.isFinite ? box.maxHeight : w * 1.5;
        final t = RensiType.of(context);
        // La inicial es dibujo, no texto: no crece con el tamaño de letra.
        final glyph = (compact ? h * 0.5 : h * 0.62).clamp(8.0, 400.0);
        final small = w < 90;
        final nameStyle =
            (small ? t.label : t.bodyLarge).weight(600).copyWith(
                  fontFamily: t.title.fontFamily,
                  color: text,
                );
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: ExcludeSemantics(
                child: FittedBox(
                  fit: BoxFit.none,
                  alignment: compact
                      ? Alignment.center
                      : AlignmentDirectional.topEnd,
                  clipBehavior: Clip.hardEdge,
                  child: Text(
                    initial,
                    textScaler: TextScaler.noScaling,
                    style: t.display.copyWith(
                      fontSize: glyph,
                      height: 1,
                      color: text.withValues(alpha: compact ? 0.6 : 0.12),
                    ),
                  ),
                ),
              ),
            ),
            if (!compact && showTitle)
              PositionedDirectional(
                start: RensiSpace.s2,
                end: RensiSpace.s2,
                bottom: RensiSpace.s2 + bottomInset,
                child: Text(
                  clean,
                  maxLines: h < 100 ? 2 : 4,
                  overflow: TextOverflow.ellipsis,
                  // El nombre ya se lee debajo: aquí no crece hasta partirse.
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.15),
                  style: nameStyle,
                ),
              ),
          ],
        );
      }),
    );
  }
}

/// La imagen de [source] pintada como relleno de un rectángulo redondeado.
class _RoundedImage extends RawImage {
  _RoundedImage(RawImage source, {required this.radius, required this.edge})
      : super(
          image: source.image,
          fit: source.fit,
          alignment: source.alignment,
          filterQuality: source.filterQuality,
        );

  final double radius;

  /// Filo de 1 dp: un relleno debajo, no un trazo encima.
  final Color edge;

  @override
  RenderImage createRenderObject(BuildContext context) => _RenderRoundedImage(
        image: image?.clone(),
        fit: fit,
        alignment: alignment,
        filterQuality: filterQuality,
        radius: radius,
        edge: edge,
      );

  @override
  void updateRenderObject(BuildContext context, RenderImage renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderRoundedImage)
      ..radius = radius
      ..edge = edge;
  }
}

class _RenderRoundedImage extends RenderImage {
  _RenderRoundedImage({
    super.image,
    super.fit,
    super.alignment,
    super.filterQuality,
    required double radius,
    required Color edge,
  })  : _radius = radius,
        _edge = edge;

  double _radius;
  set radius(double v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  Color _edge;
  set edge(Color v) {
    if (v == _edge) return;
    _edge = v;
    markNeedsPaint();
  }

  @override
  void performLayout() => size = constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    final picture = image;
    if (picture == null || size.isEmpty) return;
    final all = offset & size;
    final pixels =
        Size(picture.width.toDouble(), picture.height.toDouble());
    final cut = applyBoxFit(BoxFit.cover, pixels, size).source;
    final from = alignment.resolve(null).inscribe(cut, Offset.zero & pixels);
    final scale = size.width / from.width;
    final shader = ui.ImageShader(
      picture,
      TileMode.clamp,
      TileMode.clamp,
      (Matrix4.identity()
            ..translateByDouble(all.left - from.left * scale,
                all.top - from.top * scale, 0, 1)
            ..scaleByDouble(scale, scale, 1, 1))
          .storage,
      filterQuality: filterQuality,
    );
    context.canvas
      ..drawRRect(RRect.fromRectAndRadius(all, Radius.circular(_radius)),
          Paint()..color = _edge)
      ..drawRRect(
          RRect.fromRectAndRadius(
              all.deflate(1), Radius.circular(_radius - 1)),
          Paint()..shader = shader);
    shader.dispose();
  }
}
