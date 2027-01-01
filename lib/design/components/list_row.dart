import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/components/marquee.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';

/// Fila de lista, de ajuste o de categoría. TV 44 / 60 con [subtitle];
/// móvil 56 / 72.
class RensiListRow extends StatelessWidget {
  const RensiListRow({
    super.key,
    required this.title,
    required this.onPressed,
    this.subtitle,
    this.icon,
    this.leading,
    this.value,
    this.trailing,
    this.chevron = false,
    this.selected = false,
    this.destructive = false,
    this.enabled = true,
    this.onLongPress,
    this.onFocusChange,
    this.onKeyEvent,
    this.autofocus = false,
    this.focusNode,
    this.fill,
    this.reveal = const RensiReveal.minimal(),
    this.semanticValue,
    this.subtitleLines = 1,
    this.largeSubtitle = false,
    this.oneLine = false,
    this.titleLines = 1,
  });

  /// Interruptor: OK lo cambia.
  RensiListRow.toggle({
    super.key,
    required this.title,
    required bool on,
    required ValueChanged<bool>? onChanged,
    this.subtitle,
    this.icon,
    this.onFocusChange,
    this.autofocus = false,
    this.focusNode,
    this.fill,
    this.reveal = const RensiReveal.minimal(),
    this.semanticValue,
    this.subtitleLines = 1,
  })  : largeSubtitle = false,
        oneLine = false,
        titleLines = 1,
        onPressed = onChanged == null ? null : (() => onChanged(!on)),
        enabled = onChanged != null,
        leading = null,
        value = null,
        trailing = RensiSwitchMark(on: on),
        chevron = false,
        selected = false,
        destructive = false,
        onLongPress = null,
        onKeyEvent = null;

  /// Opción de una lista excluyente (radio).
  RensiListRow.radio({
    super.key,
    required this.title,
    required bool on,
    required this.onPressed,
    this.subtitle,
    this.value,
    this.onFocusChange,
    this.autofocus = false,
    this.focusNode,
    this.fill,
    this.reveal = const RensiReveal.minimal(),
    this.semanticValue,
  })  : subtitleLines = 1,
        largeSubtitle = false,
        oneLine = false,
        titleLines = 1,
        enabled = onPressed != null,
        icon = null,
        leading = RensiRadioMark(on: on),
        trailing = null,
        chevron = false,
        selected = on,
        destructive = false,
        onLongPress = null,
        onKeyEvent = null;

  /// Valor numérico: IZQUIERDA y DERECHA lo cambian; se ven ‹ ›. En táctil las
  /// flechas son botones. [onStep] recibe −1 o +1.
  RensiListRow.stepper({
    super.key,
    required this.title,
    required String this.value,
    required ValueChanged<int> onStep,
    this.onPressed,
    this.subtitle,
    this.icon,
    this.onFocusChange,
    this.autofocus = false,
    this.focusNode,
    this.fill,
    this.reveal = const RensiReveal.minimal(),
  })  : subtitleLines = 1,
        largeSubtitle = false,
        oneLine = false,
        titleLines = 1,
        enabled = true,
        semanticValue = value,
        leading = null,
        trailing = _Stepper(value: value, onStep: onStep),
        chevron = false,
        selected = false,
        destructive = false,
        onLongPress = null,
        onKeyEvent = ((node, event) {
          final step = switch (event.logicalKey) {
            LogicalKeyboardKey.arrowLeft => -1,
            LogicalKeyboardKey.arrowRight => 1,
            _ => 0,
          };
          if (step == 0) return KeyEventResult.ignored;
          // De derecha a izquierda, «más» queda a la izquierda.
          final context = node.context;
          final rtl = context != null &&
              Directionality.of(context) == TextDirection.rtl;
          if (event is! KeyUpEvent) onStep(rtl ? -step : step);
          return KeyEventResult.handled;
        });

  final String title;
  final VoidCallback? onPressed;
  final String? subtitle;

  /// Más de una cuando el texto explica un fallo: cortado no sirve.
  final int subtitleLines;

  /// El texto de ayuda decide la elección (alta de una fuente): un escalón más.
  final bool largeSubtitle;

  /// La lista fija el alto de la fila (`itemExtent`): nada de crecer.
  final bool oneLine;

  /// Líneas del título. Con más de una no se desplaza al enfocarlo: se parte.
  final int titleLines;
  final IconData? icon;

  /// En lugar de [icon]: logo, radio…
  final Widget? leading;

  /// Texto a la derecha, en tono secundario.
  final String? value;
  final Widget? trailing;
  final bool chevron;

  /// «Estás aquí»: barra de brasa y texto en negrita.
  final bool selected;
  final bool destructive, enabled, autofocus;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final FocusOnKeyEventCallback? onKeyEvent;
  final FocusNode? focusNode;
  final Color? fill;
  final RensiReveal reveal;
  final String? semanticValue;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return RensiFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: enabled,
      onPressed: onPressed,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      onKeyEvent: onKeyEvent,
      selected: selected,
      showEmber: leading is! RensiRadioMark,
      fill: fill,
      reveal: reveal,
      semanticLabel: [title, subtitle, value ?? semanticValue]
          .whereType<String>()
          .join(', '),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            minHeight: subtitle == null ? m.rowHeight : m.rowHeightTall),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: m.rowPadding, vertical: RensiSpace.s2),
          child: Builder(builder: (context) {
            final tone = RensiTone.of(context);
            final color = destructive && enabled
                ? (tone.onPlate ? c.errorInk : c.errorText)
                : tone.primary;
            final strong = selected || tone.onPlate;
            final base = m.isTv ? t.body : t.bodyLarge;
            final style =
                (strong ? base.weight(700) : base).copyWith(color: color);
            return LayoutBuilder(builder: (context, box) => Row(
              children: [
                if (leading != null)
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.only(end: RensiSpace.s3),
                    child: leading,
                  )
                else if (icon != null)
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.only(end: RensiSpace.s3),
                    child: Icon(icon, size: m.iconSize, color: color),
                  ),
                Expanded(
                  child: ExcludeSemantics(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Con el mando, lo que no cabe se desplaza al
                        // enfocarlo; al tacto no hay foco: pasa a otra línea.
                        if (titleLines > 1)
                          Text(title,
                              maxLines: titleLines,
                              overflow: TextOverflow.ellipsis,
                              style: style)
                        else if (m.isTv || oneLine)
                          RensiMarquee(
                            title,
                            active: tone.focused && subtitle == null,
                            style: style,
                          )
                        else
                          Text(title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: style),
                        if (subtitle != null)
                          Text(subtitle!,
                              maxLines: m.isTv || oneLine
                                  ? subtitleLines
                                  : math.max(subtitleLines, 3),
                              overflow: TextOverflow.ellipsis,
                              style:
                                  (largeSubtitle ? t.label : t.caption)
                                      .copyWith(color: tone.secondary)),
                      ],
                    ),
                  ),
                ),
                if (value != null && trailing == null)
                  ConstrainedBox(
                    // El valor nunca se come más de media fila.
                    constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                          start: RensiSpace.s3),
                      child: ExcludeSemantics(
                        child: Text(value!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: (m.isTv ? t.label : t.body)
                                .copyWith(color: tone.secondary)),
                      ),
                    ),
                  ),
                if (trailing != null)
                  ConstrainedBox(
                    // Un ajuste con valor largo («Automático (recomendado)») se
                    // corta con «…»; en móvil sus flechas ya ocupan 96.
                    constraints: BoxConstraints(
                        maxWidth: box.maxWidth * (m.isTv ? 0.5 : 0.6)),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                          start: RensiSpace.s3),
                      child: trailing,
                    ),
                  ),
                if (chevron)
                  Icon(RensiIcons.chevronEnd,
                      size: m.iconSize, color: tone.secondary),
              ],
            ));
          }),
        ),
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onStep});
  final String value;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    final tone = RensiTone.of(context);
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    Widget arrow(IconData icon, int step) => m.isTv
        ? Icon(icon,
            size: 20,
            color: tone.focused ? tone.primary : tone.secondary)
        : IconButton(
            onPressed: () => onStep(step),
            icon: Icon(icon, color: tone.primary),
          );
    // Para el lector de pantalla es un solo control que sube y baja (el valor va
    // en la etiqueta de la fila), no dos flechas sin nombre.
    return Semantics(
      slider: true,
      onIncrease: () => onStep(1),
      onDecrease: () => onStep(-1),
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            arrow(RensiIcons.chevronStart, -1),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48),
                child: ExcludeSemantics(
                  child: Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: (m.isTv ? t.label : t.body)
                          .copyWith(color: tone.secondary)),
                ),
              ),
            ),
            arrow(RensiIcons.chevronEnd, 1),
          ],
        ),
      ),
    );
  }
}

/// Grupo de filas: título en acento y contenedor `surface2` de radio 14.
/// [flat]: las filas van directas sobre el fondo, como en Ajustes.
class RensiRowGroup extends StatelessWidget {
  const RensiRowGroup(
      {super.key, required this.children, this.title, this.flat = false});

  final String? title;
  final bool flat;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final pad = RensiMetrics.of(context).rowPadding;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: flat
                ? EdgeInsetsDirectional.fromSTEB(
                    pad, RensiSpace.s4, pad, RensiSpace.s1)
                : const EdgeInsetsDirectional.only(
                    start: RensiSpace.s3, bottom: RensiSpace.s2),
            child: Semantics(
              header: true,
              child: Text(title!.toUpperCase(),
                  semanticsLabel: title,
                  style: t.caption.weight(700).copyWith(color: c.accentText)),
            ),
          ),
        if (flat)
          ...children
        else
          DecoratedBox(
            decoration: BoxDecoration(
                color: c.surface2, borderRadius: RensiRadius.containerAll),
            child: Padding(
              padding: const EdgeInsets.all(RensiSpace.s1),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children),
            ),
          ),
      ],
    );
  }
}

/// Dibujo de un interruptor (sin foco propio): lo maneja la fila.
class RensiSwitchMark extends StatelessWidget {
  const RensiSwitchMark({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final tone = RensiTone.of(context);
    final tv = RensiFormFactor.of(context).isTv;
    final size = tv ? const Size(36, 20) : const Size(52, 32);
    final thumb = tv ? 16.0 : 24.0;
    final gap = (size.height - thumb) / 2;
    final (track, knob) = tone.onPlate
        ? (on ? (tone.accent, c.focus) : (c.focusTrackOff, tone.secondary))
        : (on ? (c.accent, c.onAccent) : (c.surface3, c.text3));
    return Semantics(
      toggled: on,
      child: Container(
        width: size.width,
        height: size.height,
        padding: EdgeInsets.all(gap),
        decoration: BoxDecoration(
          color: track,
          borderRadius: RensiRadius.fullAll,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: RensiRadius.fullAll,
          border: on || tone.onPlate ? null : Border.all(color: c.hairline2),
        ),
        child: AnimatedAlign(
          duration: RensiMotion.resolve(context, RensiMotion.fade),
          curve: RensiMotion.enter,
          alignment: on
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Container(
            width: thumb,
            height: thumb,
            decoration: BoxDecoration(color: knob, shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// Dibujo de un radio (sin foco propio).
class RensiRadioMark extends StatelessWidget {
  const RensiRadioMark({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final tone = RensiTone.of(context);
    final s = RensiFormFactor.of(context).isTv ? 20.0 : 24.0;
    final color = on
        ? (tone.onPlate ? tone.accent : c.accent)
        : tone.secondary;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: on,
      child: Container(
        width: s,
        height: s,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: color, width: 2),
        ),
        child: on
            ? Container(
                width: s / 2,
                height: s / 2,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              )
            : null,
      ),
    );
  }
}
