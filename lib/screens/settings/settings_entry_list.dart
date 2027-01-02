import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

import 'parental_visit_scope.dart';
import 'registry/settings_category.dart';
import 'registry/settings_entry.dart';
import 'settings_store.dart';
import 'registry/tv_only_settings.dart';
import '../../widgets/tv_only_guard.dart';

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
    this.gradual,
  });

  final List<SettingsEntry> entries;
  final SettingsStore store;

  /// Envuelve cada fila (memoria del foco).
  final Widget Function(SettingsEntry entry, Widget child)? slot;
  final ValueChanged<SettingsEntry>? onFocused;
  final bool showGroups;

  /// Montar las filas por tandas; quien pasa la clave puede pedir las que falten.
  final GlobalKey<GradualColumnState>? gradual;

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
              child: e.changes == null
                  ? Text(e.help!(loc),
                      style: t.caption.copyWith(color: c.text2))
                  : ListenableBuilder(
                      listenable: e.changes!,
                      builder: (context, _) => Text(e.help!(loc),
                          style: t.caption.copyWith(color: c.text2))),
            ),
          ],
        );
      }
      // Las secciones delicadas solo se tocan con el mando de este aparato:
      // con el foco en una de sus filas, el móvil puede seguir de largo o
      // salir, no pulsarla.
      if (settingIsTvOnly(e)) {
        row = TvOnlyGuard.whenFocused(reason: 'ajuste: ${e.id}', child: row);
      }
      children.add(slot?.call(e, row) ?? row);
    }
    if (gradual != null) return GradualColumn(key: gradual, children: children);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }
}

/// Columna que monta sus filas en varios cuadros. Una sección larga de Ajustes no
/// cabe en uno en una TV lenta. Cada tanda solo cuesta lo suyo: las filas ya puestas
/// son las mismas y no se rehacen.
class GradualColumn extends StatefulWidget {
  const GradualColumn({super.key, required this.children});

  final List<Widget> children;

  static const first = 4, more = 2;

  @override
  State<GradualColumn> createState() => GradualColumnState();
}

class GradualColumnState extends State<GradualColumn> {
  int _shown = GradualColumn.first;

  bool get growing => _shown < widget.children.length;

  /// Monta ya las que falten.
  void finish() {
    if (growing) setState(() => _shown = widget.children.length);
  }

  @override
  void initState() {
    super.initState();
    _next();
  }

  @override
  void didUpdateWidget(GradualColumn old) {
    super.didUpdateWidget(old);
    // Con todas puestas ya no quedan tandas: las que aparezcan después entran ya.
    if (_shown >= old.children.length) _shown = widget.children.length;
  }

  void _next() {
    if (!growing) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !growing) return;
      setState(() => _shown += GradualColumn.more);
      _next();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.children.take(_shown).toList(),
      );
}
