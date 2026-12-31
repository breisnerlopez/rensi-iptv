import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/drive/drive_player_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_catalog.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

/// «1 h 42 min · 8,4 GB · MKV · Subtítulos»
String driveVideoFacts(BuildContext context, DriveVideo v) {
  final l = context.loc;
  return [
    if (v.duration != null) l.drv_minutes(v.duration!.inMinutes),
    if (v.size > 0) driveBytes(v.size),
    if (v.extension.isNotEmpty) v.extension.toUpperCase(),
    if (v.subtitles.isNotEmpty) l.drv_has_subtitles,
  ].join(' · ');
}

/// Abre un resultado de `DriveCatalog`. Falso si [match] no es de Drive: se abre
/// como siempre.
Future<bool> openDriveMatch(
  BuildContext context,
  LocalContentMatch match, {
  DriveService? service,
}) async {
  if (!DriveCatalog.owns(match)) return false;
  final s = service ?? await DriveService.instance();
  await s.library.load();
  final found = DriveCatalog.resolve(s.library, match);
  if (!context.mounted) return true;
  if (found == null) {
    RensiToast.show(context, context.loc.drv_err_not_found, isError: true);
    return true;
  }
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) =>
        DriveTitleScreen(service: s, video: found.$1, series: found.$2),
  ));
  return true;
}

/// Ficha de una película o de una serie de Drive.
class DriveTitleScreen extends StatefulWidget {
  const DriveTitleScreen({
    super.key,
    required this.service,
    required this.video,
    this.series,
    this.onPlay,
  });

  final DriveService service;
  final DriveVideo video;
  final DriveSeries? series;

  /// Sustituible en los tests.
  final void Function(BuildContext context, DriveVideo video)? onPlay;

  @override
  State<DriveTitleScreen> createState() => _DriveTitleScreenState();
}

class _DriveTitleScreenState extends State<DriveTitleScreen> {
  Map<String, WatchHistory>? _history;
  StreamSubscription<void>? _sub;
  int? _season;

  @override
  void initState() {
    super.initState();
    _sub = EventBus()
        .on<Object?>('history_changed')
        .listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final rows = await WatchHistoryService().getWatchHistoryByContentType(
      widget.series == null ? ContentType.vod : ContentType.series,
      DrivePlayback.playlistId,
    );
    if (!mounted) return;
    setState(() => _history = {for (final h in rows) h.streamId: h});
  }

  WatchHistory? _of(DriveVideo v) =>
      _history?[DrivePlayback.streamIdOf(v.id)];

  static double _progress(WatchHistory? h) {
    final total = h?.totalDuration?.inMilliseconds ?? 0;
    return total <= 0 ? 0 : (h!.watchDuration?.inMilliseconds ?? 0) / total;
  }

  /// Empezado y sin terminar: hay algo que reanudar.
  bool _resumable(DriveVideo v) {
    final h = _of(v);
    return h != null && resumableFrom([h]).isNotEmpty;
  }

  /// El episodio que toca: el último a medias, o el siguiente al último visto.
  DriveVideo _next(DriveSeries s) {
    DriveVideo? last;
    for (final e in s.episodes) {
      final h = _of(e);
      if (h != null &&
          (last == null || h.lastWatched.isAfter(_of(last)!.lastWatched))) {
        last = e;
      }
    }
    if (last == null) return s.episodes.first;
    if (_resumable(last) || !_of(last)!.isWatched) return last;
    final i = s.episodes.indexOf(last) + 1;
    return i < s.episodes.length ? s.episodes[i] : s.episodes.first;
  }

  void _play(DriveVideo v, {bool startOver = false}) {
    final play = widget.onPlay;
    if (play != null) return play(context, v);
    unawaited(
        openDriveVideo(context, widget.service, v, startOver: startOver));
  }

  static String _time(Duration d) {
    String two(int n) => '$n'.padLeft(2, '0');
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  @override
  Widget build(BuildContext context) {
    // El foco inicial depende del historial: se espera a tenerlo (es local).
    if (_history == null) {
      return DrivePage(title: widget.video.title, child: const SizedBox());
    }
    final series = widget.series;
    final m = RensiMetrics.of(context);
    return DrivePage(
      title: series == null ? widget.video.displayTitle : series.title,
      child: series == null
          ? _movie(context)
          : m.isTv
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    width: 300,
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                          m.marginH, 0, RensiSpace.s4, m.marginV),
                      child: _info(context, series.poster, series.title,
                          series.overview,
                          posterWidth: 150),
                    ),
                  ),
                  Expanded(child: _episodes(context, series)),
                ])
              : _episodes(context, series),
    );
  }

  Widget _info(
    BuildContext context,
    String poster,
    String title,
    String overview, {
    required double posterWidth,
  }) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: posterWidth,
        height: posterWidth * 1.5,
        child: RensiArtwork(url: poster, title: title),
      ),
      if (overview.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: RensiSpace.s3),
          child: Text(
            overview,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: t.body.copyWith(color: c.text2),
          ),
        ),
    ]);
  }

  Widget _movie(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final v = widget.video;
    final resume = _resumable(v);
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(driveVideoFacts(context, v), style: t.bodyLarge),
        const SizedBox(height: RensiSpace.s1),
        Text(v.fileName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.label.copyWith(color: c.text2)),
        if (v.overview.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s3),
            child: Text(v.overview,
                maxLines: m.isTv ? 6 : 12,
                overflow: TextOverflow.ellipsis,
                style: t.bodyLarge),
          ),
        const SizedBox(height: RensiSpace.s5),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          RensiButton.primary(
            key: const ValueKey('f:drive-ficha:reproducir'),
            label: resume
                ? l.drv_resume_at(_time(_of(v)!.watchDuration!))
                : l.drv_play,
            icon: RensiIcons.play,
            autofocus: true,
            onPressed: () => _play(v),
          ),
          if (resume)
            RensiButton(
              key: const ValueKey('f:drive-ficha:cero'),
              label: l.drv_start_over,
              icon: RensiIcons.restart,
              onPressed: () => _play(v, startOver: true),
            ),
        ]),
      ],
    );
    final poster = SizedBox(
      width: m.isTv ? 220 : 140,
      height: m.isTv ? 330 : 210,
      child: RensiArtwork(url: v.poster, title: v.title),
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
      child: m.isTv
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              poster,
              const SizedBox(width: RensiSpace.s6),
              Expanded(child: details),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              poster,
              const SizedBox(height: RensiSpace.s4),
              details,
            ]),
    );
  }

  Widget _episodes(BuildContext context, DriveSeries series) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final next = _next(series);
    final seasons = {for (final e in series.episodes) e.season ?? 1}.toList();
    final season = _season ?? next.season ?? 1;
    final list =
        series.episodes.where((e) => (e.season ?? 1) == season).toList();
    final focusAt = list.indexOf(next).clamp(0, list.length);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (seasons.length > 1)
        SizedBox(
          height: m.isTv ? 44 : m.minTarget,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: m.isTv ? 0 : m.marginH),
            itemCount: seasons.length,
            separatorBuilder: (_, __) => const SizedBox(width: RensiSpace.s2),
            itemBuilder: (_, i) => Align(
              child: RensiPill(
                key: ValueKey('f:drive-ficha:t${seasons[i]}'),
                label: seasons[i] == 0
                    ? l.drv_specials
                    : l.drv_season(seasons[i]),
                selected: seasons[i] == season,
                onPressed: () => setState(() => _season = seasons[i]),
              ),
            ),
          ),
        ),
      Expanded(
        child: ListView.builder(
          key: ValueKey('temporada-$season'),
          controller: ScrollController(
            initialScrollOffset:
                focusAt <= 2 ? 0 : (focusAt - 2) * m.rowHeightTall,
          ),
          padding: EdgeInsets.fromLTRB(
              m.isTv ? 0 : m.marginH, RensiSpace.s2, m.marginH, m.marginV),
          itemCount: list.length,
          itemBuilder: (context, i) {
            final e = list[i];
            final h = _of(e);
            final progress = _progress(h);
            return RensiListRow(
              key: ValueKey('f:drive-ficha:${e.id}'),
              autofocus: i == focusAt,
              selected: e.id == next.id,
              title: l.drv_episode(e.episode!),
              subtitle: [driveVideoFacts(context, e), e.fileName]
                  .where((s) => s.isNotEmpty)
                  .join(' · '),
              icon: h?.isWatched ?? false
                  ? RensiIcons.watchedOn
                  : RensiIcons.play,
              trailing: _resumable(e)
                  ? RensiProgressBar(value: progress, width: 80)
                  : null,
              onPressed: () => _play(e),
            );
          },
        ),
      ),
    ]);
  }
}
