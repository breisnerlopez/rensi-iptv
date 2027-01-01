// Lo que se puede hacer con un título del catálogo de la TV: verlo allí, abrir
// su ficha, guardarlo para después y, si es una serie, elegir episodio.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../controllers/companion_models.dart';
import '../../controllers/companion_search_model.dart';
import '../../l10n/localization_extension.dart';
import '../../services/commands/areas/companion_commands.dart';
import 'companion_parts.dart';
import 'companion_texts.dart';

/// «Ver en la TV» de un toque, con su aviso de cómo acabó. true si se abrió.
Future<bool> companionWatch(
  BuildContext context,
  CompanionController controller,
  TvEntry entry, {
  bool resume = true,
}) async {
  final loc = context.loc;
  companionAnnounce(context, loc.mtv_opening);
  final r = await controller.watch(entry, resume: resume);
  if (!context.mounted) return r.ok;
  if (r.ok) {
    companionSay(context, loc.mtv_opened);
  } else if (r.error == CompanionCode.parental) {
    // No es un fallo: se abrirá cuando escriban el PIN allí.
    companionSay(context, loc.mtv_err_parental_detail);
  } else {
    companionSay(context, companionError(loc, r.error), error: true);
  }
  return r.ok;
}

Future<void> showCompanionEntry(
  BuildContext context,
  CompanionController controller,
  TvEntry entry, {
  CompanionSearchModel? model,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _EntrySheet(controller, entry, model: model, host: context),
    );

class _EntrySheet extends StatefulWidget {
  const _EntrySheet(this.controller, this.entry,
      {this.model, required this.host});
  final CompanionController controller;
  final TvEntry entry;
  final CompanionSearchModel? model;

  /// La pantalla de debajo: ahí se dicen los avisos al cerrar la hoja.
  final BuildContext host;

  @override
  State<_EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends State<_EntrySheet> {
  String? _busy;
  bool? _saved;

  CompanionController get c => widget.controller;
  TvEntry get e => widget.entry;

  @override
  void initState() {
    super.initState();
    _saved = e.saved;
    if (_saved == null) unawaited(_askSaved());
  }

  Future<void> _askSaved() async {
    final r = await c.send(LibraryCommands.saved, e.keyArgs, true);
    if (mounted && r.ok) setState(() => _saved = r.data['saved'] == true);
  }

  Future<void> _watch({required bool resume}) async {
    setState(() => _busy = resume ? 'resume' : 'watch');
    final ok = await companionWatch(widget.host, c, e, resume: resume);
    if (!mounted) return;
    setState(() => _busy = null);
    if (ok) Navigator.of(context).pop();
  }

  Future<void> _detail() async {
    final loc = context.loc;
    setState(() => _busy = 'detail');
    final r = await c.openDetail(e);
    if (!mounted) return;
    setState(() => _busy = null);
    if (!widget.host.mounted) return;
    if (r.ok) {
      Navigator.of(context).pop();
      companionSay(widget.host, loc.mtv_detail_opened);
    } else {
      companionSay(widget.host, companionError(loc, r.error),
          error: r.error != CompanionCode.parental);
    }
  }

  Future<void> _save() async {
    final loc = context.loc;
    final on = !(_saved ?? false);
    setState(() => _busy = 'save');
    final r = await c.save(e.keyArgs, on);
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (r.ok) _saved = r.data['saved'] == true;
    });
    if (r.ok) widget.model?.markSaved(e, _saved ?? on);
    if (!widget.host.mounted) return;
    companionSay(
        widget.host,
        r.ok
            ? ((_saved ?? on) ? loc.mtv_saved : loc.mtv_unsaved)
            : companionError(loc, r.error),
        error: !r.ok);
  }

  void _episodes() {
    final show = e.show;
    if (show == null) return;
    final title = entryTitle(context.loc, e);
    Navigator.of(context).pop();
    showCompanionEpisodes(widget.host, c, show, title);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = RensiColors.of(context);
    final t = RensiType.of(context);
    final subtitle = entrySubtitle(loc, e);
    final resumable = !e.isShow && e.posMs > 0;
    final saved = _saved ?? false;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          RensiSpace.s4, 0, RensiSpace.s4, RensiSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CompanionPoster(e, width: 64),
              const SizedBox(width: RensiSpace.s4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(entryTitle(loc, e),
                          style: t.heading.copyWith(color: colors.text)),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(subtitle,
                          style: t.caption.copyWith(color: colors.text2)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: RensiSpace.s4),
          if (e.isShow)
            _Action(
              id: 'episodes',
              primary: true,
              icon: RensiIcons.episodes,
              label: loc.mtv_episodes,
              onPressed: _busy == null ? _episodes : null,
            )
          else ...[
            _Action(
              id: 'watch',
              primary: true,
              icon: RensiIcons.cast,
              label:
                  resumable ? loc.mtv_resume_at(clock(e.posMs)) : loc.mtv_watch,
              busyLabel: loc.mtv_opening,
              busy: _busy == (resumable ? 'resume' : 'watch'),
              onPressed:
                  _busy == null ? () => _watch(resume: resumable) : null,
            ),
            if (resumable)
              _Action(
                id: 'restart',
                icon: RensiIcons.restart,
                label: loc.mtv_restart,
                busyLabel: loc.mtv_opening,
                busy: _busy == 'watch',
                onPressed: _busy == null ? () => _watch(resume: false) : null,
              ),
          ],
          if (!e.isLive)
            _Action(
              id: 'detail',
              icon: RensiIcons.info,
              label: loc.mtv_detail,
              busy: _busy == 'detail',
              onPressed: _busy == null ? _detail : null,
            ),
          _Action(
            id: 'save',
            icon: saved ? RensiIcons.myListOn : RensiIcons.myList,
            label: saved ? loc.mtv_unsave : loc.mtv_save,
            busy: _busy == 'save',
            onPressed: _busy == null ? _save : null,
          ),
        ],
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.id,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.busy = false,
    this.busyLabel,
  });
  final String id;
  final IconData icon;
  final String label;
  final String? busyLabel;
  final VoidCallback? onPressed;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final text = Text(busy ? (busyLabel ?? label) : label,
        textAlign: TextAlign.center);
    final leading = busy
        ? const SizedBox.square(
            dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
        : Icon(icon);
    return Padding(
      padding: const EdgeInsets.only(bottom: RensiSpace.s2),
      child: primary
          ? FilledButton.icon(
              key: ValueKey('companion:entry:$id'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(kCompanionTap)),
              onPressed: onPressed,
              icon: leading,
              label: text,
            )
          : OutlinedButton.icon(
              key: ValueKey('companion:entry:$id'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(kCompanionTap)),
              onPressed: onPressed,
              icon: leading,
              label: text,
            ),
    );
  }
}

// ── Episodios ───────────────────────────────────────────────────────────────

Future<void> showCompanionEpisodes(
  BuildContext context,
  CompanionController controller,
  ShowKey show,
  String title,
) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.9,
        child: _EpisodesSheet(controller, show, title, host: context),
      ),
    );

class _EpisodesSheet extends StatefulWidget {
  const _EpisodesSheet(this.controller, this.show, this.title,
      {required this.host});
  final CompanionController controller;
  final ShowKey show;
  final String title;
  final BuildContext host;

  @override
  State<_EpisodesSheet> createState() => _EpisodesSheetState();
}

class _EpisodesSheetState extends State<_EpisodesSheet> {
  List<TvEntry>? _all;
  String? _error;
  int? _season;
  String? _opening;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _all = null;
    });
    final r = await widget.controller.episodesOf(widget.show);
    if (!mounted) return;
    setState(() {
      if (r.ok) {
        final all = _all = TvEntry.listFromWire(r.data['items']);
        final seasons = _seasons(all);
        _season = seasons.isEmpty ? null : seasons.first;
      } else {
        _error = r.error;
      }
    });
  }

  static List<int> _seasons(List<TvEntry> all) =>
      ({for (final e in all) e.season ?? 0}.toList()..sort());

  Future<void> _watch(TvEntry e) async {
    setState(() => _opening = e.id);
    final ok = await companionWatch(widget.host, widget.controller, e,
        resume: false);
    if (!mounted) return;
    setState(() => _opening = null);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = RensiColors.of(context);
    final t = RensiType.of(context);
    final all = _all;
    final Widget body;
    if (_error != null) {
      body = _error == CompanionCode.notFound
          ? CompanionState(
              icon: RensiIcons.episodes,
              title: loc.mtv_results_none_title,
              message: loc.mtv_episodes_none,
              action: loc.mtv_close,
              onAction: () => Navigator.of(context).pop(),
            )
          : CompanionState(
              icon: RensiIcons.error,
              isError: true,
              title: loc.mtv_load_failed_title,
              message: companionError(loc, _error),
              action: loc.mtv_retry,
              onAction: _load,
            );
    } else if (all == null) {
      body = CompanionBusy(loc.mtv_episodes_loading);
    } else if (all.isEmpty) {
      body = CompanionState(
        icon: RensiIcons.episodes,
        title: loc.mtv_results_none_title,
        message: loc.mtv_episodes_none,
        action: loc.mtv_close,
        onAction: () => Navigator.of(context).pop(),
      );
    } else {
      final seasons = _seasons(all);
      final shown = [
        for (final e in all)
          if ((e.season ?? 0) == _season) e
      ];
      body = Column(
        children: [
          if (seasons.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                  horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
              child: Row(
                children: [
                  for (final s in seasons)
                    Padding(
                      padding:
                          const EdgeInsetsDirectional.only(end: RensiSpace.s2),
                      child: ChoiceChip(
                        key: ValueKey('companion:season:$s'),
                        label: Text(loc.mtv_season_n('$s')),
                        selected: s == _season,
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: (_) => setState(() => _season = s),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final e = shown[i];
                return CompanionEntryRow(
                  key: ValueKey('companion:episode:${e.id}'),
                  entry: e,
                  busy: _opening == e.id,
                  onOpen: () => _watch(e),
                  onWatch: _opening == null ? () => _watch(e) : null,
                );
              },
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
          child: Semantics(
            header: true,
            child: Text(widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.heading.copyWith(color: colors.text)),
          ),
        ),
        Expanded(child: body),
      ],
    );
  }
}
