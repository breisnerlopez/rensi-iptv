import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/epg/epg_actions.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/screens/epg/epg_mini_guide.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

/// Programación por días de UN canal, en una hoja.
///
/// Señala lo que se emite, pone recordatorios a lo que viene y, si el canal
/// tiene archivo (catch-up), reproduce lo ya emitido que siga en la ventana del
/// proveedor. Sin guía lo dice, no se queda en blanco.
class EpgGuideSheet extends StatefulWidget {
  const EpgGuideSheet({
    super.key,
    required this.channelId,
    required this.playlistId,
    required this.channelName,
    this.streamId,
    this.hasArchive = false,
    this.archiveDays = 0,
    this.categoryId,
    this.channelKey,
    this.onWatch,
    this.beforeArchive,
    this.store,
    this.panel,
    this.clock,
  });

  /// Identificador en la guía (`epg_channel_id` o `tvg-id`).
  final String channelId;
  final String playlistId;
  final String channelName;

  /// Live stream id used to build the catch-up/timeshift URL (null → no catch-up).
  final String? streamId;

  /// Whether this channel exposes a catch-up archive.
  final bool hasArchive;

  /// Days of archive the provider retains (bounds the catch-up window).
  final int archiveDays;

  /// Channel's category, for the parental gate on catch-up playback.
  final String? categoryId;

  /// Clave del canal en la guía; por defecto se deduce de los otros datos.
  final String? channelKey;

  /// OK sobre lo que se emite, si no hay archivo. Null = solo informa.
  final VoidCallback? onWatch;

  /// Se espera antes de abrir algo del archivo (cerrar el vídeo en marcha).
  final Future<void> Function()? beforeArchive;

  final EpgStore? store;
  final EpgPanel? panel;
  final DateTime Function()? clock;

  @override
  State<EpgGuideSheet> createState() => _EpgGuideSheetState();
}

class _EpgGuideSheetState extends State<EpgGuideSheet> {
  Map<DateTime, List<EpgProgramme>>? _days;
  DateTime? _day;
  Set<int> _reminders = {};
  final Map<DateTime, FocusNode> _chips = {};
  ScrollController _scroll = ScrollController();

  String get _key =>
      widget.channelKey ??
      ((widget.streamId ?? '').isNotEmpty
          ? widget.streamId!
          : EpgChannelRef.m3uKey(widget.channelId, widget.channelName));

  int get _archive =>
      widget.hasArchive && (widget.streamId ?? '').isNotEmpty
          ? widget.archiveDays
          : 0;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final n in _chips.values) {
      n.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final now = _now;
    if (widget.store == null) _prepare();
    final playlist = AppState.currentPlaylist?.id == widget.playlistId
        ? AppState.currentPlaylist
        : await getIt<AppDatabase>().getPlaylistById(widget.playlistId);
    final list = await EpgChannelSchedule(
      playlist: playlist,
      channelKey: _key,
      streamId: widget.streamId,
      store: widget.store,
      panel: widget.panel,
    ).load(
      _archive > 0
          ? now.subtract(Duration(days: _archive.clamp(1, 14)))
          : now,
      now.add(const Duration(days: 7)),
      complete: true,
      wanted: () => mounted,
    );
    final reminders = <int>{
      for (final r in await getIt<AppDatabase>().getAllReminders())
        if (r.playlistId == widget.playlistId && r.channelId == _key)
          epgSeconds(r.start),
    };
    if (!mounted) return;
    final days = <DateTime, List<EpgProgramme>>{};
    DateTime dayOf(DateTime t) => DateTime(t.year, t.month, t.day);
    for (final p in list) {
      // Lo que empezó anoche y sigue ahora se busca en hoy.
      final at = p.isLiveAt(epgSeconds(now)) ? now : p.startTime;
      (days[dayOf(at)] ??= []).add(p);
    }
    setState(() {
      _reminders = reminders;
      _days = days;
      final today = dayOf(now);
      _select(days.containsKey(today)
          ? today
          : days.keys.where((d) => d.isAfter(today)).firstOrNull ??
              days.keys.lastOrNull);
    });
  }

  /// Empareja los canales y pide la guía si toca; al llegar, se vuelve a leer.
  void _prepare() {
    final playlist = AppState.currentPlaylist;
    if (_prepared || playlist?.id != widget.playlistId) return;
    _prepared = true;
    unawaited(EpgRefreshService.instance
        .prepare(playlist!)
        .then((_) => mounted ? _load() : null)
        .catchError((Object _) {}));
  }

  bool _prepared = false;

  double get _rowHeight =>
      (RensiMetrics.of(context).isTv ? 48 : 60) *
      math.max(1, MediaQuery.textScalerOf(context).scale(1));

  void _select(DateTime? day) {
    _day = day;
    if (day == null) return;
    _scroll.dispose();
    _scroll = ScrollController(
        initialScrollOffset: math.max(0, _liveIndex(day) - 1) * _rowHeight);
  }

  int _liveIndex(DateTime day) {
    final at = epgSeconds(_now);
    return math.max(0, _days![day]!.indexWhere((p) => p.end > at));
  }

  Future<void> _press(EpgProgramme p) async {
    final now = epgSeconds(_now);
    if (p.start > now) {
      final on = await epgToggleReminder(
        context,
        playlistId: widget.playlistId,
        channelKey: _key,
        channelName: widget.channelName,
        programme: p,
      );
      if (!mounted || on == null) return;
      setState(() => _reminders = on
          ? {..._reminders, p.start}
          : ({..._reminders}..remove(p.start)));
      return;
    }
    if (epgInArchive(p.start, _archive, now)) {
      final navigator = Navigator.of(context);
      final context_ = navigator.context;
      final before = widget.beforeArchive;
      navigator.pop(); // primero se cierra la hoja
      await before?.call();
      if (!context_.mounted) return;
      await epgPlayArchive(context_,
          streamId: widget.streamId!,
          programme: p,
          categoryId: widget.categoryId);
      return;
    }
    if (p.isLiveAt(now)) widget.onWatch?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    return RensiTextScale(
      child: FocusTraversalGroup(
        policy: RensiTraversalPolicy(),
        child: Material(
          color: c.surface,
          borderRadius: RensiRadius.sheetTopOnly,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(m.marginH, RensiSpace.s4, m.marginH,
                  m.isTv ? m.marginV : RensiSpace.s3),
              child: Builder(builder: _content),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final loc = context.loc;
    final days = _days;
    final day = _day;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.channelName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.title.copyWith(color: c.text),
        ),
        const SizedBox(height: RensiSpace.s3),
        if (days == null)
          const Padding(
            padding: EdgeInsets.all(RensiSpace.s6),
            child: Center(child: RensiLoadingDots()),
          )
        else if (day == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: RensiSpace.s5),
            child: RensiButton(
              label: loc.epg_schedule_empty,
              icon: RensiIcons.guide,
              autofocus: true,
              style: RensiButtonStyle.text,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          )
        else ...[
          SizedBox(
            height: RensiMetrics.of(context).minTarget + 4,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final d in days.keys)
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.only(end: RensiSpace.s2),
                    child: Center(
                      child: RensiPill(
                        key: ValueKey('f:programacion:dia${d.month}-${d.day}'),
                        label: epgDay(context, d, _now),
                        selected: d == day,
                        focusNode: _chips.putIfAbsent(d, FocusNode.new),
                        onPressed: () => setState(() => _select(d)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: RensiSpace.s2),
          Flexible(child: _list(context, days[day]!)),
        ],
      ],
    );
  }

  Widget _list(BuildContext context, List<EpgProgramme> list) {
    final now = epgSeconds(_now);
    final live = _liveIndex(_day!);
    return ListView.builder(
      key: ValueKey(_day),
      controller: _scroll,
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemExtent: _rowHeight,
      itemCount: list.length,
      itemBuilder: (context, i) {
        final p = list[i];
        final future = p.start > now;
        final archive = epgInArchive(p.start, _archive, now);
        return RensiFocusable(
          key: ValueKey('f:programacion:$i'),
          autofocus: i == live,
          selected: p.isLiveAt(now),
          onPressed: () => _press(p),
          semanticLabel: '${p.title}, ${epgRange(p.start, p.end)}',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s3),
            child: Center(
              child: Builder(
                builder: (context) => EpgProgrammeLine(
                  programme: p,
                  now: now,
                  trailing: future
                      ? Icon(
                          _reminders.contains(p.start)
                              ? GuiaIcons.reminderOn
                              : GuiaIcons.reminder,
                          size: 20,
                          color: _reminders.contains(p.start)
                              ? RensiTone.of(context).accent
                              : RensiTone.of(context).secondary)
                      : archive
                          ? Icon(RensiIcons.play,
                              size: 20, color: RensiTone.of(context).accent)
                          : null,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
