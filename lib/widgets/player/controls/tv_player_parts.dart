// Piezas visuales compartidas por las capas del reproductor de TV.
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';

/// Colores que debe usar el contenido según tenga o no el foco: sobre la placa
/// crema, texto oscuro.
class TvTone {
  const TvTone(this.primary, this.secondary, this.accent);
  final Color primary;
  final Color secondary;
  final Color accent;

  static TvTone of(BuildContext context, {required bool focused, bool enabled = true}) {
    if (!enabled) {
      return TvTone(PlayerTokens.textDisabled, PlayerTokens.textDisabled,
          PlayerTokens.textDisabled);
    }
    return focused
        ? TvTone(PlayerTokens.onFocus, PlayerTokens.onFocus2,
            PlayerTokens.onFocusAccent(context))
        : TvTone(PlayerTokens.text, PlayerTokens.text2,
            PlayerTokens.accentText(context));
  }
}

/// Elemento enfocable: placa crema con el foco, sin mover ni escalar nada.
///
/// El foco lo decide `TvPlayerController`; aquí solo se pinta y se anuncia a los
/// servicios de accesibilidad.
class TvPlate extends StatelessWidget {
  const TvPlate({
    super.key,
    required this.focused,
    required this.child,
    this.onTap,
    this.enabled = true,
    this.semanticLabel,
    this.selected,
    this.color,
    this.radius = PlayerTokens.radius,
    this.shape = BoxShape.rectangle,
    this.width,
    this.height,
    this.padding = EdgeInsets.zero,
  });

  final bool focused;
  final bool enabled;
  final bool? selected;
  final Widget child;
  final VoidCallback? onTap;
  final String? semanticLabel;
  final Color? color;
  final double radius;
  final BoxShape shape;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      focusable: enabled,
      focused: focused,
      selected: selected,
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      onTap: enabled ? onTap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? onTap : null,
        child: Container(
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            color: focused
                ? PlayerTokens.focus
                : enabled
                    ? color ?? PlayerTokens.control
                    : PlayerTokens.controlDisabled,
            shape: shape,
            borderRadius:
                shape == BoxShape.circle ? null : BorderRadius.circular(radius),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Aparece con un fundido corto; al irse, desaparece sin animar.
class TvFadeIn extends StatelessWidget {
  const TvFadeIn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (RensiMotion.reduced(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: PlayerTokens.fade,
      builder: (_, v, child) => Opacity(opacity: v, child: child),
      child: child,
    );
  }
}

class TvBadge extends StatelessWidget {
  const TvBadge(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color ?? PlayerTokens.control,
        borderRadius: RensiRadius.badgeAll,
        border: color == null ? Border.all(color: PlayerTokens.hairline) : null,
      ),
      child: Text(text.toUpperCase(), style: PlayerTokens.badge),
    );
  }
}

/// Imagen de canal o episodio, decodificada al tamaño en que se pinta.
class TvThumb extends StatelessWidget {
  const TvThumb({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    required this.fallback,
    this.fit = BoxFit.cover,
  });
  final String url;
  final double width;
  final double height;
  final IconData fallback;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: PlayerTokens.placeholder,
      child: Center(
          child: Icon(fallback, size: height * 0.5, color: PlayerTokens.text2)),
    );
    return ClipRRect(
      borderRadius: RensiRadius.imageAll,
      child: SizedBox(
        width: width,
        height: height,
        child: url.startsWith('http')
            ? CachedNetworkImage(
                imageUrl: url,
                fit: fit,
                memCacheWidth:
                    (width * MediaQuery.devicePixelRatioOf(context)).round(),
                fadeInDuration: Duration.zero,
                fadeOutDuration: Duration.zero,
                placeholder: (_, __) => placeholder,
                errorWidget: (_, __, ___) => placeholder,
              )
            : placeholder,
      ),
    );
  }
}

/// «OK  Elegir» — ayuda discreta de una tecla.
class TvKeyHint extends StatelessWidget {
  const TvKeyHint(this.keyLabel, this.text, {super.key}) : icons = const [];
  const TvKeyHint.icons(this.icons, this.text, {super.key}) : keyLabel = '';
  final String keyLabel;
  final List<IconData> icons;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final icon in icons) Icon(icon, size: 16, color: PlayerTokens.text),
      if (keyLabel.isNotEmpty)
        Text(keyLabel,
            style: PlayerTokens.caption.copyWith(color: PlayerTokens.text)),
      const SizedBox(width: 4),
      Text(text, style: PlayerTokens.caption),
    ]);
  }
}

/// Texto con teclas de flecha (◀ ▶ ▲ ▼) dibujadas con los iconos de la app: en
/// la tipografía de la TV esos caracteres salen como emoji.
class TvKeyText extends StatelessWidget {
  const TvKeyText(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  static const _icons = {
    '◀': PlayerIcons.keyLeft,
    '▶': PlayerIcons.keyRight,
    '▲': PlayerIcons.keyUp,
    '▼': PlayerIcons.keyDown,
  };

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    text.replaceAll('\uFE0E', '').splitMapJoin(
      RegExp('[◀▶▲▼]'),
      onMatch: (m) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Icon(_icons[m[0]],
              size: (style.fontSize ?? 14) * 1.25, color: style.color),
        ));
        return '';
      },
      onNonMatch: (s) {
        if (s.isNotEmpty) spans.add(TextSpan(text: s));
        return '';
      },
    );
    return Text.rich(TextSpan(children: spans), style: style);
  }
}
