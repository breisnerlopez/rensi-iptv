import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/screens/settings/registry/external_entries.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';

// La tabla de docs/SETTINGS-INVENTORY.md sale del registro. Al añadir un
// ajuste: `UPDATE_INVENTORY=1 flutter test <este archivo>`.

const _path = 'docs/SETTINGS-INVENTORY.md';
const _begin = '<!-- tabla generada: inicio -->';
const _end = '<!-- tabla generada: fin -->';

String _cell(Object? v) =>
    '$v'.replaceAll('|', '/').replaceAll(RegExp(r'\s+'), ' ').trim();

String _table(AppLocalizations loc) {
  final out = StringBuffer();
  for (final c in SettingsCategory.values) {
    final entries =
        SettingsRegistry.entries.where((e) => e.category == c).toList();
    if (entries.isEmpty) continue;
    out
      ..writeln('### ${c.title(loc)}')
      ..writeln()
      ..writeln('| Ajuste | Id | TV | Teléfono | Clave | Por defecto |')
      ..writeln('|---|---|---|---|---|---|');
    for (final e in entries) {
      final key = PrefsRegistry.find(e.id);
      final tv = e.audience != SettingAudience.touchOnly;
      final touch = e.audience != SettingAudience.tvOnly;
      final fallback = key?.defaultValue;
      out.writeln('| ${_cell(e.title(loc))} | `${e.id}` | ${tv ? 'sí' : 'no'} '
          '| ${touch ? 'sí' : 'no'} | ${key == null ? '—' : '`${key.name}`'} '
          '| ${fallback == null || fallback == '' ? '—' : '`${_cell(fallback)}`'} |');
    }
    out.writeln();
  }
  out
    ..writeln('### Declarados y ocultos hasta que alguien los lea')
    ..writeln()
    ..writeln('| Clave | Sección | Por defecto |')
    ..writeln('|---|---|---|');
  for (final name in awaitingConsumer) {
    final PrefKey<Object> k = PrefsRegistry.find(name)!;
    final section = k.setting?.section;
    out.writeln('| `$name` '
        // Sin `setting:` la fila está escrita en external_entries.dart.
        '| ${section == null ? 'fila de otro flujo' : SettingsCategory.of(section).title(loc)} '
        '| `${k.defaultValue}` |');
  }
  return out.toString();
}

void main() {
  test('docs/SETTINGS-INVENTORY.md está al día', () async {
    final loc = await AppLocalizations.delegate.load(const Locale('es'));
    final file = File(_path);
    final doc = file.readAsStringSync();
    final a = doc.indexOf(_begin) + _begin.length, b = doc.indexOf(_end);
    final fresh = '\n\n${_table(loc)}\n';
    if (Platform.environment['UPDATE_INVENTORY'] == '1') {
      file.writeAsStringSync(doc.substring(0, a) + fresh + doc.substring(b));
      return;
    }
    expect(doc.substring(a, b), fresh,
        reason: 'UPDATE_INVENTORY=1 flutter test '
            'test/screens/settings/settings_inventory_doc_test.dart');
  });
}
