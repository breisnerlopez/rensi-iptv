// Pestaña Buscar: el catálogo de la TV desde el móvil. Sin nada escrito,
// «Seguir viendo» y «Ver después»; al escribir, resultados por tipo con «Ver
// en la TV» a un toque.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../controllers/companion_models.dart';
import '../../controllers/companion_search_model.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../services/commands/areas/companion_commands.dart';
import 'companion_entry_sheet.dart';
import 'companion_parts.dart';
import 'companion_texts.dart';
import '../../widgets/tv/tv_field_traversal.dart';

class CompanionSearchTab extends StatefulWidget {
  const CompanionSearchTab(this.controller, this.model, {super.key});
  final CompanionController controller;
  final CompanionSearchModel model;

  @override
  State<CompanionSearchTab> createState() => _CompanionSearchTabState();
}

class _CompanionSearchTabState extends State<CompanionSearchTab> {
  final _text = TextEditingController();
  String? _opening;
  int _announced = -1;

  CompanionSearchModel get m => widget.model;
  CompanionController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _text.text = m.query;
    m.addListener(_onChange);
    if (m.continueWatching == null && m.watchLater == null) {
      unawaited(m.loadLibrary());
    }
  }

  void _onChange() {
    if (!mounted) return;
    // Al terminar una búsqueda, cuántos hay: quien no ve la lista lo oye.
    if (m.hasQuery && !m.loading && m.error == null && _announced != m.total) {
      _announced = m.total;
      companionAnnounce(context, context.loc.mtv_results_count(m.total));
    } else if (m.loading) {
      _announced = -1;
    }
    setState(() {});
  }

  @override
  void dispose() {
    m.removeListener(_onChange);
    _text.dispose();
    super.dispose();
  }

  Future<void> _watch(TvEntry e) async {
    if (_opening != null) return;
    setState(() => _opening = e.id);
    await companionWatch(context, c, e);
    if (mounted) setState(() => _opening = null);
  }

  void _open(TvEntry e) => showCompanionEntry(context, c, e, model: m);

  Widget _row(TvEntry e, String group) => CompanionEntryRow(
        key: ValueKey('companion:$group:${e.id}'),
        entry: e,
        busy: _opening == e.id,
        onOpen: () => _open(e),
        onWatch: e.isShow ? null : () => _watch(e),
      );

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              RensiSpace.s4, RensiSpace.s3, RensiSpace.s4, RensiSpace.s2),
          child: TvFieldTraversal(child: TextField(
            key: const ValueKey('companion:search:field'),
            controller: _text,
            textInputAction: TextInputAction.search,
            autocorrect: false,
            decoration: InputDecoration(
              hintText: loc.mtv_search_hint,
              labelText: loc.mtv_tab_search,
              prefixIcon: const Icon(RensiIcons.search),
              border: const OutlineInputBorder(),
              suffixIcon: _text.text.isEmpty
                  ? null
                  : IconButton(
                      key: const ValueKey('companion:search:clear'),
                      tooltip: loc.mtv_search_clear,
                      icon: const Icon(RensiIcons.close),
                      onPressed: () {
                        _text.clear();
                        m.setQuery('');
                      },
                    ),
            ),
            onChanged: m.setQuery,
            onSubmitted: (_) => m.again(),
          )),
        ),
        Expanded(child: m.hasQuery ? _results(loc) : _library(loc)),
      ],
    );
  }

  // ── Resultados ────────────────────────────────────────────────────────────

  Widget _results(AppLocalizations loc) {
    if (m.loading && m.isEmpty) return CompanionBusy(loc.mtv_searching);
    final error = m.error;
    if (error != null) return _failed(loc, error, m.again);
    if (m.isEmpty) {
      return CompanionState(
        key: const ValueKey('companion:search:none'),
        icon: RensiIcons.search,
        title: loc.mtv_results_none_title,
        message: loc.mtv_results_none(m.query.trim()),
      );
    }
    String title(String type) => switch (type) {
          CatalogEntry.vod => loc.mtv_movies,
          CatalogEntry.show => loc.mtv_shows,
          _ => loc.mtv_channels,
        };
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: RensiSpace.s5),
      children: [
        for (final type in CompanionSearchModel.types)
          if (m.resultsOf(type).isNotEmpty) ...[
            CompanionSectionTitle(title(type)),
            for (final e in m.resultsOf(type)) _row(e, 'result'),
            if (m.hasMore(type))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
                child: TextButton(
                  key: ValueKey('companion:more:$type'),
                  style: TextButton.styleFrom(
                      minimumSize: const Size.fromHeight(kCompanionTap)),
                  onPressed:
                      m.isLoadingMore(type) ? null : () => m.loadMore(type),
                  child: Text(m.isLoadingMore(type)
                      ? loc.mtv_searching
                      : loc.mtv_more),
                ),
              ),
          ],
      ],
    );
  }

  Widget _failed(AppLocalizations loc, String error, VoidCallback again) =>
      error == CompanionCode.noSource
          ? CompanionState(
              key: const ValueKey('companion:search:no-source'),
              icon: RensiIcons.source,
              title: loc.mtv_no_source_title,
              message: loc.mtv_no_source,
              action: loc.mtv_retry,
              onAction: again,
            )
          : CompanionState(
              key: const ValueKey('companion:search:error'),
              icon: RensiIcons.error,
              isError: true,
              title: loc.mtv_load_failed_title,
              message: companionError(loc, error),
              action: loc.mtv_retry,
              onAction: again,
            );

  // ── Portada ───────────────────────────────────────────────────────────────

  Widget _library(AppLocalizations loc) {
    final cont = m.continueWatching, later = m.watchLater;
    if (cont == null && later == null) {
      final error = m.libraryError;
      if (error != null && !m.libraryLoading) {
        return _failed(loc, error, m.loadLibrary);
      }
      return CompanionBusy(loc.mtv_tracks_loading);
    }
    final colors = RensiColors.of(context);
    final t = RensiType.of(context);
    Widget empty(String text) => Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s4, vertical: RensiSpace.s3),
          child: Text(text, style: t.body.copyWith(color: colors.text2)),
        );
    return RefreshIndicator(
      onRefresh: m.loadLibrary,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: RensiSpace.s5),
        children: [
          CompanionSectionTitle(loc.mtv_continue),
          if (cont == null || cont.isEmpty)
            empty(loc.mtv_continue_empty)
          else
            for (final e in cont) _row(e, 'continue'),
          CompanionSectionTitle(loc.mtv_later),
          if (later == null || later.isEmpty)
            empty(loc.mtv_later_empty)
          else
            for (final e in later) _row(e, 'later'),
        ],
      ),
    );
  }
}
