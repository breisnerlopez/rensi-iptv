import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

import 'parental_visit_scope.dart';
import 'registry/settings_category.dart';
import 'registry/settings_entry.dart';
import 'settings_store.dart';

/// Pinta entradas de Ajustes, con sus títulos de grupo, en una columna sin
/// desplazamiento propio.
///
/// En táctil la ayuda de cada fila va debajo de ella; en TV la enseña la
/// pantalla al enfocar.
class SettingsEntryList extends StatelessWidget {
  const SettingsEntryList({
    super.key,
    required this.entries,
    required this.store,
    this.slot,
    this.onFocused,
    this.showGroups = true,
  });

  final List<SettingsEntry> entries;
  final SettingsStore store;

  /// Envuelve cada fila (memoria del foco).
  final Widget Function(SettingsEntry entry, Widget child)? slot;
  final ValueChanged<SettingsEntry>? onFocused;
  final bool showGroups;

  @override
  Widget build(BuildContext context) =>
      entries.isNotEmpty &&
              entries.every((e) => e.category == SettingsCategory.parental)
          // Las filas buscan la visita desde su contexto: va por encima.
          ? ParentalVisitScope(child: Builder(builder: _rows))
          : _rows(context);

  Widget _rows(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    String? group;
    final children = <Widget>[];
    for (final e in entries) {
      final title = showGroups ? e.group?.call(loc) : null;
      if (title != null && title != group) {
        children.add(Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
              m.rowPadding, RensiSpace.s4, m.rowPadding, RensiSpace.s1),
          child: Semantics(
            header: true,
            child: Text(title.toUpperCase(),
                style: t.caption.weight(700).copyWith(color: c.accentText)),
          ),
        ));
      }
      group = title;

      Widget row = KeyedSubtree(
        key: ValueKey('f:ajustes:${e.id}'),
        child: e.build(
          context,
          store,
          EntryHost(
            tv: m.isTv,
            onFocusChange: (focused) {
              if (focused) onFocused?.call(e);
            },
          ),
        ),
      );
      if (!m.isTv &&
          e.help != null &&
          // Habla de las teclas del mando: al tacto están las flechas.
          e.help!(loc) != loc.aju_stepper_help) {
        row = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            row,
            Padding(
              padding: EdgeInsets.fromLTRB(
                  m.rowPadding, 0, m.rowPadding, RensiSpace.s3),
              child: Text(e.help!(loc),
                  style: t.caption.copyWith(color: c.text2)),
            ),
          ],
        );
      }
      children.add(slot?.call(e, row) ?? row);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}
