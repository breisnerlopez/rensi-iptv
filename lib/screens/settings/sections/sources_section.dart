import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/widgets/playlist_info_widget.dart';
import 'package:rensi_iptv/widgets/server_info_widget.dart';
import 'package:rensi_iptv/widgets/status_card_widget.dart';
import 'package:rensi_iptv/widgets/subscription_info_widget.dart';

import '../registry/external_entries.dart';
import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_dialogs.dart';
import '../settings_store.dart';

bool _hasSource(SettingsStore s) => s.activeSource != null;

/// Los paneles Xtream cuentan el estado de la cuenta; una lista M3U, no.
bool _isXtream(SettingsStore s) => s.activeSource != null && isXtreamCode;

final sourcesEntries = <SettingsEntry>[
  ActionEntry(
    id: 'sources_manage',
    category: SettingsCategory.sources,
    order: 10,
    title: (loc) => loc.aju_sources_manage,
    help: (loc) => loc.aju_sources_manage_help,
    value: (_, s) => s.activeSource?.name,
    opens: true,
    onPressed: openPlaylists,
  ),
  ActionEntry(
    id: 'sources_refresh',
    category: SettingsCategory.sources,
    order: 20,
    title: (loc) => loc.refresh_contents,
    help: (loc) => loc.aju_refresh_help,
    value: (loc, s) {
      final id = s.activeSource?.id;
      final at =
          s.sources.where((x) => x.playlist.id == id).firstOrNull?.updated;
      return at == null ? null : DateFormat.MMMd(loc.localeName).add_Hm().format(at);
    },
    visibleWhen: _hasSource,
    onPressed: refreshContents,
  ),
  ActionEntry(
    id: 'sources_categories',
    category: SettingsCategory.sources,
    order: 25,
    title: (loc) => loc.aju_categories,
    help: (loc) => loc.aju_categories_help,
    value: (loc, s) {
      final hidden = (s.value('hidden_categories', const <String>[]) as List).length;
      return hidden == 0 ? null : loc.aju_n_hidden(hidden);
    },
    opens: true,
    visibleWhen: _hasSource,
    onPressed: openCategories,
  ),
  CardEntry(
    id: 'user_agent_by_source',
    category: SettingsCategory.sources,
    order: 36,
    title: (loc) => loc.aju_user_agent,
    visibleWhen: (s) =>
        s.sources.length > 1 && !awaitingConsumer.contains('user_agent_global'),
    builder: _userAgents,
  ),
  CardEntry(
    id: 'sources_summary',
    category: SettingsCategory.sources,
    order: 200,
    title: (loc) => loc.aju_my_sources,
    visibleWhen: (s) => s.sources.isNotEmpty,
    builder: (context, s) => RensiRowGroup(
      title: context.loc.aju_my_sources,
      children: [for (final x in s.sources) _summary(context, s, x)],
    ),
  ),
  CardEntry(
    id: 'source_status',
    category: SettingsCategory.sources,
    order: 210,
    title: (loc) => loc.connected,
    visibleWhen: _isXtream,
    builder: (_, s) => ExcludeFocus(child: StatusCardWidget(serverInfo: s.account)),
  ),
  CardEntry(
    id: 'source_info',
    category: SettingsCategory.sources,
    order: 220,
    title: (loc) => loc.playlist_information,
    visibleWhen: _hasSource,
    builder: (_, s) => PlaylistInfoWidget(playlist: s.activeSource!),
  ),
  CardEntry(
    id: 'source_subscription',
    category: SettingsCategory.sources,
    order: 230,
    title: (loc) => loc.subscription_details,
    visibleWhen: _isXtream,
    builder: (_, s) => SubscriptionInfoWidget(serverInfo: s.account),
  ),
  CardEntry(
    id: 'source_server',
    category: SettingsCategory.sources,
    order: 240,
    title: (loc) => loc.server_information,
    visibleWhen: (s) => _isXtream(s) && s.account != null,
    builder: (_, s) => ServerInfoWidget(serverInfo: s.account!),
  ),
];

Widget _summary(BuildContext context, SettingsStore s, SourceSummary x) {
  final loc = context.loc;
  final n = NumberFormat.decimalPattern(loc.localeName);
  final expires = x.expires;
  return RensiListRow(
    key: ValueKey('f:ajustes:fuente:${x.playlist.id}'),
    title: x.playlist.name,
    subtitle: [
      loc.aju_source_counts(
          n.format(x.live), n.format(x.movies), n.format(x.series)),
      if (expires != null)
        loc.aju_until(DateFormat.yMd(loc.localeName).format(expires)),
    ].join(' · '),
    value: x.playlist.id == s.activeSource?.id ? loc.aju_active : null,
    onPressed: null,
  );
}

Widget _userAgents(BuildContext context, SettingsStore s) {
  final loc = context.loc;
  return RensiRowGroup(
    title: loc.aju_user_agent_by_source,
    children: [
      for (final x in s.sources)
        RensiListRow(
          title: x.playlist.name,
          value: switch (s.read(userAgentBySource.of(x.playlist.id))) {
            '' => loc.aju_same_as_all,
            final own => own,
          },
          onPressed: () async {
            final key = userAgentBySource.of(x.playlist.id);
            final text = await askSettingText(context,
                title: x.playlist.name,
                message: loc.aju_user_agent_help,
                initial: s.read(key));
            if (text == null) return;
            if (!await s.write(key.name, text) && context.mounted) {
              RensiToast.show(context, loc.aju_bad_value, isError: true);
            }
          },
        ),
    ],
  );
}
