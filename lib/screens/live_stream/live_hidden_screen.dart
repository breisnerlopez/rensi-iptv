import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

/// Canales y grupos de TV en vivo ocultos: OK los vuelve a enseñar.
class LiveHiddenScreen extends StatefulWidget {
  const LiveHiddenScreen(
      {super.key, required this.source, required this.playlistIds});

  final LiveChannelSource source;
  final Set<String> playlistIds;

  @override
  State<LiveHiddenScreen> createState() => _LiveHiddenScreenState();
}

class _LiveHiddenScreenState extends State<LiveHiddenScreen> {
  List<CategoriesData>? _groups;
  List<ContentItem> _channels = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final hidden = (await UserPreferences.getHiddenCategories()).toSet();
    final db = getIt<AppDatabase>();
    final groups = hidden.isEmpty
        ? const <CategoriesData>[]
        : [
            for (final c in await (db.select(db.categories)
                  ..where((c) =>
                      c.playlistId.isIn(widget.playlistIds) &
                      c.type.equals('live')))
                .get())
              if (hidden.contains(c.categoryId)) c,
          ];
    final channels = await widget.source.hiddenChannels();
    if (!mounted) return;
    setState(() {
      _groups = groups;
      _channels = channels;
    });
  }

  /// Se quitó la última fila con el foco puesto: que no quede en el aire.
  void _keepFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scope = FocusScope.of(context);
        final rows = scope.traversalDescendants;
        if (scope.focusedChild == null && rows.isNotEmpty) {
          rows.last.requestFocus();
        }
      });

  Future<void> _showGroup(CategoriesData group) async {
    setState(() => _groups = [..._groups!]..remove(group));
    _keepFocus();
    await UserPreferences.setHiddenCategories([
      for (final id in await UserPreferences.getHiddenCategories())
        if (id != group.categoryId) id,
    ]);
    EventBus().emit(LiveRules.changedEvent, group.playlistId);
  }

  Future<void> _showChannel(ContentItem item) async {
    setState(() => _channels = [..._channels]..remove(item));
    _keepFocus();
    await LiveRules.setHidden(widget.source.playlistOf(item).id,
        [LiveRules.keyOf(item)], false);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final groups = _groups;
    return RensiScreen(
      child: SafeArea(
        bottom: false,
        child: Builder(builder: (context) {
          final t = RensiType.of(context);
          final c = RensiColors.of(context);
          final m = RensiMetrics.of(context);
          final empty = groups != null && groups.isEmpty && _channels.isEmpty;
          final total = (groups?.length ?? 0) + _channels.length;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        m.marginH, m.isTv ? m.marginV : 4, m.marginH, 12),
                    child: Row(children: [
                      if (!m.isTv) ...[
                        const BackButton(),
                        const SizedBox(width: RensiSpace.s1),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(loc.vivo_hidden,
                                style: t.title.copyWith(color: c.text)),
                            if (m.isTv && !empty)
                              Text(loc.vivo_hidden_hint,
                                  style: t.label.copyWith(color: c.text2)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: groups == null
                        ? const Center(child: RensiLoadingDots())
                        : empty
                            ? Center(
                                child: RensiButton(
                                  key: const ValueKey('f:hidden:empty'),
                                  label: loc.vivo_hidden_empty,
                                  icon: RensiIcons.back,
                                  autofocus: true,
                                  style: RensiButtonStyle.text,
                                  onPressed: () =>
                                      Navigator.of(context).maybePop(),
                                ),
                              )
                            : ListView.builder(
                                padding: EdgeInsets.fromLTRB(m.marginH, 0,
                                    m.marginH, m.marginV),
                                itemCount: total,
                                // Al quitar una fila, el foco pasa a la que
                                // ocupa su sitio.
                                itemBuilder: (context, i) {
                                  if (i < groups.length) {
                                    final g = groups[i];
                                    return RensiListRow(
                                      key: ValueKey('f:hidden:$i'),
                                      title: cleanGroupName(g.categoryName),
                                      subtitle: loc.vivo_group_label,
                                      icon: RensiIcons.viewGrid,
                                      autofocus: i == 0,
                                      onPressed: () =>
                                          unawaited(_showGroup(g)),
                                    );
                                  }
                                  final item = _channels[i - groups.length];
                                  return RensiListRow(
                                    key: ValueKey('f:hidden:$i'),
                                    title: item.name,
                                    subtitle: loc.vivo_channel_label,
                                    icon: RensiIcons.live,
                                    autofocus: i == 0,
                                    onPressed: () =>
                                        unawaited(_showChannel(item)),
                                  );
                                },
                              ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}
