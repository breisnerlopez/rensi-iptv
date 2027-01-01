import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/screens/settings/tv/tv_settings_screen.dart' show remoteSettings;
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

import '../registry/settings_category.dart';
import '../registry/settings_registry.dart';
import '../settings_actions.dart';
import '../settings_entry_list.dart';
import '../settings_screen.dart' show openSettings;
import '../settings_search.dart';
import '../settings_store.dart';

/// Ajustes en el teléfono: buscador y lista de secciones.
class MobileSettings extends StatefulWidget {
  const MobileSettings({super.key, required this.store});

  final SettingsStore store;

  @override
  State<MobileSettings> createState() => _MobileSettingsState();
}

class _MobileSettingsState extends State<MobileSettings> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
      children: [
        SettingsSearchField(onChanged: (q) => setState(() => _query = q)),
        const SizedBox(height: RensiSpace.s3),
        if (_query.trim().isEmpty)
          SettingsCategoryList(store: widget.store)
        else
          SettingsSearchResults(store: widget.store, query: _query),
      ],
    );
  }
}

/// Las secciones, cada una con su pantalla.
class SettingsCategoryList extends StatelessWidget {
  const SettingsCategoryList({super.key, required this.store});

  final SettingsStore store;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final tv = RensiFormFactor.of(context).isTv;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in SettingsRegistry.categories(store, tv: tv))
          RensiListRow(
            key: ValueKey('f:ajustes:indice:${c.name}'),
            icon: c.icon,
            title: c.title(loc),
            chevron: true,
            onPressed: () => tv
                ? openSettings(context, category: c)
                : pushSettingsPage<void>(
                    context, SettingsCategoryPage(store: store, category: c)),
          ),
      ],
    );
  }
}

/// Una sección en su propia pantalla.
class SettingsCategoryPage extends StatelessWidget {
  const SettingsCategoryPage(
      {super.key, required this.store, required this.category});

  final SettingsStore store;
  final SettingsCategory category;

  @override
  Widget build(BuildContext context) => RensiScreen(
        appBar: AppBar(title: Text(category.title(context.loc))),
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final m = RensiMetrics.of(context);
            // La misma regla que en la TV (lista blanca de apartados): hoy
            // solo una TV recibe órdenes, pero la marca no depende de eso.
            return TvOnlyScreen(
              reason: 'ajustes:${category.name}',
              enabled: !remoteSettings.contains(category),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding:
                      EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
                  child: SettingsEntryList(
                    entries: SettingsRegistry.visible(store, category,
                        tv: m.isTv),
                    store: store,
                  ),
                ),
              ),
            );
          },
        ),
      );
}
