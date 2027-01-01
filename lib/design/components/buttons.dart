import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

enum RensiButtonStyle { primary, secondary, text, destructive }

/// Botón de Rensi. UN solo primario por pantalla (es el relleno terracota).
/// Enfocado en TV, cualquiera pasa a placa crema.
class RensiButton extends StatelessWidget {
  const RensiButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.style = RensiButtonStyle.secondary,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.autofocus = false,
    this.focusNode,
    this.expand = false,
    this.compact = false,
    this.selected = false,
    this.onLongPress,
    this.reveal = const RensiReveal.minimal(),
    this.maxLines = 1,
  });

  const RensiButton.primary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.autofocus = false,
    this.focusNode,
    this.expand = false,
    this.compact = false,
    this.onLongPress,
    this.reveal = const RensiReveal.minimal(),
    this.maxLines = 1,
  })  : style = RensiButtonStyle.primary,
        selected = false;

  /// Sin relleno: «Ver todo», «Ver detalles».
  const RensiButton.text({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.autofocus = false,
    this.focusNode,
    this.expand = false,
    this.compact = false,
    this.onLongPress,
    this.reveal = const RensiReveal.minimal(),
    this.maxLines = 1,
  })  : style = RensiButtonStyle.text,
        selected = false;

  const RensiButton.destructive({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.autofocus = false,
    this.focusNode,
    this.expand = false,
    this.compact = false,
    this.onLongPress,
    this.reveal = const RensiReveal.minimal(),
    this.maxLines = 1,
  })  : style = RensiButtonStyle.destructive,
        selected = false;

  final String label;

  /// Null = deshabilitado: el foco lo salta.
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final RensiButtonStyle style;
  final IconData? icon, trailingIcon;

  /// Cambia el texto por tres puntos sin cambiar el ancho. Conserva el foco.
  final bool loading;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Ocupa todo el ancho disponible (móvil).
  final bool expand;

  /// 32 de alto en TV en vez de 44 (barras y cabeceras).
  final bool compact;

  /// Activado («En mi lista»): texto e icono en acento.
  final bool selected;
  final RensiReveal reveal;

  /// En un diálogo o una columna estrecha, el texto largo pasa a otra línea.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final (fill, tone) = _rest(c);
    final small = compact && m.isTv;
    final height = small ? 32.0 : m.buttonHeight;
    final text = (small ? t.label : t.bodyLarge).weight(600);
    final pad = style == RensiButtonStyle.text
        ? RensiSpace.s3
        : (small ? RensiSpace.s3 : RensiSpace.s4);

    return RensiFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: onPressed != null,
      onPressed: loading ? () {} : onPressed,
      onLongPress: onLongPress,
      fill: fill,
      tone: tone,
      reveal: reveal,
      semanticLabel: loading
          ? [label, AppLocalizations.of(context)?.dis_loading]
              .whereType<String>()
              .join(', ')
          : label,
      selected: selected,
      showEmber: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height, minWidth: height),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: pad, vertical: small ? 5 : 8),
          child: Builder(builder: (context) {
            final tone = RensiTone.of(context);
            final color =
                selected && !tone.onPlate ? tone.accent : tone.primary;
            final row = Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                        end: RensiSpace.s2),
                    child: Icon(icon, size: 20, color: color),
                  ),
                Flexible(
                  child: ExcludeSemantics(
                    child: Text(label,
                        maxLines: maxLines,
                        textAlign: maxLines > 1 ? TextAlign.center : null,
                        overflow: TextOverflow.ellipsis,
                        style: text.copyWith(color: color)),
                  ),
                ),
                if (trailingIcon != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 2),
                    child: Icon(trailingIcon,
                        size: small ? 18 : 20, color: color),
                  ),
              ],
            );
            // Con `widthFactor` el botón mide su contenido, no todo el hueco.
            return Center(
              widthFactor: expand ? null : 1,
              heightFactor: 1,
              child: loading
                  ? Stack(alignment: Alignment.center, children: [
                      Visibility.maintain(visible: false, child: row),
                      RensiLoadingDots(color: color),
                    ])
                  : row,
            );
          }),
        ),
      ),
    );
  }

  (Color?, RensiToneData?) _rest(RensiColors c) {
    RensiToneData ink(Color on) => RensiToneData(
          primary: on,
          secondary: on,
          tertiary: on,
          accent: on,
          gold: on,
          focused: false,
          onPlate: false,
        );
    return switch (style) {
      RensiButtonStyle.primary => (c.accentInk, ink(c.onAccent)),
      RensiButtonStyle.secondary => (c.surface2, null),
      RensiButtonStyle.text => (
          null,
          RensiToneData(
            primary: c.text2,
            secondary: c.text2,
            tertiary: c.text3,
            accent: c.accentText,
            gold: c.gold,
            focused: false,
            onPlate: false,
          )
        ),
      RensiButtonStyle.destructive => (c.errorInk, ink(Colors.white)),
    };
  }
}

/// Botón de solo icono, cuadrado: 44 en TV, 48 en móvil. [label] es obligatorio
/// (lector de pantalla). Con [circle], el de reproducir/pausa.
class RensiIconButton extends StatelessWidget {
  const RensiIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.onLongPress,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.circle = false,
    this.size,
    this.iconSize,
    this.fill,
    this.filled = true,
    this.reveal = const RensiReveal.minimal(),
    this.onFocusChange,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed, onLongPress;
  final bool selected, autofocus, circle;
  final FocusNode? focusNode;
  final double? size, iconSize;

  /// Relleno en reposo; por defecto `surface2`. Sobre vídeo: `controlOverVideo`.
  final Color? fill;
  final bool filled;
  final RensiReveal reveal;
  final ValueChanged<bool>? onFocusChange;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final s = size ?? m.buttonHeight;
    return RensiFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: onPressed != null,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      semanticLabel: label,
      selected: selected,
      showEmber: false,
      circle: circle,
      fill: filled ? (fill ?? c.surface2) : null,
      reveal: reveal,
      child: SizedBox.square(
        dimension: s,
        child: Builder(builder: (context) {
          final tone = RensiTone.of(context);
          return Icon(icon,
              size: iconSize ?? (m.isTv ? 22 : 24),
              color:
                  selected && !tone.onPlate ? tone.accent : tone.primary);
        }),
      ),
    );
  }
}

/// Tres puntos que laten en opacidad (carga dentro de un botón).
class RensiLoadingDots extends StatefulWidget {
  const RensiLoadingDots({super.key, this.color});
  final Color? color;
  @override
  State<RensiLoadingDots> createState() => _RensiLoadingDotsState();
}

class _RensiLoadingDotsState extends State<RensiLoadingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: RensiMotion.skeleton);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (RensiMotion.reduced(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size(28, 6),
        painter:
            _DotsPainter(_c, widget.color ?? RensiTone.of(context).primary),
      );
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 3; i++) {
      final phase = (t.value - i * 0.18) % 1.0;
      final a = 0.35 + 0.65 * (1 - (phase * 2 - 1).abs());
      canvas.drawCircle(Offset(3 + i * 11, size.height / 2), 3,
          Paint()..color = color.withValues(alpha: a * color.a));
    }
  }

  @override
  bool shouldRepaint(_DotsPainter o) => o.color != color;
}

/// Píldora de filtro, género o categoría. 32 en TV, 36 en móvil (con objetivo
/// táctil de 48).
class RensiPill extends StatelessWidget {
  const RensiPill({
    super.key,
    required this.label,
    required this.onPressed,
    this.selected = false,
    this.icon,
    this.count,
    this.autofocus = false,
    this.focusNode,
    this.onFocusChange,
    this.reveal = const RensiReveal.minimal(),
    this.dense = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool selected, autofocus;

  /// Menos aire a los lados, para una tira que debe caber entera.
  final bool dense;
  final IconData? icon;

  /// Número a la derecha, en tono secundario.
  final String? count;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final RensiReveal reveal;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    // Seleccionado: en móvil, inversión completa; en TV, relleno y acento (la
    // inversión clara se confundiría con el foco).
    final inverted = selected && !m.isTv;
    final pill = RensiFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: onPressed != null,
      onPressed: onPressed,
      onFocusChange: onFocusChange,
      reveal: reveal,
      selected: selected,
      showEmber: false,
      radius: RensiRadius.full,
      semanticLabel: [label, count].whereType<String>().join(', '),
      fill: inverted ? c.text : (selected ? c.surface3 : c.surface2),
      tone: inverted
          ? RensiToneData(
              primary: c.bg,
              secondary: c.bg,
              tertiary: c.bg,
              accent: c.bg,
              gold: c.bg,
              focused: false,
              onPlate: false,
            )
          : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: m.chipHeight),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: dense ? 12 : 14, vertical: 4),
          child: Builder(builder: (context) {
            final tone = RensiTone.of(context);
            final color = selected && m.isTv && !tone.onPlate
                ? tone.accent
                : tone.primary;
            return Center(
              widthFactor: 1,
              heightFactor: 1,
              child: ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: Icon(icon, size: 18, color: color),
                      ),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.label.weight(600).copyWith(color: color)),
                    ),
                    if (count != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 6),
                        child: Text(count!,
                            style: t.label.copyWith(color: tone.secondary)),
                      ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
    if (m.isTv) return pill;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: m.minTarget),
      child: Center(widthFactor: 1, heightFactor: 1, child: pill),
    );
  }
}
