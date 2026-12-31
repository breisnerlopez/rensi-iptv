import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';

import '../sections/advanced_section.dart';
import '../sections/appearance_section.dart';
import '../sections/cinema_section.dart';
import '../sections/live_section.dart';
import '../sections/parental_section.dart';
import '../sections/playback_section.dart';
import '../sections/sharing_section.dart';
import '../sections/sources_section.dart';
import '../sections/subtitles_section.dart';
import '../settings_store.dart';
import 'external_entries.dart';
import 'settings_category.dart';
import 'settings_entry.dart';

/// Todo lo que se puede tocar en Ajustes, venga de donde venga:
///
///  1. las secciones propias (`sections/`);
///  2. cada `PrefKey` con `setting:` de `lib/repositories/prefs/` — un ajuste
///     sencillo de otro flujo aparece solo, sin tocar nada aquí;
///  3. las tarjetas y filas de `external_entries.dart`.
///
/// Con un `id` repetido gana la última y conserva el sitio de la primera.
abstract final class SettingsRegistry {
  static final List<SettingsEntry> _extra = [];

  static List<SettingsEntry>? _cache;

  /// Añade una entrada en tiempo de ejecución (tests, módulos opcionales).
  static void add(SettingsEntry entry) {
    _extra.add(entry);
    _cache = null;
  }

  @visibleForTesting
  static void debugReset() {
    _extra.clear();
    _cache = null;
  }

  static List<SettingsEntry> get entries => _cache ??= _collect();

  static List<SettingsEntry> _collect() {
    final byId = <String, SettingsEntry>{};
    for (final e in [
      ...sourcesEntries,
      ...playbackEntries,
      ...cinemaEntries,
      ...subtitleEntries,
      ...liveEntries,
      ...appearanceEntries,
      ...parentalEntries,
      ...sharingEntries,
      ...advancedEntries,
      for (final key in PrefsRegistry.settings)
        if (!awaitingConsumer.contains(key.name))
          prefEntry(key.name, key.setting!),
      ...externalEntries,
      ..._extra,
    ]) {
      byId[e.id] = e;
    }
    final all = byId.values.toList();
    final position = {for (final (i, e) in all.indexed) e.id: i};
    all.sort((a, b) {
      final byCategory = a.category.index.compareTo(b.category.index);
      if (byCategory != 0) return byCategory;
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0
          ? byOrder
          : position[a.id]!.compareTo(position[b.id]!);
    });
    return List.unmodifiable(all);
  }

  static List<SettingsEntry> visible(
    SettingsStore store,
    SettingsCategory category, {
    required bool tv,
  }) =>
      [
        for (final e in entries)
          if (e.category == category && e.isVisible(store, tv: tv)) e,
      ];

  /// Las secciones con algo dentro.
  static List<SettingsCategory> categories(SettingsStore store,
      {required bool tv}) {
    final used = {
      for (final e in entries)
        if (e.isVisible(store, tv: tv)) e.category,
    };
    return [
      for (final c in SettingsCategory.values)
        if (used.contains(c)) c,
    ];
  }
}
