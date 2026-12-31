import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_app_frame.dart';
import '../settings_store.dart';

const _category = SettingsCategory.parental;

bool _pin(SettingsStore s) => s.hasPin;

SettingsEntry _scope(
  ParentalScope scope,
  int order,
  SettingText title,
  SettingText help, {
  SettingTest? visibleWhen,
}) =>
    ToggleEntry(
      id: 'parental_scope_${scope.name}',
      category: _category,
      order: order,
      group: (loc) => loc.aju_group_pin_also,
      title: title,
      help: help,
      visibleWhen: visibleWhen,
      enabledWhen: _pin,
      // Sin PIN no protege nada, tampoco lo que trajera una copia.
      value: (s) => s.hasPin && s.parentalScope.contains(scope.name),
      onChanged: (context, store, on) async {
        if (!await confirmParentalPin(context)) return;
        await parentalScopePref.write([
          for (final s in ParentalScope.values)
            if (s == scope ? on : store.parentalScope.contains(s.name)) s.name,
        ]);
        await store.reloadSecurity();
      },
    );

final parentalEntries = <SettingsEntry>[
  ActionEntry(
    id: 'parental_pin',
    category: _category,
    order: 10,
    title: (loc) => loc.aju_pin,
    help: (loc) => loc.aju_pin_help,
    value: (loc, s) => s.savingPin
        ? loc.aju_pin_saving
        : s.hasPin
            ? loc.aju_pin_on
            : loc.aju_not_set,
    onPressed: changePin,
  ),
  ActionEntry(
    id: 'parental_remove',
    category: _category,
    order: 11,
    title: (loc) => loc.parental_remove_pin,
    help: (loc) => loc.aju_remove_pin_help,
    visibleWhen: _pin,
    onPressed: removePin,
  ),
  ActionEntry(
    id: 'parental_categories',
    category: _category,
    order: 20,
    title: (loc) => loc.aju_locked_categories,
    help: (loc) => loc.aju_locked_categories_help,
    value: (_, s) {
      final n = (s.value('locked_categories', const <String>[]) as List).length;
      return n == 0 ? null : '$n';
    },
    opens: true,
    visibleWhen: (s) => s.activeSource != null,
    onPressed: openCategories,
  ),
  ChoiceEntry<int>(
    id: 'parental_grace_min',
    category: _category,
    order: 30,
    title: (loc) => loc.aju_grace,
    help: (loc) => loc.aju_grace_help,
    enabledWhen: _pin,
    options: [
      for (final m in parentalGraceOptions)
        SettingOption(
          m,
          (loc) => switch (m) {
            0 => loc.aju_grace_always,
            -1 => loc.aju_grace_session,
            _ => loc.aju_minutes(m),
          },
        ),
    ],
    value: (s) => s.read(parentalGraceMinutes),
    onChanged: (context, store, v) async {
      if (!await confirmParentalPin(context)) return;
      await store.write(parentalGraceMinutes.name, v);
      // El plazo en marcha era el de antes.
      ParentalService.instance.relock();
    },
  ),
  ActionEntry(
    id: 'parental_lock_now',
    category: _category,
    order: 31,
    title: (loc) => loc.aju_lock_now,
    help: (loc) => loc.aju_lock_now_help,
    enabledWhen: _pin,
    onPressed: lockNow,
  ),
  _scope(ParentalScope.app, 40, (loc) => loc.aju_scope_app,
      (loc) => loc.aju_scope_app_help,
      visibleWhen: (_) => SettingsAppFrame.isMounted),
  _scope(ParentalScope.settings, 41, (loc) => loc.aju_scope_settings,
      (loc) => loc.aju_scope_settings_help),
  _scope(ParentalScope.sources, 42, (loc) => loc.aju_scope_sources,
      (loc) => loc.aju_scope_sources_help),
];
