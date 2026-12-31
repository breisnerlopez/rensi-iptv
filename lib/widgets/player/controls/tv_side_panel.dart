// Selector lateral: lista con foco, opción activa marcada y vídeo a la vista.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

import 'player_controls_delegate.dart';
import 'track_labels.dart';
import 'tv_panels.dart';
import 'tv_player_controller.dart';
import 'tv_player_parts.dart';

class TvSidePanel extends StatefulWidget {
  const TvSidePanel({super.key, required this.controller});
  final TvPlayerController controller;

  @override
  State<TvSidePanel> createState() => _TvSidePanelState();
}

class _TvSidePanelState extends State<TvSidePanel> {
  final ScrollController _scroll = ScrollController();
  TvPanelKind? _kind;
  int _index = -2;

  // Alturas de la lista abierta: se calculan una vez, no en cada flecha.
  TvPanelData? _measured;
  double _measuredScale = 0;
  List<double> _extents = const [];
  List<double> _tops = const [];
  double _total = 0;

  void _measure(TvPanelData p, double scale) {
    if (identical(p, _measured) && scale == _measuredScale) return;
    _measured = p;
    _measuredScale = scale;
    _extents = [for (final r in p.rows) _extent(r, scale)];
    _tops = <double>[];
    _total = 0;
    for (final e in _extents) {
      _tops.add(_total);
      _total += e;
    }
  }

  static const double _listPadding = 8;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double _scale(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(100) / 100;

  double _extent(TvPanelRow r, double scale) => switch (r.kind) {
        TvRowKind.header => 30 * scale,
        TvRowKind.entry => 56 * (scale > 1.15 ? 1.12 : 1),
        TvRowKind.stepper => 44 * (scale > 1.15 ? 1.1 : 1),
        _ => r.detail.isEmpty
            ? 44 * (scale > 1.15 ? 1.1 : 1)
            : 52 * (scale > 1.15 ? 1.15 : 1),
      };

  /// Deja la fila con foco dentro de la lista moviendo lo mínimo; al abrir, la
  /// centra.
  void _reveal(TvPanelData p, List<double> tops, List<double> extents, bool opened) {
    final i = widget.controller.panelIndex;
    if (i < 0 || i >= extents.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final view = pos.viewportDimension;
      // Que se vea también el rótulo de grupo que está justo encima.
      final header = i > 0 && p.rows[i - 1].kind == TvRowKind.header;
      final top = (header ? tops[i - 1] : tops[i]) + _listPadding;
      final bottom = tops[i] + extents[i] + _listPadding;
      double? to;
      if (opened) {
        to = (top + bottom - view) / 2;
      } else if (top < pos.pixels + _listPadding) {
        to = top - _listPadding;
      } else if (bottom > pos.pixels + view - _listPadding) {
        to = bottom - view + _listPadding;
      }
      if (to == null) return;
      _scroll.jumpTo(to.clamp(0.0, pos.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final p = c.panel;
    if (p == null) return const SizedBox.shrink();
    final opened = p.kind != _kind;
    final moved = opened || _index != c.panelIndex;
    _kind = p.kind;
    _index = c.panelIndex;

    final wide = p.kind == TvPanelKind.channels ||
        p.kind == TvPanelKind.episodes ||
        p.kind == TvPanelKind.onlineSubs ||
        p.kind == TvPanelKind.info;
    final Widget body;
    if (p.kind == TvPanelKind.info) {
      body = _StreamInfoBody(controller: c);
    } else if (p.columns > 1) {
      body = _KeypadBody(controller: c, panel: p);
    } else if (p.rows.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Text(p.emptyText, style: PlayerTokens.body),
      );
    } else {
      _measure(p, _scale(context));
      final extents = _extents;
      if (moved) _reveal(p, _tops, extents, opened);
      body = Flexible(
        child: SizedBox(
          height: _total + _listPadding * 2,
          child: ListView.builder(
            key: ValueKey('panel_list_${p.kind.name}'),
            controller: _scroll,
            padding: const EdgeInsets.all(_listPadding),
            itemCount: p.rows.length,
            itemExtentBuilder: (i, _) => i < extents.length ? extents[i] : null,
            itemBuilder: (context, i) => _PanelRow(
              row: p.rows[i],
              focused: i == c.panelIndex,
              programme: p.kind == TvPanelKind.channels && i == c.panelIndex
                  ? _programmeNow(c, p.rows[i].queueIndex)
                  : null,
              isChannel: p.kind == TvPanelKind.channels,
              onTap: () => c.activate(p.rows[i].id),
            ),
          ),
        ),
      );
    }

    return Align(
      alignment:
          p.startsAtLeft ? Alignment.centerLeft : Alignment.bottomRight,
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: PlayerTokens.safeX, vertical: PlayerTokens.safeY),
        child: Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          label: p.title,
          child: Container(
            key: ValueKey('f:player:panel:${p.kind.name}'),
            width: wide ? PlayerTokens.listWidth : PlayerTokens.panelWidth,
            decoration: BoxDecoration(
              color: PlayerTokens.overVideo,
              borderRadius: BorderRadius.circular(PlayerTokens.panelRadius),
              border: Border.all(color: PlayerTokens.hairline),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PanelHeader(controller: c, panel: p),
                body,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String? _programmeNow(TvPlayerController c, int? index) {
  if (index == null) return null;
  final list = c.programmesOf(index);
  if (list == null) return null;
  final now = DateTime.now();
  for (final p in list) {
    if (!now.isBefore(p.start) && now.isBefore(p.end)) return p.title;
  }
  return null;
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.controller, required this.panel});
  final TvPlayerController controller;
  final TvPanelData panel;

  @override
  Widget build(BuildContext context) {
    final loc = controller.loc;
    final list =
        panel.kind == TvPanelKind.channels || panel.kind == TvPanelKind.episodes;
    final Widget? trailing;
    if (list) {
      final s = controller.snap;
      final i = controller.panelIndex;
      final q = i >= 0 && i < panel.rows.length ? panel.rows[i].queueIndex : null;
      trailing = Text('${(q ?? s.queueIndex) + 1} / ${s.queueLength}',
          style: PlayerTokens.label.copyWith(color: PlayerTokens.text2));
    } else if (panel.right != null) {
      trailing = TvKeyHint.icons(const [PlayerIcons.keyRight], loc.rep_subtitles);
    } else if (panel.left != null) {
      trailing = TvKeyHint.icons(const [PlayerIcons.keyLeft], loc.rep_audio);
    } else if (panel.kind == TvPanelKind.onlineSubs) {
      trailing = Text(panel.hint,
          style: PlayerTokens.label.copyWith(color: PlayerTokens.text2));
    } else {
      trailing = null;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 6),
      child: Row(children: [
        Expanded(
          child: Text(panel.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PlayerTokens.title(context)),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing],
      ]),
    );
  }
}

class _PanelRow extends StatelessWidget {
  const _PanelRow({
    required this.row,
    required this.focused,
    required this.onTap,
    this.programme,
    this.isChannel = false,
  });
  final TvPanelRow row;
  final bool focused;
  final VoidCallback onTap;
  final String? programme;
  final bool isChannel;

  @override
  Widget build(BuildContext context) {
    final tone = TvTone.of(context, focused: focused);
    if (row.kind == TvRowKind.header) {
      return Align(
        alignment: AlignmentDirectional.bottomStart,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Text(row.label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PlayerTokens.badge.copyWith(color: PlayerTokens.text2)),
        ),
      );
    }
    final strong = focused || row.selected;
    final titleStyle =
        (strong ? PlayerTokens.bodyStrong : PlayerTokens.body)
            .copyWith(color: row.enabled ? tone.primary : tone.secondary);
    final detailStyle = PlayerTokens.caption.copyWith(color: tone.secondary);

    final List<Widget> children;
    if (row.kind == TvRowKind.entry) {
      final second = programme;
      children = [
        // Barra de brasa: «estás aquí».
        Container(
          width: 3,
          height: 20,
          color: row.selected ? tone.accent : Colors.transparent,
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 36,
          child: Text(row.detail,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: PlayerTokens.label.copyWith(color: tone.secondary)),
        ),
        const SizedBox(width: 6),
        TvThumb(
          url: row.imageUrl,
          width: isChannel ? 40 : 64,
          height: isChannel ? 40 : 36,
          fit: isChannel ? BoxFit.contain : BoxFit.cover,
          fallback: isChannel ? RensiIcons.liveOn : RensiIcons.movies,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.label,
                  maxLines: second == null && !isChannel ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle),
              if (second != null)
                Text(second,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: detailStyle),
            ],
          ),
        ),
        if (row.favorite) ...[
          const SizedBox(width: 6),
          Icon(RensiIcons.favoriteOn,
              size: 16, color: focused ? tone.accent : PlayerTokens.gold),
        ],
      ];
    } else {
      children = [
        if (row.kind == TvRowKind.radio) ...[
          Icon(
            row.selected
                ? PlayerIcons.radioOn
                : row.enabled
                    ? PlayerIcons.radioOff
                    : RensiIcons.close,
            size: 20,
            color: row.selected ? tone.accent : tone.secondary,
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.label,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
              if (row.detail.isNotEmpty && row.kind != TvRowKind.stepper)
                Text(row.detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: detailStyle),
            ],
          ),
        ),
        if (row.kind == TvRowKind.stepper) ...[
          Icon(RensiIcons.chevronStart, size: 18, color: tone.secondary),
          Text(row.detail,
              style: PlayerTokens.labelStrong.copyWith(color: tone.primary)),
          Icon(RensiIcons.chevronEnd, size: 18, color: tone.secondary),
        ],
        if (row.kind == TvRowKind.toggle) _Switch(on: row.selected, tone: tone, focused: focused),
        if (row.opensPanel)
          Icon(RensiIcons.chevronEnd, size: 20, color: tone.secondary),
      ];
    }
    return TvPlate(
      key: ValueKey('f:player:${row.id}'),
      focused: focused,
      selected: row.selected,
      color: Colors.transparent,
      onTap: onTap,
      padding: EdgeInsets.symmetric(
          horizontal: row.kind == TvRowKind.entry ? 4 : 12),
      child: Row(children: children),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({required this.on, required this.tone, required this.focused});
  final bool on;
  final TvTone tone;
  final bool focused;

  @override
  Widget build(BuildContext context) {
    final knob = focused
        ? PlayerTokens.focus
        : on
            ? PlayerTokens.text
            : PlayerTokens.text2;
    return Container(
      width: 36,
      height: 20,
      padding: const EdgeInsets.all(3),
      alignment: on ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
      decoration: BoxDecoration(
        color: on
            ? (focused ? tone.accent : PlayerTokens.accent(context))
            : (focused ? tone.secondary : PlayerTokens.placeholder),
        borderRadius: RensiRadius.controlAll,
      ),
      child: Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(color: knob, shape: BoxShape.circle),
      ),
    );
  }
}

class _KeypadBody extends StatelessWidget {
  const _KeypadBody({required this.controller, required this.panel});
  final TvPlayerController controller;
  final TvPanelData panel;

  @override
  Widget build(BuildContext context) {
    final typed = controller.keypad;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(children: [
        Text(typed.isEmpty ? '—' : typed,
            style: PlayerTokens.keypadValue),
        Text(panel.hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: PlayerTokens.label.copyWith(color: PlayerTokens.text2)),
        const SizedBox(height: 12),
        for (var r = 0; r < panel.rows.length; r += panel.columns)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              for (var i = r; i < r + panel.columns; i++) ...[
                if (i > r) const SizedBox(width: 8),
                Expanded(
                  child: TvPlate(
                    key: ValueKey('f:player:${panel.rows[i].id}'),
                    focused: i == controller.panelIndex,
                    height: 48,
                    onTap: () => controller.activate(panel.rows[i].id),
                    child: Center(
                      child: Text(panel.rows[i].label,
                          maxLines: 1,
                          style: PlayerTokens.heading.copyWith(
                              color: i == controller.panelIndex
                                  ? PlayerTokens.onFocus
                                  : PlayerTokens.text)),
                    ),
                  ),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}

/// Resolución, códec, decodificador, búfer… actualizados cada segundo.
class _StreamInfoBody extends StatefulWidget {
  const _StreamInfoBody({required this.controller});
  final TvPlayerController controller;

  @override
  State<_StreamInfoBody> createState() => _StreamInfoBodyState();
}

class _StreamInfoBodyState extends State<_StreamInfoBody> {
  PlayerStreamInfo? _info;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    _busy = true;
    try {
      final info = await widget.controller.delegate.streamInfo();
      if (mounted) setState(() => _info = info);
    } catch (_) {
      // Sin datos técnicos el panel se queda con lo último que supo.
    } finally {
      _busy = false;
    }
  }

  static String _kbps(int bps) => bps >= 1000000
      ? '${(bps / 1000000).toStringAsFixed(1)} Mb/s'
      : '${(bps / 1000).round()} kb/s';

  List<(String, String)> _lines(PlayerStreamInfo i, AppLocalizations loc) => [
        if ((i.width ?? 0) > 0)
          (
            loc.rep_info_resolution,
            [
              '${i.width}×${i.height}',
              if (resolutionBadge(i.width, i.height) case final b?) b,
            ].join(' · ')
          ),
        if ((i.fps ?? 0) > 0) (loc.rep_info_fps, formatFps(i.fps!)),
        if (i.videoCodec?.isNotEmpty ?? false)
          (
            loc.rep_info_video,
            [
              codecLabel(i.videoCodec!),
              if ((i.videoBitrate ?? 0) > 0) _kbps(i.videoBitrate!),
            ].join(' · ')
          ),
        if (i.decoder != null)
          (
            loc.rep_info_decoder,
            i.decoder == 'no' || i.decoder!.isEmpty
                ? loc.rep_info_software
                : '${loc.rep_info_hardware} · ${i.decoder}'
          ),
        if (i.videoOutput?.isNotEmpty ?? false)
          (loc.rep_info_output, i.videoOutput!),
        if (i.droppedFrames != null) (loc.rep_info_dropped, '${i.droppedFrames}'),
        if (i.audioCodec?.isNotEmpty ?? false)
          (
            loc.rep_info_audio,
            [
              codecLabel(i.audioCodec!),
              if (channelsLabel(i.audioChannels, loc) case final ch?) ch,
            ].join(' · ')
          ),
        if ((i.sampleRate ?? 0) > 0 || (i.audioBitrate ?? 0) > 0)
          (
            loc.rep_info_audio_bitrate,
            [
              if ((i.sampleRate ?? 0) > 0)
                '${(i.sampleRate! / 1000).toStringAsFixed(1)} kHz',
              if ((i.audioBitrate ?? 0) > 0) _kbps(i.audioBitrate!),
            ].join(' · ')
          ),
        if (i.bufferSeconds != null)
          (loc.rep_info_buffer, '${i.bufferSeconds!.toStringAsFixed(1)} s'),
        if ((i.downloadBytesPerSecond ?? 0) > 0)
          (loc.rep_info_download, _kbps(i.downloadBytesPerSecond! * 8)),
        if (i.container?.isNotEmpty ?? false)
          (loc.rep_info_container, i.container!.toUpperCase()),
      ];

  @override
  Widget build(BuildContext context) {
    final loc = widget.controller.loc;
    final s = widget.controller.snap;
    final info = _info;
    final lines = info == null ? const <(String, String)>[] : _lines(info, loc);
    return Flexible(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: PlayerTokens.body.copyWith(color: PlayerTokens.text2)),
            const SizedBox(height: 10),
            if (lines.isEmpty) Text(loc.rep_info_loading, style: PlayerTokens.body),
            for (final (name, value) in lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Text(name,
                        style: PlayerTokens.label
                            .copyWith(color: PlayerTokens.text2)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(value,
                        textAlign: TextAlign.end,
                        style: PlayerTokens.labelStrong),
                  ),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}
