import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';
import 'package:rensi_iptv/screens/developer_screen.dart';
import 'package:url_launcher/url_launcher.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../version_entry.dart';

const _category = SettingsCategory.advanced;
const _repository = 'https://github.com/breisnerlopez/rensi-iptv';

final advancedEntries = <SettingsEntry>[
  ActionEntry(
    id: 'clear_history',
    category: _category,
    order: 40,
    title: (loc) => loc.clear_all_history,
    help: (loc) => loc.aju_clear_history_help,
    destructive: true,
    onPressed: clearHistory,
  ),
  ActionEntry(
    id: 'developer',
    category: _category,
    order: 50,
    title: (loc) => loc.developer,
    help: (loc) => loc.aju_developer_help,
    opens: true,
    visibleWhen: (s) => s.activeSource != null,
    onPressed: (context, _) =>
        pushSettingsPage<void>(context, const DeveloperScreen()),
  ),
  VersionEntry(
    id: 'app_version',
    category: _category,
    order: 90,
    title: (loc) => loc.app_version,
    value: (_, s) => s.appVersion,
    group: (loc) => loc.about,
  ),
  ActionEntry(
    id: 'licences',
    category: _category,
    order: 91,
    title: (loc) => loc.mar_about,
    help: (loc) => loc.mar_about_help,
    group: (loc) => loc.about,
    opens: true,
    onPressed: (context, _) =>
        pushSettingsPage<void>(context, const AboutScreen()),
  ),
  ActionEntry(
    id: 'github',
    category: _category,
    order: 92,
    title: (loc) => loc.support_on_github,
    help: (loc) => loc.support_on_github_description,
    group: (loc) => loc.about,
    // Casi ningún televisor tiene navegador.
    audience: SettingAudience.touchOnly,
    onPressed: (context, _) async {
      final url = Uri.parse(_repository);
      var opened = false;
      try {
        opened = await canLaunchUrl(url) &&
            await launchUrl(url, mode: LaunchMode.externalApplication);
      } catch (_) {
        // Se enseña la dirección.
      }
      if (!opened && context.mounted) RensiToast.show(context, _repository);
    },
  ),
];
