import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/focus_grid.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/home/home_tv.dart';

/// «Seguir viendo → Ver todo»: todo lo que está a medias, en rejilla y con las
/// mismas tarjetas que el carril del Inicio.
class ContinueWatchingAllScreen extends StatefulWidget {
  const ContinueWatchingAllScreen({
    super.key,
    required this.listenable,
    required this.itemsBuilder,
    required this.onResume,
    this.title,
    this.actions = const [],
    this.onSettings,
    required this.onRemove,
  });

  /// Por defecto, «Seguir viendo».
  final String? title;

  /// Botones bajo el título.
  final List<Widget> actions;

  /// Donde no hay raíl: MENU en una tarjeta ofrece también Ajustes.
  final VoidCallback? onSettings;

  /// El controlador del historial: al reanudar o retirar algo, la rejilla se
  /// rehace sin salir de la pantalla.
  final Listenable listenable;

  /// La lista ya filtrada y ordenada, recalculada en cada aviso.
  final List<WatchHistory> Function() itemsBuilder;
  final void Function(WatchHistory) onResume;

  /// Quitar de «Seguir viendo», ya confirmado.
  final void Function(WatchHistory) onRemove;

  @override
  State<ContinueWatchingAllScreen> createState() =>
      _ContinueWatchingAllScreenState();
}

class _ContinueWatchingAllScreenState extends State<ContinueWatchingAllScreen> {
  Map<String, EpisodeLabel> _episodes = const {};

  @override
  void initState() {
    super.initState();
    _loadEpisodes();
  }

  Future<void> _loadEpisodes() async {
    try {
      final labels = await loadEpisodeLabels(widget.itemsBuilder());
      if (mounted) setState(() => _episodes = labels);
    } catch (_) {
      // Solo son rótulos: queda el título del historial.
    }
  }

  Future<void> _confirmRemove(WatchHistory h) async {
    if (await confirmRemoveFromHistory(context) && mounted) widget.onRemove(h);
  }

  Future<void> _menu(BuildContext card, WatchHistory h, String title) async {
    final settings = widget.onSettings;
    if (settings == null) {
      return showWatchMenu(
        card,
        h,
        title: title,
        onResume: () => widget.onResume(h),
        onRemove: () {
          if (mounted) widget.onRemove(h);
        },
      );
    }
    // Lo enviado desde un teléfono, sin lista: no hay ficha que abrir.
    final open = await remoteNavigable(card, () => showRensiMenu<bool>(card, items: [
      RensiMenuItem(
          label: context.loc.nav_settings,
          icon: RensiIcons.settings,
          value: true),
      RensiMenuItem(
          label: context.loc.remove_from_history,
          icon: RensiIcons.delete,
          destructive: true,
          value: false),
    ]));
    if (open == null || !mounted) return;
    open ? settings() : await _confirmRemove(h);
  }

  @override
  Widget build(BuildContext context) {
    return RensiScreen(
      child: SafeArea(
        bottom: false,
        child: Builder(builder: (context) {
          final m = RensiMetrics.of(context);
          final t = RensiType.of(context);
          final c = RensiColors.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                    m.marginH, m.isTv ? m.marginV : 4, m.marginH, 8),
                child: Row(children: [
                  // Con mando ya está ATRÁS: un botón más solo estorba.
                  if (!m.isTv) ...[
                    const BackButton(),
                    const SizedBox(width: RensiSpace.s1),
                  ],
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(widget.title ?? context.loc.continue_watching,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.title.copyWith(color: c.text)),
                    ),
                  ),
                ]),
              ),
              if (widget.actions.isNotEmpty)
                Padding(
                  padding:
                      EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, RensiSpace.s2),
                  child: Wrap(
                    spacing: RensiSpace.s2,
                    runSpacing: RensiSpace.s2,
                    children: widget.actions,
                  ),
                ),
              Expanded(
                child: ListenableBuilder(
                  listenable: widget.listenable,
                  builder: (context, _) => _grid(context),
                ),
              ),
            ],
          );
        }),
      ),
    );
  }

  /// Una serie es la misma tarjeta aunque se pase al episodio siguiente.
  static String _keyOf(WatchHistory h) => h.seriesId == null
      ? '${h.contentType.name}:${h.streamId}'
      : 'series:${h.seriesId}';

  Widget _grid(BuildContext context) {
    final m = RensiMetrics.of(context);
    final seen = <String>{};
    final items = [
      for (final h in widget.itemsBuilder())
        if (seen.add(_keyOf(h))) h,
    ];
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: m.marginH),
          child: Text(
            context.loc.history_empty_message,
            textAlign: TextAlign.center,
            style: RensiType.of(context)
                .bodyLarge
                .copyWith(color: RensiColors.of(context).text2),
          ),
        ),
      );
    }
    final ring = RensiFocusSpec.reserveOf(context);
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth - 2 * m.marginH;
      final columns =
          ((width + m.cardGap) / (m.landscapeWidth + m.cardGap)).floor().clamp(
              m.isTv ? 4 : 1, 8);
      final card = (width - (columns - 1) * m.cardGap) / columns;
      return FocusGrid(
        padding: EdgeInsets.fromLTRB(
            m.marginH - ring, 0, m.marginH - ring, m.marginV),
        columns: columns,
        rowExtent: card * 9 / 16 + 2 * ring + 56,
        keys: [for (final h in items) _keyOf(h)],
        itemBuilder: (context, i, node) {
          final h = items[i];
          final e = _episodes[h.streamId];
          final title = watchTitle(h, e);
          final caption = watchCaption(context, h, e);
          return Align(
            alignment: AlignmentDirectional.topStart,
            child: Builder(
              builder: (tile) => RensiFocusable(
              key: ValueKey('f:continue_all:${h.seriesId ?? h.streamId}'),
              focusNode: node,
              kind: RensiFocusKind.ring,
              onPressed: () => widget.onResume(h),
              onLongPress: () => _menu(tile, h, title),
              semanticLabel: caption.isEmpty ? title : '$title, $caption',
              footer: ExcludeSemantics(
                child: WatchLabel(
                    width: card - ring, title: title, caption: caption),
              ),
              child: ExcludeSemantics(
                child: WatchThumbnail(
                    entry: h, wideArt: e?.art, width: card, height: card * 9 / 16),
              ),
            )),
          );
        },
      );
    });
  }
}
