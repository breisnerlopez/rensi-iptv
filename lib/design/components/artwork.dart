import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/security/network_policy.dart';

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
    this.logoInset = 0,
    this.framed = false,
    this.compactFallback = false,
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

  /// Aire alrededor del logo en un hueco grande (un póster); con él, si falta la
  /// imagen se pinta el nombre y no solo la inicial.
  final double logoInset;

  /// La imagen puede no tener la forma del hueco (una carátula vertical en una
  /// tarjeta apaisada): se ve entera, sobre ella misma ampliada y desenfocada.
  final bool framed;

  /// Sin imagen, solo la inicial: el nombre ya se lee al lado.
  final bool compactFallback;

  /// Tope en píxeles del ancho decodificado (fondos: 960 en TV).
  final int maxDecodeWidth;

  /// Imagen ya resuelta (galería y tests).
  final ImageProvider? imageProvider;

  /// Aire bajo el título de la carátula tipográfica (insignias, progreso).
  final double titleInset;

  static const int _blurWidth = 12;

  Widget _compose(ImageProvider provider, ImageProvider soft) {
    if (framed && !logo) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image(
              image: soft,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true),
          ColoredBox(color: RensiColors.dark().scrim),
          Image(image: provider, fit: BoxFit.contain, gaplessPlayback: true),
        ],
      );
    }
    final image = Image(
      image: provider,
      fit: logo ? BoxFit.contain : fit,
      alignment: alignment,
    );
    return logoInset == 0
        ? image
        : Padding(
            padding: EdgeInsets.all(logoInset),
            child: SizedBox.expand(child: image));
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final fallback = RensiTitleArt(
        title: title,
        compact: compactFallback || logo && logoInset == 0 || circle,
        bottomInset: titleInset);
    Widget image;
    final provider = imageProvider;
    if (provider != null) {
      image = _compose(provider, provider);
    } else if (url == null || url!.trim().isEmpty) {
      image = fallback;
    } else {
      image = LayoutBuilder(builder: (context, box) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = box.maxWidth.isFinite ? box.maxWidth * dpr : 0.0;
        // La misma dirección para la imagen y su fondo: una sola descarga.
        final source = upgradeSecureService(url!.trim());
        return CachedNetworkImage(
          imageUrl: source,
          fit: logo ? BoxFit.contain : fit,
          alignment: alignment,
          imageBuilder: !framed && logoInset == 0
              ? null
              : (_, provider) => _compose(
                    provider,
                    // Decodificada a unos pocos píxeles y ampliada, ya es un
                    // desenfoque: no cuesta ningún filtro.
                    framed
                        ? ResizeImage(CachedNetworkImageProvider(source),
                            width: _blurWidth)
                        : provider,
                  ),
          memCacheWidth:
              w > 0 ? w.round().clamp(1, maxDecodeWidth) : maxDecodeWidth,
          fadeInDuration: RensiMotion.resolve(context, RensiMotion.image),
          fadeOutDuration: Duration.zero,
          // Mientras carga, el tinte sin título: el título apareciendo y
          // desapareciendo se leería como un parpadeo.
          placeholder: (_, __) =>
              RensiTitleArt(
                  title: title,
                  compact: compactFallback || logo && logoInset == 0,
                  showTitle: false),
          errorWidget: (_, __, ___) => fallback,
        );
      });
    }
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
