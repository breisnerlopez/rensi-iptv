import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/supported_languages.dart';
import 'package:rensi_iptv/navigation/home/home_customize_screen.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import '../overscan_screen.dart';
import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_app_frame.dart';
import '../../../repositories/prefs/ajustes_prefs.dart';

const _section = SettingSection.appearance;
const _systemLanguage = 'system';

SettingText _accentName(String id) => switch (id) {
      'teal' => (loc) => loc.aju_accent_teal,
      'violet' => (loc) => loc.aju_accent_violet,
      'rose' => (loc) => loc.aju_accent_rose,
      'amber' => (loc) => loc.aju_accent_amber,
      'ocean' => (loc) => loc.aju_accent_ocean,
      _ => (loc) => loc.aju_accent_terracotta,
    };

AccentSet _accent(Object id) => AppThemes.accents
    .firstWhere((a) => a.id == id, orElse: () => AppThemes.defaultAccent);

final appearanceEntries = <SettingsEntry>[
  ChoiceEntry<String>(
    id: 'locale',
    category: SettingsCategory.appearance,
    order: 10,
    title: (loc) => loc.app_language,
    help: (loc) => loc.aju_language_help,
    options: [
      SettingOption(_systemLanguage, (loc) => loc.aju_language_system),
      for (final l in supportedLanguages)
        SettingOption(
          l['code'] as String,
          (loc) => reviewedLanguages.contains(l['code'])
              ? l['name'] as String
              : '${l['name']} · ${loc.acc_machine_translated}',
        ),
    ],
    value: (s) => switch (s.value('locale', '') as String) {
      '' => _systemLanguage,
      final code => code,
    },
    onChanged: (context, store, v) async {
      final provider = context.read<LocaleProvider>();
      if (v == _systemLanguage) {
        await provider.clearLocale();
      } else {
        await provider.setLocale(Locale(v));
      }
      store.refresh();
    },
  ),
  prefEntry(
    'theme_mode',
    SettingDescriptor<String>.choice(
      section: _section,
      title: (loc) => loc.theme,
      subtitle: (loc) => loc.aju_theme_help,
      order: 20,
      // En la TV Rensi es siempre oscura (`MyApp.themeMode`): aquí la fila no
      // haría nada.
      audience: SettingAudience.touchOnly,
      options: [
        SettingOption('dark', (loc) => loc.dark),
        SettingOption('light', (loc) => loc.light),
        SettingOption('system', (loc) => loc.aju_theme_system),
      ],
    ),
    onChanged: (context, store, v) async {
      await context
          .read<ThemeProvider>()
          .setTheme(ThemeMode.values.byName(v as String));
      store.refresh();
    },
  ),
  prefEntry(
    'amoled_enabled',
    SettingDescriptor.toggle(
      section: _section,
      title: (loc) => loc.amoled_dark,
      subtitle: (loc) => loc.aju_amoled_help,
      order: 21,
    ),
    enabledWhen: (s) => s.tv || s.value('theme_mode', 'dark') != 'light',
    onChanged: (context, store, v) async {
      await context.read<ThemeProvider>().setAmoled(v as bool);
      store.refresh();
    },
  ),
  ChoiceEntry<String>(
    id: 'accent_id',
    category: SettingsCategory.appearance,
    order: 22,
    title: (loc) => loc.accent_color,
    help: (loc) => loc.aju_accent_help,
    options: [
      for (final a in AppThemes.accents) SettingOption(a.id, _accentName(a.id)),
    ],
    value: (s) => _accent(s.value('accent_id', '')).id,
    swatch: (id) => _accent(id).accent,
    onChanged: (context, store, v) async {
      await context.read<ThemeProvider>().setAccent(_accent(v));
      store.refresh();
    },
  ),
  // En el teléfono manda el tamaño de texto del sistema.
  prefEntry(
    'tv_text_scale',
    SettingDescriptor<double>.choice(
      section: _section,
      title: (loc) => loc.aju_text_size,
      subtitle: (loc) => loc.aju_text_size_help,
      order: 30,
      audience: SettingAudience.tvOnly,
      options: [
        SettingOption(1.0, (loc) => loc.normal),
        SettingOption(1.15, (loc) => loc.aju_text_large),
        SettingOption(1.3, (loc) => loc.aju_text_larger),
      ],
    ),
    fallback: 1.0,
    onChanged: (_, store, v) async {
      await RensiDisplay.instance.setTvTextScale(v as double);
      store.refresh();
    },
  ),
  prefEntry(
    'tv_reduce_motion',
    SettingDescriptor.toggle(
      section: _section,
      title: (loc) => loc.aju_reduce_motion,
      subtitle: (loc) => loc.aju_reduce_motion_help,
      order: 31,
    ),
    fallback: false,
    onChanged: (_, store, v) async {
      await RensiDisplay.instance.setReduceMotion(v as bool);
      store.refresh();
    },
  ),
  // En el Inicio está al final de todas las filas, que pueden ser cientos.
  ActionEntry(
    id: 'home_customize',
    category: SettingsCategory.appearance,
    order: 25,
    title: (loc) => loc.nav_home_customize,
    help: (loc) => loc.nav_home_customize_help,
    opens: true,
    onPressed: (context, store) async {
      await pushSettingsPage<void>(context, const HomeCustomizeScreen());
      // La franja y la sección de arranque también se cambian allí.
      await store.load();
    },
  ),
  ActionEntry(
    id: 'tv_overscan',
    category: SettingsCategory.appearance,
    order: 32,
    title: (loc) => loc.aju_overscan,
    help: (loc) => loc.aju_overscan_help,
    value: (loc, s) {
      final v = s.read(tvOverscan);
      return v == 0 ? loc.aju_overscan_none : overscanLabel(v);
    },
    audience: SettingAudience.tvOnly,
    opens: true,
    // Sin el marco en la raíz de la app no habría nada que mover.
    visibleWhen: (_) => SettingsAppFrame.isMounted,
    onPressed: (context, store) async {
      await pushSettingsPage<void>(context, const OverscanScreen());
      store.refresh();
    },
  ),
];
