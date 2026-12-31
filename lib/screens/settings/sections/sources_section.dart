import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/utils/get_playlist_type.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

import '../registry/external_entries.dart';
import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_dialogs.dart';
import '../settings_store.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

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
      flat: true,
      children: [for (final x in s.sources) _summary(context, s, x)],
    ),
  ),
  InfoEntry(
    id: 'source_status',
    category: SettingsCategory.sources,
    order: 210,
    title: (loc) => loc.aju_account_status,
    subtitle: (loc, s) => switch (s.account?.userInfo) {
      _ when s.sourceProblem != null => s.sourceProblem!.text(loc),
      final user? => '${loc.active_connection}: ${user.activeCons} · '
          '${loc.maximum_connection}: ${user.maxConnections}',
      null => null,
    },
    value: (loc, s) => switch (s.sourceProblem) {
      null => loc.connected,
      final p => p.unreachable ? loc.no_connection : loc.dat_needs_attention,
    },
    visibleWhen: (s) => _isXtream(s) && s.sourceChecked,
  ),
  ActionEntry(
    id: 'source_access',
    category: SettingsCategory.sources,
    order: 220,
    title: (loc) => loc.aju_access_data,
    help: (loc) => loc.aju_access_data_help,
    opens: true,
    // La de Drive no tiene dirección ni clave: su permiso está en Google.
    visibleWhen: (s) => _hasSource(s) && !DriveLink.isSource(s.activeSource),
    onPressed: _showAccess,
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

/// Servidor, usuario y contraseña de la lista activa: es la suscripción entera,
/// así que con PIN no se enseñan sin darlo.
Future<void> _showAccess(BuildContext context, SettingsStore s) async {
  final source = s.activeSource!;
  if (!await confirmParentalPin(context) || !context.mounted) return;
  final loc = context.loc;
  final server = s.account?.serverInfo;
  final message = s.account?.userInfo.message;
  final tv = RensiFormFactor.of(context).isTv;
  final facts = <(String, String?)>[
    (loc.server_url, source.url),
    if (isXtreamCode) (loc.username, source.username),
    if (isXtreamCode) (loc.password, source.password),
    if (server != null) (loc.timezone, server.timezone),
    if (message != null && message.isNotEmpty) (loc.server_message, message),
  ];
  await showRensiPanel<void>(
    context,
    title: source.name,
    builder: (context) => ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        for (final (i, (label, value)) in facts.indexed)
          _AccessRow(
            label: label,
            value: value ?? '—',
            autofocus: tv && i == 0,
            // En una TV no hay dónde pegar.
            onPressed: tv || value == null
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: value));
                    if (context.mounted) {
                      RensiToast.show(context, loc.copied_to_clipboard);
                    }
                  },
          ),
      ],
    ),
  );
}

/// Un dato que puede ocupar varias líneas: una dirección cortada no sirve.
class _AccessRow extends StatelessWidget {
  const _AccessRow({
    required this.label,
    required this.value,
    required this.onPressed,
    this.autofocus = false,
  });

  final String label, value;
  final VoidCallback? onPressed;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    return RensiFocusable(
      autofocus: autofocus,
      onPressed: onPressed,
      semanticLabel: '$label, $value',
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: m.rowPadding, vertical: RensiSpace.s3),
        child: Builder(builder: (context) {
          final tone = RensiTone.of(context);
          return ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: t.caption.copyWith(color: tone.secondary)),
                Text(value, style: t.body.copyWith(color: tone.primary)),
              ],
            ),
          );
        }),
      ),
    );
  }
}

Widget _userAgents(BuildContext context, SettingsStore s) {
  final loc = context.loc;
  return RensiRowGroup(
    title: loc.aju_user_agent_by_source,
    flat: true,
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
