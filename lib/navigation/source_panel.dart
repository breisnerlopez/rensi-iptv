import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_slot.dart';
import 'package:rensi_iptv/navigation/reorder_list.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/cast/tv_receiver_host.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/utils/playlist_utils.dart';

/// Panel de fuentes: las listas guardadas, «Añadir» y «Gestionar».
///
/// En TV sale del lado del raíl; al tacto es una hoja inferior. Al elegir otra
/// lista se abre en la MISMA sección en la que se estaba.
Future<void> showSourcePanel(
  BuildContext context, {
  required Playlist active,
  required AppSection section,
}) async {
  final controller = context.read<ActivePlaylistController>();
  final navigator = Navigator.of(context);
  final playlists = sortSources(
      await controller.loadPlaylists(forceRefresh: true),
      await UserPreferences.getSourceOrder());
  if (!context.mounted) return;

  final body = _SourceList(playlists: playlists, activeId: active.id);
  final _SourceChoice? choice;
  if (ResponsiveHelper.isTenFoot(context)) {
    choice = await remoteNavigable(context, () => showGeneralDialog<_SourceChoice>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: RensiColors.of(context).scrim,
      transitionDuration: RensiMotion.resolve(context, RensiMotion.panelIn),
      transitionBuilder: (context, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (context, _, __) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Material(
          color: RensiColors.of(context).surface,
          child: SizedBox(
            width: RensiPanelWidth.side,
            height: double.infinity,
            child: RensiTextScale(child: body),
          ),
        ),
      ),
    ));
  } else {
    choice = await remoteNavigable(context, () => showModalBottomSheet<_SourceChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => RensiTextScale(child: body),
    ));
  }
  if (choice == null) return;
  if (choice case _UseSource(:final playlist) when playlist.id == active.id) {
    return;
  }
  // Las listas pueden ir protegidas con el PIN (Ajustes → Control parental).
  if (!context.mounted ||
      !await parentalAllows(context, ParentalScope.sources)) {
    return;
  }

  switch (choice) {
    case _AddSource():
      await navigator.push(MaterialPageRoute<void>(
          builder: (_) => const PlaylistTypeScreen()));
    case _ManageSources():
      await navigator.push(MaterialPageRoute<void>(
          builder: (_) => const PlaylistScreen()));
    case _SortSources():
      await navigator.push(MaterialPageRoute<void>(
          builder: (_) => _SortScreen(playlists: playlists)));
    case _UseSource(:final playlist):
      await controller.selectPlaylist(playlist);
      // Del envoltorio de la ruta raíz cuelga el receptor de Enviar a la TV:
      // quitarla lo apagaba. Se cambia lo de dentro.
      if (context.mounted &&
          context.findAncestorWidgetOfExactType<TvReceiverHost>() != null) {
        HomeSlot.switchTo(context, playlist, section);
        return;
      }
      await navigator.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => homeFor(playlist, section),
        ),
        (route) => false,
      );
  }
}

sealed class _SourceChoice {
  const _SourceChoice();
}

class _UseSource extends _SourceChoice {
  const _UseSource(this.playlist);
  final Playlist playlist;
}

class _AddSource extends _SourceChoice {
  const _AddSource();
}

class _ManageSources extends _SourceChoice {
  const _ManageSources();
}

class _SortSources extends _SourceChoice {
  const _SortSources();
}

/// Las listas en el orden elegido; las que no estaban, detrás.
List<Playlist> sortSources(List<Playlist> playlists, List<String> order) {
  final rank = {for (final (i, id) in order.indexed) id: i};
  final indexed = playlists.indexed.toList()
    ..sort((a, b) {
      final by = (rank[a.$2.id] ?? order.length)
          .compareTo(rank[b.$2.id] ?? order.length);
      return by != 0 ? by : a.$1.compareTo(b.$1);
    });
  return [for (final (_, p) in indexed) p];
}

class _SortScreen extends StatelessWidget {
  const _SortScreen({required this.playlists});
  final List<Playlist> playlists;

  @override
  Widget build(BuildContext context) => ReorderPage(
        title: context.loc.nav_sources_order,
        list: (context, padding) => ReorderList<Playlist>(
          padding: padding,
          items: playlists,
          idOf: (p) => p.id,
          titleOf: (_, p) => p.name,
          subtitleOf: (p) =>
              PlaylistUtils.typeName(p),
          onChanged: (all) =>
              UserPreferences.setSourceOrder([for (final p in all) p.id]),
        ),
      );
}

class _SourceList extends StatelessWidget {
  const _SourceList({required this.playlists, required this.activeId});

  final List<Playlist> playlists;
  final String activeId;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final loc = context.loc;
    final hasActive = playlists.any((p) => p.id == activeId);

    Widget row({
      required String id,
      required IconData icon,
      required String title,
      String? detail,
      bool active = false,
      bool autofocus = false,
      required _SourceChoice choice,
    }) =>
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s1),
          child: RensiFocusable(
            key: ValueKey('f:source:$id'),
            autofocus: autofocus,
            selected: active,
            onPressed: () => Navigator.of(context).pop(choice),
            child: Builder(builder: (context) {
              final tone = RensiTone.of(context);
              return ConstrainedBox(
                constraints: BoxConstraints(
                    minHeight:
                        detail == null ? m.rowHeight : m.rowHeightTall),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
                  child: Row(children: [
                    Icon(icon, size: m.iconSize, color: tone.secondary),
                    const SizedBox(width: RensiSpace.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: (active ? t.bodyStrong : t.body)
                                  .copyWith(color: tone.primary)),
                          if (detail != null)
                            Text(detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.label
                                    .copyWith(color: tone.secondary)),
                        ],
                      ),
                    ),
                    if (active)
                      Icon(RensiIcons.check,
                          size: m.iconSize, color: tone.accent),
                  ]),
                ),
              );
            }),
          ),
        );

    final rows = [
      for (final p in playlists)
        row(
          id: p.id,
          icon: p.type == PlaylistType.xtream
              ? RensiIcons.backup
              : RensiIcons.source,
          title: p.name,
          detail: PlaylistUtils.typeName(p),
          active: p.id == activeId,
          autofocus: p.id == activeId,
          choice: _UseSource(p),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: RensiSpace.s2),
        child: Divider(height: 1, color: c.hairline),
      ),
      row(
        id: 'add',
        icon: RensiIcons.add,
        title: loc.nav_source_add,
        autofocus: !hasActive,
        choice: const _AddSource(),
      ),
      if (playlists.length > 1)
        row(
          id: 'sort',
          icon: RensiIcons.sort,
          title: loc.nav_sources_order,
          choice: const _SortSources(),
        ),
      row(
        id: 'manage',
        icon: RensiIcons.edit,
        title: loc.nav_source_manage,
        choice: const _ManageSources(),
      ),
    ];

    return CallbackShortcuts(
      bindings: {
        // ESCAPE no cierra un diálogo cuyo foco está en una lista propia.
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            RensiSpace.s5, m.isTv ? m.marginV : 0, RensiSpace.s5, 0),
        child: Column(
          mainAxisSize: m.isTv ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(loc.nav_sources_title,
                  style: t.title.copyWith(color: c.text)),
            ),
            const SizedBox(height: RensiSpace.s4),
            Flexible(
              child: ListView(
                shrinkWrap: !m.isTv,
                padding: EdgeInsets.only(
                    bottom: m.isTv ? m.marginV : RensiSpace.s4),
                children: rows,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
