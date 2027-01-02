// Lo que se ve en la TV: la barra fija de abajo (título, pausa) y, al tocarla,
// todos los controles: barra de tiempo, ±10 s, siguiente, audio, subtítulos,
// velocidad, «Ver después», «Pasar a la otra TV» y «Detener».
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/companion_controller.dart';
import '../../controllers/companion_models.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../services/cast/cast_handoff.dart';
import '../../services/cast/cast_sender_channel.dart' show CastDevice;
import '../../services/commands/areas/companion_commands.dart';
import 'companion_parts.dart';
import 'companion_texts.dart';

String _title(AppLocalizations loc, TvPlayer p) {
  if (p.title.isNotEmpty) return p.title;
  final code = episodeLabel(loc, p.season, p.episode);
  if (code.isNotEmpty) return code;
  return p.seriesTitle.isNotEmpty ? p.seriesTitle : loc.mtv_now_private;
}

String _subtitle(AppLocalizations loc, TvPlayer p) => [
      if (p.seriesTitle.isNotEmpty && p.title.isNotEmpty) p.seriesTitle,
      if (p.title.isNotEmpty) episodeLabel(loc, p.season, p.episode),
      if (p.live) loc.mtv_live,
      if (p.buffering) loc.mtv_buffering,
    ].where((s) => s.isNotEmpty).join(' · ');

Future<void> _act(
    BuildContext context, Future<TvReply> Function() order) async {
  final loc = context.loc;
  final r = await order();
  if (!r.ok && context.mounted) {
    companionSay(context, companionError(loc, r.error), error: true);
  }
}

/// La barra fija. No pinta nada si en la TV no se ve nada.
class CompanionNowBar extends StatelessWidget {
  const CompanionNowBar(this.controller, {super.key});
  final CompanionController controller;

  @override
  Widget build(BuildContext context) {
    final p = controller.player;
    if (p == null) return const SizedBox.shrink();
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final subtitle = _subtitle(loc, p);
    final progress =
        p.canSeek ? (p.posMs / p.durMs).clamp(0.0, 1.0).toDouble() : null;
    return Material(
      key: const ValueKey('companion:now'),
      color: c.surface2,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (progress != null)
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 2,
                color: c.accent,
                backgroundColor: c.surface3,
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    label: '${loc.mtv_now_playing}: ${_title(loc, p)}'
                        '${subtitle.isEmpty ? '' : ', $subtitle'}',
                    hint: loc.mtv_now_open,
                    excludeSemantics: true,
                    child: InkWell(
                      key: const ValueKey('companion:now:open'),
                      onTap: () => showCompanionControls(context, controller),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(
                            RensiSpace.s4,
                            RensiSpace.s2,
                            RensiSpace.s2,
                            RensiSpace.s2),
                        child: Row(
                          children: [
                            Icon(RensiIcons.castOn, color: c.accentText),
                            const SizedBox(width: RensiSpace.s3),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_title(loc, p),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.bodyStrong
                                          .copyWith(color: c.text)),
                                  if (subtitle.isNotEmpty)
                                    Text(subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: t.caption
                                            .copyWith(color: c.text2)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox.square(
                  dimension: kCompanionTap,
                  child: IconButton(
                    key: const ValueKey('companion:now:toggle'),
                    tooltip: p.playing ? loc.mtv_pause : loc.mtv_play,
                    iconSize: 32,
                    icon: Icon(p.playing ? RensiIcons.pause : RensiIcons.play,
                        color: c.text),
                    onPressed: () => _act(context, controller.playPause),
                  ),
                ),
                const SizedBox(width: RensiSpace.s1),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showCompanionControls(
        BuildContext context, CompanionController controller) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _Controls(controller, host: context),
    );

class _Controls extends StatefulWidget {
  const _Controls(this.controller, {required this.host});
  final CompanionController controller;
  final BuildContext host;

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  double? _dragging;
  bool _busy = false;
  bool _closing = false;

  CompanionController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
  }

  void _onChange() {
    if (!mounted) return;
    // Se dejó de ver (aquí o en la TV): ya no hay nada que manejar.
    if (c.player == null || c.phase != CompanionPhase.ready) {
      // Una sola vez y solo esta hoja: otro aviso mientras se cierra no debe
      // llevarse por delante la pantalla de debajo.
      final route = ModalRoute.of(context);
      if (!_closing && route != null && route.isActive) {
        _closing = true;
        final navigator = Navigator.of(context);
        // Con lo que tuviera abierto encima (pistas, «¿dejar de ver?»).
        navigator.popUntil((r) => r == route || r.isFirst);
        if (route.isCurrent) navigator.pop();
      }
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    super.dispose();
  }

  Future<void> _save(TvPlayer p) async {
    final loc = context.loc;
    final ref = p.ref;
    if (ref == null || _busy) return;
    final on = !(p.saved ?? false);
    setState(() => _busy = true);
    final r = await c.save({'ref': ref.toJson()}, on);
    if (!mounted) return;
    setState(() => _busy = false);
    companionSay(
        context,
        r.ok
            ? (r.data['saved'] == true ? loc.mtv_saved : loc.mtv_unsaved)
            : companionError(loc, r.error),
        error: !r.ok);
  }

  Future<void> _stop() async {
    final loc = context.loc;
    final name = c.tvName.isEmpty ? loc.mtv_unknown_tv : c.tvName;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(loc.mtv_stop_title),
        content: Text(loc.mtv_stop_body(name)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(loc.mtv_cancel)),
          FilledButton(
              key: const ValueKey('companion:stop:confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(loc.mtv_stop)),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final host = widget.host;
    final r = await c.stop();
    if (!host.mounted) return;
    companionSay(host, r.ok ? loc.mtv_stopped : companionError(loc, r.error),
        error: !r.ok);
  }

  Future<void> _move() async {
    final loc = context.loc;
    final host = widget.host;
    // Si la TV sabe pasarlo ella (con su lista: vale para cualquiera), lo
    // hace ella; si no, lo lleva el móvil.
    setState(() => _busy = true);
    final targets = await c.moveTargets();
    if (!mounted) return;
    setState(() => _busy = false);
    if (targets != null) return _moveVia(targets);
    final others = c.otherTvs;
    if (others.isEmpty) {
      return companionSay(context, loc.mtv_move_none, error: true);
    }
    CastDevice? to = others.length == 1 ? others.single : null;
    to ??= await showModalBottomSheet<CastDevice>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          CompanionSectionTitle(loc.mtv_move_title),
          for (final (i, tv) in others.indexed)
            ListTile(
              key: ValueKey('companion:move:$i'),
              minTileHeight: kCompanionTap,
              leading: const Icon(RensiIcons.cast),
              title: Text(tv.name.isEmpty ? loc.mtv_unknown_tv : tv.name),
              onTap: () => Navigator.pop(context, tv),
            ),
        ],
      ),
    );
    if (to == null || !mounted) return;
    final name = to.name.isEmpty ? loc.mtv_unknown_tv : to.name;
    companionAnnounce(context, loc.mtv_moving(name));
    setState(() => _busy = true);
    // La hoja se cierra sola si la conexión cambia de TV.
    final code = await c.moveTo(to);
    if (mounted) setState(() => _busy = false);
    if (code == CompanionController.needsPin || !host.mounted) return;
    companionSay(host, companionMoveResult(loc, code, name),
        error: code != HandoffCode.opened && code != HandoffCode.parental);
  }

  Future<void> _moveVia(List<TvTarget> targets) async {
    final loc = context.loc;
    final host = widget.host;
    if (targets.isEmpty) {
      return companionSay(context, loc.mtv_move_none, error: true);
    }
    TvTarget? to = targets.length == 1 ? targets.single : null;
    to ??= await showModalBottomSheet<TvTarget>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          CompanionSectionTitle(loc.mtv_move_title),
          for (final (i, tv) in targets.indexed)
            ListTile(
              key: ValueKey('companion:move:$i'),
              minTileHeight: kCompanionTap,
              leading: const Icon(RensiIcons.cast),
              title: Text(tv.name.isEmpty ? loc.mtv_unknown_tv : tv.name),
              onTap: () => Navigator.pop(context, tv),
            ),
        ],
      ),
    );
    if (to == null || !mounted) return;
    final name = to.name.isEmpty ? loc.mtv_unknown_tv : to.name;
    companionSay(context, loc.mtv_moving(name));
    setState(() => _busy = true);
    final code = await c.moveVia(to);
    if (mounted) setState(() => _busy = false);
    if (!host.mounted) return;
    companionSay(host, companionMoveResult(loc, code, name),
        error: code != CompanionLocal.moved && code != HandoffCode.parental);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = RensiColors.of(context);
    final t = RensiType.of(context);
    final p = c.player;
    if (p == null) return const SizedBox(height: RensiSpace.s6);
    final subtitle = _subtitle(loc, p);
    final pos = (_dragging ?? p.posMs.toDouble())
        .clamp(0.0, p.durMs > 0 ? p.durMs.toDouble() : 0.0)
        .toDouble();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
          RensiSpace.s4, 0, RensiSpace.s4, RensiSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(_title(loc, p),
                textAlign: TextAlign.center,
                style: t.heading.copyWith(color: colors.text)),
          ),
          if (subtitle.isNotEmpty)
            Text(subtitle,
                textAlign: TextAlign.center,
                style: t.caption.copyWith(color: colors.text2)),
          const SizedBox(height: RensiSpace.s3),
          if (p.canSeek) ...[
            // Una barra de tiempo va siempre de izquierda a derecha.
            Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                children: [
                  Slider(
                    key: const ValueKey('companion:seek'),
                    value: pos,
                    max: p.durMs.toDouble(),
                    // Pasos de 10 s para quien la mueve con el lector.
                    divisions: (p.durMs / 10000).ceil().clamp(1, 100000),
                    label: clock(pos.round()),
                    semanticFormatterCallback: (v) => loc.mtv_position_value(
                        clock(v.round()), clock(p.durMs)),
                    onChanged: (v) => setState(() => _dragging = v),
                    onChangeEnd: (v) {
                      setState(() => _dragging = null);
                      _act(context, () => c.seekTo(v.round()));
                    },
                  ),
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: RensiSpace.s4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(clock(pos.round()),
                              style: t.caption.copyWith(color: colors.text2)),
                          Text(clock(p.durMs),
                              style: t.caption.copyWith(color: colors.text2)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: RensiSpace.s2),
          ],
          Directionality(
            textDirection: TextDirection.ltr,
            child: Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: RensiSpace.s2,
              children: [
                if (p.canSeek)
                  _Round(
                    id: 'back10',
                    icon: RensiIcons.back10,
                    label: loc.mtv_back10,
                    onPressed: () => _act(context, () => c.seekBy(-10000)),
                  ),
                _Round(
                  id: 'toggle',
                  icon: p.playing ? RensiIcons.pause : RensiIcons.play,
                  label: p.playing ? loc.mtv_pause : loc.mtv_play,
                  primary: true,
                  onPressed: () => _act(context, c.playPause),
                ),
                if (p.canSeek)
                  _Round(
                    id: 'forward10',
                    icon: RensiIcons.forward10,
                    label: loc.mtv_forward10,
                    onPressed: () => _act(context, () => c.seekBy(10000)),
                  ),
                if (p.hasNext)
                  _Round(
                    id: 'next',
                    icon: RensiIcons.next,
                    label: loc.mtv_next,
                    onPressed: () => _act(context, c.nextEpisode),
                  ),
              ],
            ),
          ),
          const SizedBox(height: RensiSpace.s3),
          _Option(
            id: 'audio',
            icon: RensiIcons.audio,
            label: loc.mtv_audio,
            onPressed: () => showCompanionTracks(context, c, audio: true),
          ),
          _Option(
            id: 'subtitles',
            icon: RensiIcons.subtitles,
            label: loc.mtv_subtitles,
            onPressed: () => showCompanionTracks(context, c, audio: false),
          ),
          if (!p.live)
            _Option(
              id: 'speed',
              icon: RensiIcons.speed,
              label: loc.mtv_speed,
              value: speedName(loc, (p.rate * 100).round()),
              onPressed: () => showCompanionSpeed(context, c),
            ),
          if (p.ref != null)
            _Option(
              id: 'save',
              icon: (p.saved ?? false) ? RensiIcons.myListOn : RensiIcons.myList,
              label: (p.saved ?? false) ? loc.mtv_unsave : loc.mtv_save,
              onPressed: _busy ? null : () => _save(p),
            ),
          if (p.ref != null)
            _Option(
              id: 'move',
              icon: RensiIcons.send,
              label: loc.mtv_move,
              onPressed: _busy ? null : _move,
            ),
          _Option(
            id: 'stop',
            icon: RensiIcons.close,
            label: loc.mtv_stop,
            destructive: true,
            onPressed: _busy ? null : _stop,
          ),
        ],
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round({
    required this.id,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
  });
  final String id;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final size = primary ? 72.0 : kCompanionTap;
    return SizedBox.square(
      dimension: size,
      child: IconButton(
        key: ValueKey('companion:play:$id'),
        tooltip: label,
        iconSize: primary ? 40 : 30,
        style: primary
            ? IconButton.styleFrom(
                backgroundColor: c.accentInk, foregroundColor: c.onAccent)
            : null,
        icon: Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    required this.id,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.value,
    this.destructive = false,
  });
  final String id;
  final IconData icon;
  final String label;
  final String? value;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final color = destructive ? c.errorText : c.text;
    return ListTile(
      key: ValueKey('companion:option:$id'),
      minTileHeight: kCompanionTap,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      subtitle: value == null ? null : Text(value!),
      enabled: onPressed != null,
      onTap: onPressed,
    );
  }
}

// ── Audio y subtítulos ──────────────────────────────────────────────────────

Future<void> showCompanionTracks(
  BuildContext context,
  CompanionController controller, {
  required bool audio,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _Tracks(controller, audio: audio),
    );

class _Tracks extends StatefulWidget {
  const _Tracks(this.controller, {required this.audio});
  final CompanionController controller;
  final bool audio;

  @override
  State<_Tracks> createState() => _TracksState();
}

class _TracksState extends State<_Tracks> {
  TvTracks? _tracks;
  String? _error;
  String? _choosing;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    final r = await widget.controller.tracks();
    if (!mounted) return;
    setState(() {
      if (r.ok) {
        _tracks = TvTracks.fromWire(r.data);
      } else {
        _error = r.error;
      }
    });
  }

  Future<void> _choose(String id) async {
    if (_choosing != null) return;
    final loc = context.loc;
    setState(() => _choosing = id);
    final c = widget.controller;
    final r = widget.audio ? await c.setAudio(id) : await c.setSubtitle(id);
    if (!mounted) return;
    if (!r.ok) {
      setState(() => _choosing = null);
      return companionSay(context, companionError(loc, r.error), error: true);
    }
    // La TV tarda un instante en cambiar de pista: se le vuelve a preguntar.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;
    await _load();
    if (mounted) setState(() => _choosing = null);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final tracks = _tracks;
    final title = widget.audio ? loc.mtv_audio : loc.mtv_subtitles;
    final Widget body;
    if (_error != null && tracks == null) {
      body = SizedBox(
        height: 280,
        child: CompanionState(
          icon: RensiIcons.error,
          isError: true,
          title: loc.mtv_load_failed_title,
          message: companionError(loc, _error),
          action: loc.mtv_retry,
          onAction: _load,
        ),
      );
    } else if (tracks == null) {
      body = SizedBox(
          height: 160, child: CompanionBusy(loc.mtv_tracks_loading));
    } else {
      final list = widget.audio ? tracks.audio : tracks.subtitles;
      final c = RensiColors.of(context);
      final t = RensiType.of(context);
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!widget.audio && list.isNotEmpty)
            _TrackTile(
              id: 'off',
              title: loc.mtv_subs_off,
              selected: tracks.subtitlesOff,
              busy: _choosing == '',
              onTap: () => _choose(''),
            ),
          for (final (i, track) in list.indexed)
            _TrackTile(
              id: track.id,
              title: trackName(loc, track, i + 1),
              detail: trackDetail(loc, track, i + 1),
              selected: track.selected,
              busy: _choosing == track.id,
              onTap: () => _choose(track.id),
            ),
          if (list.isEmpty || widget.audio && list.length == 1)
            Padding(
              padding: const EdgeInsets.all(RensiSpace.s4),
              child: Text(
                  widget.audio ? loc.mtv_audio_none : loc.mtv_subs_none,
                  textAlign: TextAlign.center,
                  style: t.body.copyWith(color: c.text2)),
            ),
        ],
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: RensiSpace.s5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [CompanionSectionTitle(title), body],
      ),
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.id,
    required this.title,
    required this.selected,
    required this.onTap,
    this.detail = '',
    this.busy = false,
  });
  final String id;
  final String title;
  final String detail;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: ListTile(
        key: ValueKey('companion:track:$id'),
        minTileHeight: kCompanionTap,
        title: Text(title),
        subtitle: detail.isEmpty ? null : Text(detail),
        trailing: busy
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5))
            : selected
                ? Icon(RensiIcons.check,
                    color: c.accentText,
                    semanticLabel: context.loc.mtv_selected)
                : null,
        onTap: onTap,
      ),
    );
  }
}

Future<void> showCompanionSpeed(
        BuildContext context, CompanionController controller) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) {
        final loc = sheet.loc;
        final now = ((controller.player?.rate ?? 1) * 100).round();
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: RensiSpace.s5),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CompanionSectionTitle(loc.mtv_speed),
              for (final x in PlaybackCommands.speeds)
                _TrackTile(
                  id: 'speed:$x',
                  title: speedName(loc, x),
                  selected: x == now,
                  onTap: () async {
                    Navigator.of(sheet).pop();
                    final r = await controller.setSpeed(x);
                    if (!r.ok && context.mounted) {
                      companionSay(context, companionError(loc, r.error),
                          error: true);
                    }
                  },
                ),
            ],
          ),
        );
      },
    );
