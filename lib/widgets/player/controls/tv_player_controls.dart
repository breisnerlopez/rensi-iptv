// Capa de controles de TV sobre el vídeo. Pinta lo que dice
// `TvPlayerController`; no guarda estado propio ni recibe foco.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

import 'pause_clock.dart';
import 'player_controls_delegate.dart';
import 'track_labels.dart';
import 'tv_live_banner.dart';
import 'tv_player_controller.dart';
import 'tv_player_parts.dart';
import 'tv_recording_mark.dart';
import 'tv_side_panel.dart';
import 'tv_transport.dart';

class TvPlayerControls extends StatefulWidget {
  const TvPlayerControls({
    super.key,
    required this.controller,
    this.pauseInfoBuilder,
  });

  final TvPlayerController controller;

  /// Panel de pausa con sinopsis y reparto (8 s en pausa). Null = no hay.
  final WidgetBuilder? pauseInfoBuilder;

  @override
  State<TvPlayerControls> createState() => _TvPlayerControlsState();
}

class _TvPlayerControlsState extends State<TvPlayerControls> {
  TvPlayerController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.onRequestSubtitleUrl = _askSubtitleUrl;
    c.onRequestSubtitleFile = _askSubtitleFile;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    c.loc = AppLocalizations.of(context) ?? lookupAppLocalizations(const Locale('en'));
    c.accessible = MediaQuery.of(context).accessibleNavigation;
    c.alma = Alma.of(context, now: c.wallClock);
  }

  @override
  void dispose() {
    // Al pasar de la pantalla de error al vídeo, la vista nueva se monta antes de
    // retirar esta: no quitarle lo suyo.
    if (c.onRequestSubtitleUrl == _askSubtitleUrl) c.onRequestSubtitleUrl = null;
    if (c.onRequestSubtitleFile == _askSubtitleFile) c.onRequestSubtitleFile = null;
    super.dispose();
  }

  Future<void> _askSubtitleUrl() async {
    final loc = c.loc;
    final field = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: PlayerTokens.overVideo,
        title: Text(loc.rep_subs_url, style: PlayerTokens.title(context)),
        content: SizedBox(
          width: 420,
          child: TvFieldTraversal(
            child: TextField(
              controller: field,
              autofocus: true,
              keyboardType: TextInputType.url,
              style: PlayerTokens.body,
              decoration: const InputDecoration(hintText: 'https://…/subtitulo.srt'),
              onSubmitted: (v) => Navigator.pop(dialog, v.trim()),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: Text(loc.cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, field.text.trim()),
              child: Text(loc.load)),
        ],
      ),
    );
    // El diálogo sigue usando el controlador mientras se cierra.
    WidgetsBinding.instance.addPostFrameCallback((_) => field.dispose());
    if (!mounted || url == null || url.isEmpty) return;
    c.delegate.loadSubtitleUrl(url);
    c.showToast(loc.rep_toast_subs_loaded);
  }

  Future<void> _askSubtitleFile() async {
    final loc = c.loc;
    try {
      final file = await pickFileBytes(
        context: context,
        title: loc.rep_subs_file,
        extensions: const ['srt', 'ass', 'ssa', 'vtt'],
      );
      if (!mounted || file == null) return;
      String text;
      try {
        text = utf8.decode(file.bytes);
      } on FormatException {
        // Muchos .srt antiguos vienen en Windows-1252/Latin-1.
        text = latin1.decode(file.bytes);
      }
      c.delegate.loadSubtitleData(text);
      c.showToast(loc.rep_toast_subs_loaded);
    } catch (_) {
      if (mounted) c.showToast(loc.rep_toast_subs_failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    c.hasPauseInfo = widget.pauseInfoBuilder != null;
    // Los mandos de reproducción se leen de izquierda a derecha en todos los
    // idiomas (avanzar = DERECHA); el texto conserva su propia dirección.
    return Directionality(
      textDirection: TextDirection.ltr,
      // Las medidas de esta capa son dp reales de TV: no se encogen con la
      // densidad de la app, pero sí crecen (hasta 1,3×) con el tamaño de letra.
      child: RensiTextScale(
        child: DefaultTextStyle(
          style: PlayerTokens.body,
          child: ListenableBuilder(
            listenable: c,
            builder: (context, _) => Stack(
              fit: StackFit.expand,
              children: _layers(context),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _layers(BuildContext context) {
    final layer = c.layer;
    final live = c.snap.isLive;
    final big = MediaQuery.textScalerOf(context).scale(1) > 1.1;
    final bars = layer == TvPlayerLayer.transport ||
        layer == TvPlayerLayer.options ||
        layer == TvPlayerLayer.banner;
    final x = PlayerTokens.safeX;
    return [
      // En pausa y con una hora de fin a la vista: un tic por minuto. Se
      // desmonta (y se cancela) al reanudar, al irse los controles o al salir.
      if (c.pauseClockNeeded)
        Positioned(
          left: 0,
          top: 0,
          child: PauseClock(onMinute: c.refreshClock, now: c.wallClock),
        ),
      if (layer == TvPlayerLayer.pauseInfo && widget.pauseInfoBuilder != null)
        TvFadeIn(
          key: const ValueKey('player_layer_pause'),
          child: Stack(children: [widget.pauseInfoBuilder!(context)]),
        ),
      if (layer == TvPlayerLayer.dimmed) _dimmed(),
      if (c.showPausedMark)
        Positioned(
          key: const ValueKey('player_paused_mark'),
          left: x,
          top: PlayerTokens.safeY,
          child: IgnorePointer(
            child: Semantics(
              label: c.loc.rep_paused,
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: PlayerTokens.overVideo, shape: BoxShape.circle),
                child: Icon(RensiIcons.pause, size: 20, color: PlayerTokens.text2),
              ),
            ),
          ),
        ),
      // Viendo algo de hace un rato, que se sepa aunque no haya nada abierto.
      if (layer == TvPlayerLayer.none && c.shift != null && !c.shift!.atLive)
        Positioned(
          key: const ValueKey('player_shift_mark'),
          left: x + (c.showPausedMark ? 48 : 0),
          top: PlayerTokens.safeY + 6,
          child: IgnorePointer(
              child: TvBadge(liveShiftBehindLabel(c.shift!.behind))),
        ),
      if (c.snap.recordingSince case final since?)
        Positioned(
          right: x,
          top: PlayerTokens.safeY + (c.numberEntry.isNotEmpty ? 56 : 0),
          child: IgnorePointer(
              child: TvRecordingMark(
                  since: since,
                  label: c.loc.ret_rec,
                  spoken: c.loc.ret_rec_sr_recording,
                  now: c.now)),
        ),
      if (bars)
        Positioned.fill(
          key: ValueKey('player_scrims_$live'),
          child: IgnorePointer(
            child: TvFadeIn(
              child: Column(children: [
                if (!live)
                  const SizedBox(
                    height: PlayerTokens.topScrimHeight,
                    width: double.infinity,
                    child: DecoratedBox(
                        decoration: BoxDecoration(gradient: PlayerTokens.topScrim)),
                  ),
                const Spacer(),
                const SizedBox(
                  height: PlayerTokens.bottomScrimHeight,
                  width: double.infinity,
                  child: DecoratedBox(
                      decoration: BoxDecoration(gradient: PlayerTokens.bottomScrim)),
                ),
              ]),
            ),
          ),
        ),
      if (bars && !live) ...[
        Positioned(
          left: x,
          right: x,
          top: PlayerTokens.safeY,
          child: TvPlayerHeader(controller: c),
        ),
        Positioned(
          left: x,
          right: x,
          bottom: 103,
          child: TvTimeline(controller: c),
        ),
        if (layer == TvPlayerLayer.transport)
          Positioned(
            key: const ValueKey('player_layer_transport'),
            left: x,
            right: x,
            bottom: 48,
            child: TvTransportButtons(controller: c),
          ),
      ],
      if (bars && live)
        Positioned(
          left: x,
          right: x,
          bottom: layer == TvPlayerLayer.options ? 116 : 32,
          child: TvLiveBanner(controller: c),
        ),
      if (layer == TvPlayerLayer.options)
        Positioned(
          key: const ValueKey('player_layer_options'),
          left: x,
          right: x,
          bottom: 48,
          child: TvOptionsBar(controller: c),
        ),
      if (bars)
        Positioned(
          left: x,
          right: x,
          bottom: big ? 18 : 22,
          child: IgnorePointer(child: _hints(layer, live)),
        ),
      if ((layer == TvPlayerLayer.none ||
              layer == TvPlayerLayer.banner ||
              layer == TvPlayerLayer.transport ||
              layer == TvPlayerLayer.options) &&
          c.prompt != TvPlayerPrompt.none)
        Positioned(
          right: x,
          bottom: bars ? 150 : 32,
          child: switch (c.prompt) {
            TvPlayerPrompt.nextEpisode => _NextEpisodeCard(controller: c),
            TvPlayerPrompt.backToLive => _promptButton(
                'back_to_live', RensiIcons.liveOn, c.loc.rep_back_to_live),
            _ => _promptButton(
                'skip_intro', PlayerIcons.skipIntro, c.loc.rep_skip_intro),
          },
        ),
      if (layer == TvPlayerLayer.panel)
        TvFadeIn(
          key: ValueKey('player_panel_side_${c.panel?.startsAtLeft}'),
          child: TvSidePanel(controller: c),
        ),
      if (layer == TvPlayerLayer.stillThere) _stillThere(),
      if (c.numberEntry.isNotEmpty) _number(),
      if (c.toast != null) _toast(c.toast!),
    ];
  }

  Widget _hints(TvPlayerLayer layer, bool live) {
    final loc = c.loc;
    final List<Widget> hints;
    if (layer == TvPlayerLayer.options) {
      hints = [
        if (!live) TvKeyHint.icons(const [PlayerIcons.keyUp], loc.rep_hint_controls),
        TvKeyHint('OK', loc.rep_hint_change),
      ];
    } else if (live) {
      return const SizedBox.shrink();
    } else if (c.focusId == 'bar') {
      hints = [
        TvKeyHint.icons(const [PlayerIcons.keyLeft, PlayerIcons.keyRight], loc.rep_hint_seek),
        TvKeyHint('OK', c.isSeeking ? loc.rep_hint_jump_now : loc.rep_hint_pause),
        if (c.isSeeking) TvKeyHint.icons(const [PlayerIcons.keyBack], loc.cancel),
      ];
    } else {
      hints = [TvKeyHint.icons(const [PlayerIcons.keyDown], loc.rep_hint_audio_subs)];
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < hints.length; i++) ...[
          if (i > 0) const SizedBox(width: 20),
          hints[i],
        ],
      ],
    );
  }

  Widget _promptButton(String id, IconData icon, String text) {
    final focused = c.focusId == id;
    final tone = TvTone.of(context, focused: focused);
    return TvFadeIn(
      key: ValueKey('player_$id'),
      child: TvPlate(
        key: ValueKey('f:player:$id'),
        focused: focused,
        height: PlayerTokens.buttonSize,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        onTap: () => c.activate(id),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 20, color: tone.primary),
          const SizedBox(width: 8),
          Text(text,
              style: PlayerTokens.bodyStrong.copyWith(color: tone.primary)),
        ]),
      ),
    );
  }

  Widget _number() {
    final target = c.numberTarget;
    return Positioned(
      right: PlayerTokens.safeX,
      top: PlayerTokens.safeY,
      child: Container(
        key: const ValueKey('player_number'),
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: PlayerTokens.overVideo,
          borderRadius: BorderRadius.circular(PlayerTokens.panelRadius),
          border: Border.all(color: PlayerTokens.hairline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(c.numberEntry,
                style: PlayerTokens.channelNumber),
            Text(target?.title ?? c.loc.rep_toast_no_channel(c.numberEntry),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PlayerTokens.body),
          ],
        ),
      ),
    );
  }

  Widget _toast(TvPlayerToast toast) {
    return Positioned(
      top: PlayerTokens.safeY,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: TvFadeIn(
            key: ValueKey(toast),
            child: Semantics(
              liveRegion: true,
              child: Container(
                key: const ValueKey('player_toast'),
                constraints: BoxConstraints(
                    maxWidth: toast.kind == TvToastKind.notice ? 640 : 440),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: PlayerTokens.overVideo,
                  borderRadius: BorderRadius.circular(PlayerTokens.radius),
                  border: Border.all(color: PlayerTokens.hairline),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (toast.kind == TvToastKind.favorite) ...[
                    Icon(RensiIcons.favoriteOn,
                        size: 18, color: PlayerTokens.gold),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(toast.text,
                        maxLines: toast.kind == TvToastKind.notice ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: PlayerTokens.body),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Evita que un fotograma fijo se quede horas en el panel.
  Widget _dimmed() {
    final s = c.snap;
    return ColoredBox(
      key: const ValueKey('player_layer_dimmed'),
      color: PlayerTokens.dimmed,
      child: Align(
        alignment: Alignment(0, DateTime.now().minute.isEven ? 0.35 : -0.35),
        child: Text(
          s.title,
          style: PlayerTokens.title(context).copyWith(color: PlayerTokens.textDisabled),
        ),
      ),
    );
  }

  Widget _stillThere() {
    final loc = c.loc;
    Widget button(String id, String text) {
      final focused = c.focusId == id;
      return Expanded(
        child: TvPlate(
          key: ValueKey('f:player:$id'),
          focused: focused,
          height: PlayerTokens.buttonSize,
          onTap: () => c.activate(id),
          child: Center(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PlayerTokens.bodyStrong.copyWith(
                    color: focused ? PlayerTokens.onFocus : PlayerTokens.text)),
          ),
        ),
      );
    }

    return ColoredBox(
      key: const ValueKey('player_layer_still_there'),
      color: PlayerTokens.scrimDialog,
      child: Center(
        child: Container(
          width: 440,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: PlayerTokens.overVideo,
            borderRadius: BorderRadius.circular(PlayerTokens.panelRadius),
            border: Border.all(color: PlayerTokens.hairline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(loc.rep_still_there, style: PlayerTokens.title(context)),
              const SizedBox(height: 6),
              Text(loc.rep_still_there_body(c.snap.title),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: PlayerTokens.body.copyWith(color: PlayerTokens.text2)),
              const SizedBox(height: 20),
              Row(children: [
                button('continue', loc.rep_keep_watching),
                const SizedBox(width: 12),
                button('exit', loc.rep_leave),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Siguiente episodio» con cuenta atrás.
class _NextEpisodeCard extends StatelessWidget {
  const _NextEpisodeCard({required this.controller});
  final TvPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final loc = c.loc;
    final next = c.snap.nextEntry;
    if (next == null) return const SizedBox.shrink();
    final code = episodeCode(next.season, next.episode, loc);
    Widget button(String id, String text) {
      final focused = c.focusId == id;
      return Expanded(
        child: TvPlate(
          key: ValueKey('f:player:$id'),
          focused: focused,
          height: 36,
          onTap: () => c.activate(id),
          child: Center(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PlayerTokens.bodyStrong.copyWith(
                    color: focused ? PlayerTokens.onFocus : PlayerTokens.text)),
          ),
        ),
      );
    }

    return TvFadeIn(
      child: Container(
        key: const ValueKey('player_next_card'),
        width: PlayerTokens.panelWidth,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: PlayerTokens.overVideo,
          borderRadius: BorderRadius.circular(PlayerTokens.panelRadius),
          border: Border.all(color: PlayerTokens.hairline),
        ),
        child: ValueListenableBuilder<PlayerProgress>(
          valueListenable: c.delegate.progress,
          builder: (context, p, _) {
            final secs = p.remaining.inSeconds;
            final total = c.settings.nextCardSeconds;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: Column(children: [
                  Row(children: [
                    TvThumb(
                      url: next.imageUrl,
                      width: 96,
                      height: 54,
                      fallback: RensiIcons.movies,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.willAutoAdvance
                                ? loc.rep_next_in('$secs')
                                : loc.next_episode,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: PlayerTokens.caption.copyWith(
                                color: PlayerTokens.accentText(context)),
                          ),
                          Text(
                            [code, next.title]
                                .where((x) => x.isNotEmpty)
                                .join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: PlayerTokens.bodyStrong,
                          ),
                        ],
                      ),
                    ),
                  ]),
                  if (c.clock?.nextEpisode(next.duration,
                          remaining: p.remaining, speed: c.snap.speed)
                      case final text?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: AlmaVisible(
                          child: Text(
                            text,
                            key: const ValueKey('player_next_clock'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: PlayerTokens.caption
                                .copyWith(color: PlayerTokens.text2),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                  Row(children: [
                    button('now', loc.rep_watch_now),
                    const SizedBox(width: 8),
                    button('cancel', loc.cancel),
                  ]),
                ]),
              ),
              if (c.willAutoAdvance && total > 0)
                LinearProgressIndicator(
                  value: (secs / total).clamp(0.0, 1.0),
                  minHeight: 3,
                  backgroundColor: PlayerTokens.trackRest,
                  color: PlayerTokens.accent(context),
                ),
            ]);
          },
        ),
      ),
    );
  }
}
