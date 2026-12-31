import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';

final liveEntries = <SettingsEntry>[
  prefEntry(
    'xmltv_url',
    SettingDescriptor<String>.text(
      section: SettingSection.live,
      title: (loc) => loc.epg_xmltv_url,
      subtitle: (loc) => loc.epg_xmltv_hint,
      order: 10,
    ),
    group: (loc) => loc.epg_section,
    url: true,
    onChanged: (context, store, v) async {
      await store.write('xmltv_url', v);
      if (v != '' && context.mounted) await refreshGuide(context, store);
    },
  ),
  ActionEntry(
    id: 'epg_refresh',
    category: SettingsCategory.live,
    order: 11,
    title: (loc) => loc.aju_guide_refresh,
    help: (loc) => loc.aju_guide_refresh_help,
    group: (loc) => loc.epg_section,
    value: (loc, s) => s.epgRefreshing ? loc.aju_updating : null,
    enabledWhen: (s) => s.value('xmltv_url', '') != '',
    onPressed: refreshGuide,
  ),
];
