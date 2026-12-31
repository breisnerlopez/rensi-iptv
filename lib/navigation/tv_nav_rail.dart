import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/navigation/app_section.dart';

/// Una entrada del raíl: la fuente activa, Buscar o una sección.
@immutable
class RailEntry {
  const RailEntry({
    required this.id,
    required this.label,
    required this.onSelect,
    this.icon,
    this.initial,
    this.hint,
    this.selected = false,
  });

  /// `'source'`, `'search'` o un [AppSection].
  final Object id;
  final String label;
  final VoidCallback onSelect;
  final IconData? icon;

  /// Letra en lugar de icono (la fuente activa).
  final String? initial;

  /// Segunda línea para lectores de pantalla.
  final String? hint;

  /// «Estás aquí»: barra de brasa.
  final bool selected;

  String get keyName => switch (id) {
        final AppSection s => s.name,
        _ => '$id',
      };
}

/// Raíl lateral.
///
/// En TV ocupa siempre lo mismo, con los iconos dentro del margen del 5 %; al
/// recibir el foco se despliega POR ENCIMA
/// del contenido, que no se mueve. En tableta mide 72, con rótulo bajo cada
/// icono, y no se despliega.
///
/// Mover el foco por el raíl no cambia de sección: solo OK. Y el foco no se
/// escapa por arriba, por abajo ni por el lado de fuera.
class TvNavRail extends StatelessWidget {
  const TvNavRail({
    super.key,
    required this.head,
    required this.entries,
    required this.footer,
    required this.nodeFor,
    required this.expanded,
    required this.expandable,
    required this.onExit,
  });

  final RailEntry head;
  final List<RailEntry> entries;
  final RailEntry footer;
  final FocusNode Function(Object id) nodeFor;
  final bool expanded;
  final bool expandable;

  /// El usuario pulsa hacia el contenido.
  final VoidCallback onExit;

  static const double width = RensiPanelWidth.rail;
  static const double expandedWidth = RensiPanelWidth.railExpanded;
  static const double tabletWidth = 72;

  /// Del borde de la pantalla a la fila y, dentro de ella, hasta el icono: 48 dp
  /// en total, el 5 % que un panel puede comerse.
  static const double _tvLead = 40;
  static const double _tvInset = 8;

  static const double _box = 40;
  static const double _step = 48;

  List<RailEntry> get _all => [head, ...entries, footer];

  KeyEventResult _onKey(BuildContext context, FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final outward =
        rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
    final inward =
        rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
    if (key == inward) {
      if (event is KeyDownEvent) onExit();
      return KeyEventResult.handled;
    }
    if (key == outward) return KeyEventResult.handled;
    final delta = key == LogicalKeyboardKey.arrowDown
        ? 1
        : key == LogicalKeyboardKey.arrowUp
            ? -1
            : 0;
    if (delta == 0) return KeyEventResult.ignored;
    final all = _all;
    final at = all.indexWhere((e) => nodeFor(e.id).hasPrimaryFocus);
    final to = at + delta;
    if (at >= 0 && to >= 0 && to < all.length) {
      nodeFor(all[to].id).requestFocus();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final wide = expandable && expanded;
    final items = [for (final e in entries) _item(context, e, wide)];
    final headItem = _item(context, head, wide);
    final footItem = _item(context, footer, wide);
    final tail = [
      const SizedBox(height: RensiSpace.s5),
      for (var i = 0; i < items.length; i++) ...[
        if (i > 0) const SizedBox(height: _step - _box),
        items[i],
      ],
    ];

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (n, e) => _onKey(context, n, e),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: wide ? c.surface : c.bg,
          border: wide
              ? BorderDirectional(end: BorderSide(color: c.hairline))
              : null,
        ),
        child: SafeArea(
          // Solo el lado de fuera: el otro lo respeta el contenido.
          left: Directionality.of(context) == TextDirection.ltr,
          right: Directionality.of(context) == TextDirection.rtl,
          child: LayoutBuilder(builder: (context, box) {
            // En tableta, 4: el rótulo necesita el ancho.
            const side = 4.0;
            final pad = expandable
                ? EdgeInsetsDirectional.fromSTEB(
                        _tvLead, 24, wide ? 8 : 0, 32)
                    .resolve(Directionality.of(context))
                : const EdgeInsets.fromLTRB(side, 24, side, 32);
            final row = expandable ? _box : 56.0;
            final needed = pad.vertical +
                RensiSpace.s5 * 2 +
                row * (items.length + 2) +
                (_step - _box) * math.max(0, items.length - 1);
            // Un panel bajo (teléfono apaisado con mando): todo seguido y
            // desplazable, en vez de una columna que se sale.
            if (box.maxHeight < needed) {
              return SingleChildScrollView(
                padding: pad.copyWith(top: 12, bottom: 12),
                child: Column(children: [
                  headItem,
                  ...tail,
                  const SizedBox(height: RensiSpace.s5),
                  footItem,
                ]),
              );
            }
            return Padding(
              padding: pad,
              child: Column(
                children: [headItem, ...tail, const Spacer(), footItem],
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, RailEntry e, bool wide) => _RailItem(
        key: ValueKey('f:rail:${e.keyName}'),
        entry: e,
        node: nodeFor(e.id),
        wide: wide,
        captioned: !expandable,
      );
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    super.key,
    required this.entry,
    required this.node,
    required this.wide,
    required this.captioned,
  });

  final RailEntry entry;
  final FocusNode node;
  final bool wide;
  final bool captioned;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    return RensiFocusable(
      focusNode: node,
      selected: entry.selected,
      onPressed: entry.onSelect,
      reveal: captioned
          ? const RensiReveal.minimal()
          : const RensiReveal.none(),
      semanticLabel:
          entry.hint == null ? entry.label : '${entry.hint}: ${entry.label}',
      child: ExcludeSemantics(
        child: Builder(builder: (context) {
          final tone = RensiTone.of(context);
          final color =
              entry.selected || tone.focused ? tone.primary : tone.tertiary;
          final mark = SizedBox(
            width: captioned ? 48 : TvNavRail._tvInset + 24,
            height: captioned ? 30 : 40,
            child: Align(
                alignment: captioned
                    ? Alignment.center
                    : AlignmentDirectional.centerEnd,
                child: _mark(context, color, tone.onPlate)),
          );
          if (captioned) {
            return SizedBox(
              height: 56,
              width: double.infinity,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  mark,
                  Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: color),
                  ),
                ],
              ),
            );
          }
          return SizedBox(
            height: 40,
            child: Row(children: [
              mark,
              if (wide) ...[
                const SizedBox(width: RensiSpace.s3),
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyLarge.weight(600).copyWith(color: color),
                  ),
                ),
                const SizedBox(width: RensiSpace.s3),
              ],
            ]),
          );
        }),
      ),
    );
  }

  Widget _mark(BuildContext context, Color color, bool onPlate) {
    final initial = entry.initial;
    if (initial == null) return Icon(entry.icon, size: 24, color: color);
    final c = RensiColors.of(context);
    return Container(
      width: captioned ? 30 : 24,
      height: captioned ? 30 : 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: onPlate ? c.onFocusAccent : c.accentInk,
        borderRadius: RensiRadius.imageAll,
      ),
      child: Text(
        initial,
        textScaler: TextScaler.noScaling,
        style: RensiType.of(context)
            .bodyLarge
            .weight(700)
            .copyWith(color: c.onAccent),
      ),
    );
  }
}
