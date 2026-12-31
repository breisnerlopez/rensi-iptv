import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

import 'registry/settings_category.dart';
import 'registry/settings_entry.dart';
import 'registry/settings_registry.dart';
import 'settings_entry_list.dart';
import 'settings_store.dart';

/// Minúsculas y sin tildes: «subtitulos» encuentra «Subtítulos».
String foldForSearch(String text) {
  const from = 'áàâãäåéèêëíìîïóòôõöúùûüñç';
  const to = 'aaaaaaeeeeiiiiooooouuuunc';
  final out = StringBuffer();
  for (final ch in text.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}

/// Las filas cuyo nombre, ayuda o sección contienen todas las palabras.
Map<SettingsCategory, List<SettingsEntry>> searchSettings(
  SettingsStore store,
  AppLocalizations loc,
  String query, {
  required bool tv,
}) {
  final words = foldForSearch(query).split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return const {};
  final out = <SettingsCategory, List<SettingsEntry>>{};
  for (final e in SettingsRegistry.entries) {
    if (!e.isVisible(store, tv: tv)) continue;
    final text = foldForSearch([
      e.title(loc),
      e.help?.call(loc) ?? '',
      e.category.title(loc),
    ].join(' '));
    if (words.every(text.contains)) (out[e.category] ??= []).add(e);
  }
  return out;
}

class SettingsSearchField extends StatefulWidget {
  const SettingsSearchField({super.key, required this.onChanged});

  final ValueChanged<String> onChanged;

  @override
  State<SettingsSearchField> createState() => _SettingsSearchFieldState();
}

class _SettingsSearchFieldState extends State<SettingsSearchField> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed(String value) {
    setState(() {});
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => TextField(
        key: const ValueKey('f:ajustes:buscar'),
        controller: _text,
        onChanged: _changed,
        textInputAction: TextInputAction.search,
        style: RensiType.of(context).bodyLarge,
        decoration: InputDecoration(
          hintText: context.loc.aju_search_hint,
          prefixIcon: const Icon(RensiIcons.search),
          suffixIcon: _text.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(RensiIcons.close),
                  tooltip: context.loc.aju_clear,
                  onPressed: () {
                    _text.clear();
                    _changed('');
                  },
                ),
        ),
      );
}

/// Los resultados son las propias filas: se cambian ahí mismo.
class SettingsSearchResults extends StatelessWidget {
  const SettingsSearchResults(
      {super.key, required this.store, required this.query});

  final SettingsStore store;
  final String query;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final found = searchSettings(store, loc, query, tv: m.isTv);
    if (found.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(RensiSpace.s5),
        child: Text(loc.aju_search_none,
            textAlign: TextAlign.center,
            style: t.body.copyWith(color: c.text2)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: category, value: entries) in found.entries) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(
                m.rowPadding, RensiSpace.s4, m.rowPadding, RensiSpace.s1),
            child: Text(category.title(loc).toUpperCase(),
                style: t.caption.weight(700).copyWith(color: c.accentText)),
          ),
          SettingsEntryList(
              entries: entries, store: store, showGroups: false),
        ],
      ],
    );
  }
}
