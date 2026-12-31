import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_panel.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';

/// Programación de UN canal desde la mejor fuente disponible: la guía guardada
/// (sin red) y, si no la hay, el panel, con sus límites (ver [EpgPanel]).
class EpgChannelSchedule {
  EpgChannelSchedule({
    required this.playlist,
    required this.channelKey,
    this.streamId,
    EpgStore? store,
    EpgPanel? panel,
  })  : store = store ?? EpgRepository.instance,
        panel = panel ?? EpgPanel.of(playlist);

  final Playlist? playlist;

  /// `streamId` en Xtream; `EpgChannelRef.m3uKey(tvgId, nombre)` en M3U.
  final String channelKey;
  final String? streamId;
  final EpgStore store;
  final EpgPanel? panel;

  /// [complete]: con lo que falte del resto de días (una petición más).
  Future<List<EpgProgramme>> load(DateTime from, DateTime to,
      {bool complete = false, bool Function()? wanted}) async {
    final id = playlist?.id;
    if (id != null) {
      try {
        final found = await store.range(id, [channelKey], from, to);
        final list = found[channelKey];
        if (list != null && list.isNotEmpty) return list;
      } catch (_) {
        // Sin guía guardada: se prueba con el panel.
      }
    }
    final source = panel, stream = streamId;
    if (source == null || stream == null || stream.isEmpty) return const [];
    var entries = complete
        ? await source.full(stream, wanted: wanted)
        : await source.short(stream, wanted: wanted);
    if (complete && entries.isEmpty) {
      entries = await source.short(stream, wanted: wanted);
    }
    final a = epgSeconds(from), b = epgSeconds(to);
    return [
      for (final e in entries.map(EpgProgramme.fromEntry))
        if (e.end > a && e.start < b) e,
    ];
  }
}

/// Miniguía: lo que se emite en un canal y lo que sigue. Independiente de la
/// pantalla que la monte (lista de canales, banner o capas del reproductor):
/// se alimenta sola y se repinta cada medio minuto.
///
/// ```dart
/// EpgMiniGuide(
///   playlist: AppState.currentPlaylist,
///   channelKey: live.streamId,
///   streamId: live.streamId,
///   items: 3,
///   onSelect: (p) => …,   // sin esto no recibe el foco: solo informa
/// )
/// ```
class EpgMiniGuide extends StatefulWidget {
  const EpgMiniGuide({
    super.key,
    required this.playlist,
    required this.channelKey,
    this.streamId,
    this.items = 2,
    this.onSelect,
    this.autofocus = false,
    this.showEmpty = true,
    this.delay = const Duration(milliseconds: 200),
    this.store,
    this.panel,
    this.clock,
  });

  final Playlist? playlist;
  final String channelKey;
  final String? streamId;

  /// Cuántos programas, contando el que se emite.
  final int items;
  final void Function(EpgProgramme programme)? onSelect;
  final bool autofocus;

  /// «Sin información» cuando no hay guía; con false, no ocupa nada.
  final bool showEmpty;

  /// Lo que se espera quieto antes de pedir: recorriendo canales no se pregunta
  /// por los que solo pasan.
  final Duration delay;
  final EpgStore? store;
  final EpgPanel? panel;
  final DateTime Function()? clock;

  @override
  State<EpgMiniGuide> createState() => _EpgMiniGuideState();
}

class _EpgMiniGuideState extends State<EpgMiniGuide> {
  List<EpgProgramme>? _list;
  Timer? _wait, _tick;
  late EpgStore _store = widget.store ?? EpgRepository.instance;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _store.changes.addListener(_reload);
    _schedule();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final at = epgSeconds(_now);
      final list = _list;
      // Se acabó lo que se sabía: hace falta más.
      if (list != null &&
          list.isNotEmpty &&
          list.where((p) => p.end > at).length < widget.items) {
        _load();
      }
      setState(() {});
    });
  }

  @override
  void didUpdateWidget(EpgMiniGuide old) {
    super.didUpdateWidget(old);
    final store = widget.store ?? EpgRepository.instance;
    if (store != _store) {
      _store.changes.removeListener(_reload);
      _store = store..changes.addListener(_reload);
    }
    if (old.channelKey != widget.channelKey ||
        old.playlist?.id != widget.playlist?.id) {
      _list = null;
      _schedule();
    }
  }

  @override
  void dispose() {
    _store.changes.removeListener(_reload);
    _wait?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  void _reload() {
    if (mounted) _load();
  }

  void _schedule() {
    _wait?.cancel();
    _wait = Timer(widget.delay, _load);
  }

  Future<void> _load() async {
    final key = widget.channelKey;
    bool wanted() => mounted && widget.channelKey == key;
    final now = _now;
    final list = await EpgChannelSchedule(
      playlist: widget.playlist,
      channelKey: key,
      streamId: widget.streamId,
      store: _store,
      panel: widget.panel,
    ).load(now, now.add(const Duration(hours: 24)), wanted: wanted);
    if (wanted()) setState(() => _list = list);
  }

  @override
  Widget build(BuildContext context) {
    final at = epgSeconds(_now);
    final list = _list;
    if (list == null) return const SizedBox.shrink();
    final shown = list.where((p) => p.end > at).take(widget.items).toList();
    final t = RensiType.of(context);
    if (shown.isEmpty) {
      return widget.showEmpty
          ? Text(context.loc.epg_no_info,
              style: t.label
                  .copyWith(color: RensiTone.of(context).tertiary))
          : const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, p) in shown.indexed)
          widget.onSelect == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: RensiSpace.s1),
                  child: EpgProgrammeLine(programme: p, now: at),
                )
              : RensiFocusable(
                  key: ValueKey('f:miniguia:$i'),
                  autofocus: widget.autofocus && i == 0,
                  onPressed: () => widget.onSelect!(p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: RensiSpace.s3, vertical: RensiSpace.s2),
                    child: EpgProgrammeLine(programme: p, now: at),
                  ),
                ),
      ],
    );
  }
}

/// Una línea de programación: hora, título y, si se está emitiendo, progreso.
class EpgProgrammeLine extends StatelessWidget {
  const EpgProgrammeLine({
    super.key,
    required this.programme,
    required this.now,
    this.trailing,
    this.reminder = false,
  });

  final EpgProgramme programme;

  /// Segundos UTC.
  final int now;
  final Widget? trailing;
  final bool reminder;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final tone = RensiTone.of(context);
    final live = programme.isLiveAt(now);
    final past = programme.end <= now;
    return Row(
      children: [
        SizedBox(
          width: 48 * MediaQuery.textScalerOf(context).scale(1),
          child: Text(
            epgClock(programme.start),
            style: (live ? t.label.weight(700) : t.label)
                .copyWith(color: live ? tone.accent : tone.secondary),
          ),
        ),
        const SizedBox(width: RensiSpace.s2),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                programme.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (live ? t.bodyStrong : t.body)
                    .copyWith(color: past ? tone.tertiary : tone.primary),
              ),
              if (live)
                Padding(
                  padding: const EdgeInsets.only(top: RensiSpace.s1),
                  child: RensiProgressBar(value: programme.progressAt(now)),
                ),
            ],
          ),
        ),
        if (reminder)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: RensiSpace.s2),
            child: Icon(GuiaIcons.reminderOn, size: 16, color: tone.accent),
          ),
        if (trailing != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: RensiSpace.s2),
            child: trailing,
          ),
      ],
    );
  }
}
