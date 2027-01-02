// Mi lista → Descargas: lo que baja, lo que hay para ver sin red y cuánto
// ocupa. Funciona sin conexión y sin lista activa.
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../database/database.dart';
import '../design/design.dart';
import '../l10n/app_localizations.dart';
import '../l10n/localization_extension.dart';
import '../repositories/prefs/descargas_prefs.dart';
import '../services/download_service.dart';
import 'downloads/download_menu.dart';
import 'downloads/download_settings.dart';
import 'downloads/download_texts.dart';
import 'downloads/import_video.dart';
import 'downloads/play_download.dart';

export 'downloads/import_video.dart' show importLocalVideo;

/// Rótulo de la entrada a Descargas: en la TV avisa de que es vista previa.
String downloadsEntryTitle(BuildContext context) =>
    RensiFormFactor.of(context).isTv
        ? context.loc.des_preview_entry
        : context.loc.downloads_title;

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  final _service = DownloadService.instance;
  late final StreamSubscription<List<Download>> _sub;
  final _nodes = <int, FocusNode>{};
  List<Download>? _rows;
  int? _focused;
  int? _freeBytes;
  int _quotaGb = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_service.enablePreview());
    unawaited(_service.network());
    _sub = _service.watchAll().listen(_onRows);
    _loadSpace();
  }

  @override
  void dispose() {
    _sub.cancel();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _node(int id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'descarga $id'));

  Future<void> _loadSpace() async {
    try {
      final free = (await _service.selectedVolume())?.freeBytes;
      final quota = await dlQuotaGb.read();
      if (!mounted) return;
      setState(() {
        _freeBytes = free;
        _quotaGb = quota;
      });
    } catch (_) {/* se enseña solo lo ocupado */}
  }

  static bool _done(Download d) => d.status == 'complete';

  void _onRows(List<Download> rows) {
    final before = _rows ?? const [];
    // Primero lo que está en marcha, en el orden en que bajará; después lo
    // descargado, lo último arriba y los episodios de una tanda en su orden.
    final sorted = [
      ...rows.where((d) => !_done(d)).toList()
        ..sort((a, b) {
          final t = a.addedAt.compareTo(b.addedAt);
          return t != 0 ? t : a.id.compareTo(b.id);
        }),
      ...rows.where(_done).toList()
        ..sort((a, b) {
          final t = b.addedAt.compareTo(a.addedAt);
          return t != 0 ? t : a.id.compareTo(b.id);
        }),
    ];
    final focused = _focused;
    setState(() => _rows = sorted);
    if (before.length != sorted.length ||
        before.where(_done).length != sorted.where(_done).length) {
      _loadSpace();
    }
    final ids = {for (final d in sorted) d.id};
    if (focused != null && !ids.contains(focused)) {
      // La fila enfocada desapareció: el foco pasa a la que ocupa su sitio.
      final at = before.indexWhere((d) => d.id == focused);
      _focused = null;
      if (sorted.isNotEmpty && at >= 0) {
        _node(sorted[at.clamp(0, sorted.length - 1)].id).requestFocus();
      }
    }
    _nodes.removeWhere((id, node) {
      if (ids.contains(id)) return false;
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
      return true;
    });
  }

  Future<void> _settings() async {
    await showDownloadSettings(context);
    await _loadSpace();
  }

  Future<void> _toggleAll(bool pause) async {
    final rows = _rows ?? const [];
    // Del final al principio: si no, al parar una empezaría la siguiente.
    for (final d in rows.reversed.toList()) {
      if (pause && (d.status == 'downloading' || d.status == 'queued')) {
        await _service.pause(d.id);
      }
    }
    if (pause) return;
    for (final d in rows) {
      if (d.status == 'paused') await _service.resume(d.id);
    }
  }

  // Actúa sin preguntar (botones directos): solo con el mando de la TV.
  @override
  Widget build(BuildContext context) => TvOnlyScreen(
      reason: 'descargas', child: Builder(builder: _screen));

  Widget _screen(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final rows = _rows;
    final moving = rows?.any(
            (d) => d.status == 'downloading' || d.status == 'queued') ??
        false;
    final paused = rows?.any((d) => d.status == 'paused') ?? false;
    final actions = [
      if (moving || paused)
        (
          id: 'todas',
          icon: moving ? RensiIcons.pause : RensiIcons.play,
          label: moving ? loc.des_pause_all : loc.des_resume_all,
          run: () => unawaited(_toggleAll(moving)),
        ),
      (
        id: 'importar',
        icon: RensiIcons.add,
        label: loc.import_file,
        run: () => unawaited(importLocalVideo(context)),
      ),
      (
        id: 'ajustes',
        icon: RensiIcons.settings,
        label: loc.des_settings,
        run: () => unawaited(_settings()),
      ),
    ];
    return RensiScreen(
      appBar: m.isTv
          ? null
          : AppBar(
              title: Text(loc.downloads_title),
              actions: [
                for (final a in actions)
                  IconButton(
                    key: ValueKey('f:descargas:${a.id}'),
                    tooltip: a.label,
                    icon: Icon(a.icon),
                    onPressed: a.run,
                  ),
              ],
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (m.isTv)
            Padding(
              padding: EdgeInsets.fromLTRB(
                  m.marginH, m.marginV, m.marginH, RensiSpace.s3),
              child: Row(children: [
                Expanded(
                  child: Text(
                    downloadsEntryTitle(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RensiType.of(context).title,
                  ),
                ),
                for (final a in actions)
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.only(start: RensiSpace.s2),
                    child: RensiButton(
                      key: ValueKey('f:descargas:${a.id}'),
                      label: a.label,
                      icon: a.icon,
                      compact: true,
                      onPressed: a.run,
                    ),
                  ),
              ]),
            ),
          ValueListenableBuilder(
            valueListenable: _service.offline,
            builder: (context, offline, _) =>
                offline ? const _OfflineBar() : const SizedBox.shrink(),
          ),
          if (rows != null && rows.isNotEmpty)
            _Usage(rows: rows, freeBytes: _freeBytes, quotaGb: _quotaGb),
          Expanded(child: _body(context, rows)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, List<Download>? rows) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    if (rows == null) return const Center(child: RensiLoadingDots());
    if (rows.isEmpty) {
      return RensiStateView.empty(
        icon: RensiIcons.download,
        title: loc.downloads_empty,
        message: loc.des_empty_help,
        actionLabel: loc.import_file,
        onAction: () => importLocalVideo(context),
        autofocus: m.isTv,
      );
    }
    final firstDone = rows.indexWhere(_done);
    // Títulos de grupo solo si hay de las dos clases.
    final split = firstDone > 0;
    return ValueListenableBuilder(
      valueListenable: _service.deleting,
      builder: (context, deleting, _) => ListView.builder(
        padding: EdgeInsets.fromLTRB(
            m.marginH, 0, m.marginH, m.marginV + MediaQuery.paddingOf(context).bottom),
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final d = rows[i];
          final row = _DownloadRow(
            key: ValueKey('f:descarga:${d.id}'),
            download: d,
            deleting: deleting.contains(d.id),
            focusNode: _node(d.id),
            autofocus: m.isTv && i == 0,
            onFocusChange: (on) {
              if (on) _focused = d.id;
            },
          );
          final header = !split
              ? null
              : i == 0
                  ? loc.des_in_progress
                  : i == firstDone
                      ? loc.des_on_device
                      : null;
          if (header == null) return row;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_Header(header), row],
          );
        },
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.only(
            start: RensiSpace.s3, top: RensiSpace.s3, bottom: RensiSpace.s1),
        child: Semantics(
          header: true,
          child: Text(
            text.toUpperCase(),
            style: RensiType.of(context)
                .caption
                .weight(700)
                .copyWith(color: RensiColors.of(context).accentText),
          ),
        ),
      );
}

class _OfflineBar extends StatelessWidget {
  const _OfflineBar();

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    return Container(
      margin: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, RensiSpace.s3),
      padding: const EdgeInsets.symmetric(
          horizontal: RensiSpace.s3, vertical: RensiSpace.s2),
      decoration: BoxDecoration(
          color: c.surface2, borderRadius: RensiRadius.controlAll),
      child: Row(children: [
        Icon(RensiIcons.offline, size: m.iconSize, color: c.accentText),
        const SizedBox(width: RensiSpace.s2),
        Expanded(
          child: Text(context.loc.des_offline,
              style: RensiType.of(context).body.copyWith(color: c.text)),
        ),
      ]),
    );
  }
}

/// Lo ocupado y lo que queda de verdad.
class _Usage extends StatelessWidget {
  const _Usage({
    required this.rows,
    required this.freeBytes,
    required this.quotaGb,
  });

  final List<Download> rows;
  final int? freeBytes;
  final int quotaGb;

  String _text(AppLocalizations loc, int used) => [
        loc.des_used(formatDownloadBytes(used)),
        if (freeBytes != null) loc.des_free(formatDownloadBytes(freeBytes!)),
        if (quotaGb > 0) loc.des_quota_now('$quotaGb GB'),
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final used = rows.fold(0, (sum, d) => sum + d.bytesDownloaded);
    final quota = quotaGb * 1024 * 1024 * 1024;
    final room = quota > 0
        ? quota
        : freeBytes == null
            ? null
            : used + freeBytes!;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          m.marginH + RensiSpace.s3, 0, m.marginH + RensiSpace.s3, RensiSpace.s2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _text(context.loc, used),
            style: RensiType.of(context)
                .caption
                .copyWith(color: RensiColors.of(context).text2),
          ),
          if (room != null && room > 0)
            Padding(
              padding: const EdgeInsets.only(top: RensiSpace.s1),
              child: RensiProgressBar(value: used / room),
            ),
        ],
      ),
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({
    super.key,
    required this.download,
    required this.deleting,
    required this.focusNode,
    required this.autofocus,
    required this.onFocusChange,
  });

  final Download download;
  final bool deleting;
  final FocusNode focusNode;
  final bool autofocus;
  final ValueChanged<bool> onFocusChange;

  void _menu(BuildContext context) => unawaited(showDownloadMenu(
        context,
        download,
        onDelete: () => DownloadService.instance.deleteWithUndo(download.id),
      ));

  @override
  Widget build(BuildContext context) {
    final d = download;
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final complete = d.status == 'complete';
    final showBar =
        !deleting && (d.status == 'downloading' || d.status == 'paused');
    return RensiListRow(
      focusNode: focusNode,
      autofocus: autofocus,
      onFocusChange: onFocusChange,
      title: d.title,
      subtitle: deleting ? loc.des_deleted : downloadStatusText(loc, d),
      icon: deleting ? RensiIcons.delete : null,
      leading: deleting
          ? null
          : SizedBox(
              width: m.isTv ? 28 : 36,
              height: m.isTv ? 42 : 54,
              child: RensiArtwork(url: d.imagePath, title: d.title, logo: true),
            ),
      value: deleting ? loc.des_undo : null,
      trailing: deleting
          ? null
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (showBar)
                SizedBox(
                  width: m.isTv ? 120 : 56,
                  child: RensiProgressBar(value: downloadFraction(d) ?? 0),
                )
              else if (complete)
                Icon(RensiIcons.play, size: m.iconSize),
              // En táctil, lo mismo que la pulsación larga pero a la vista.
              if (!m.isTv)
                IconButton(
                  tooltip: loc.des_more,
                  icon: const Icon(RensiIcons.more),
                  onPressed: () => _menu(context),
                ),
            ]),
      onPressed: deleting
          ? () => DownloadService.instance.undoDelete(d.id)
          : complete
              ? () => unawaited(playDownload(context, d))
              : () => _menu(context),
      onLongPress: deleting ? null : () => _menu(context),
    );
  }
}
