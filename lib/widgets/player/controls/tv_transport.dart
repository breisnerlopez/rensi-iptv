// Transporte (línea de tiempo y botones) y fichas de opciones.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';

import 'player_controls_delegate.dart';
import 'track_labels.dart';
import 'tv_player_controller.dart';
import 'tv_player_parts.dart';

/// Hora del día en el formato del sistema.
String clockLabel(BuildContext context, DateTime t) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(t),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// Título a la izquierda; hora, fin previsto e insignias a la derecha.
class TvPlayerHeader extends StatelessWidget {
  const TvPlayerHeader({super.key, required this.controller});
  final TvPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.snap;
    final loc = controller.loc;
    final audio = resolvedAudio(s);
    final second = [
      episodeCode(s.season, s.episode, loc),
      s.episodeTitle,
    ].where((x) => x.isNotEmpty).join(' · ');
    final badges = [
      if (resolutionBadge(s.videoWidth, s.videoHeight) case final b?) b,
      if (fpsBadge(s) case final f?) f,
      if (channelsLabel(audio?.channels, loc) case final ch?) ch,
      if (s.incognito) loc.rep_incognito,
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PlayerTokens.title(context)),
              if (second.isNotEmpty)
                Text(second,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PlayerTokens.label.copyWith(color: PlayerTokens.text2)),
            ],
          ),
        ),
        const SizedBox(width: 24),
        // La posición cambia cada segundo; el resto de la cabecera, no.
        ValueListenableBuilder<PlayerProgress>(
          valueListenable: controller.delegate.progress,
          builder: (context, p, _) {
            // El reloj del controlador (el del aparato; en las pruebas, fijo).
            final now = controller.now();
            final left = p.duration - controller.displayPosition;
            final speed = s.speed <= 0 ? 1.0 : s.speed;
            final ends = clockLabel(context, now.add(left * (1 / speed)));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(clockLabel(context, now), style: PlayerTokens.heading),
                if (controller.clock case final alma?)
                  // Con los detalles: la fachada (dice «mañana») y, en pausa,
                  // a qué hora acabas si sigues ahora.
                  if ((s.paused
                          ? alma.pauseEnd(left, speed: speed)
                          : alma.endsAt(left, speed: speed))
                      case final text?)
                    // Una sola línea, como la de siempre: la cabecera no
                    // cambia de alto al pausar.
                    ConstrainedBox(
                      key: const ValueKey('player_ends_at'),
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: AlmaVisible(
                        child: Text(
                          text,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: PlayerTokens.label
                              .copyWith(color: PlayerTokens.text2),
                        ),
                      ),
                    )
                  else
                    const SizedBox.shrink()
                else if (p.duration > Duration.zero)
                  Text(
                    loc.rep_ends_at(ends, Alma.hourForm(ends)),
                    style: PlayerTokens.label.copyWith(color: PlayerTokens.text2),
                  ),
                if (badges.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    for (var i = 0; i < badges.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      TvBadge(badges[i]),
                    ],
                  ]),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Línea de tiempo con lo descargado, el avance y, durante un salto, el origen,
/// el destino y una burbuja con el tiempo al que se va.
class TvTimeline extends StatelessWidget {
  const TvTimeline({super.key, required this.controller});
  final TvPlayerController controller;

  static const double height = 28;
  static const double _timeWidth = 72;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final focused = c.layer == TvPlayerLayer.transport && c.focusId == 'bar';
    return ValueListenableBuilder<PlayerProgress>(
      valueListenable: c.delegate.progress,
      builder: (context, p, _) {
        final total = p.duration.inMilliseconds;
        double at(Duration d) =>
            total <= 0 ? 0 : (d.inMilliseconds / total).clamp(0.0, 1.0);
        final position = c.displayPosition;
        final left = p.duration - position;
        return Semantics(
          key: const ValueKey('f:player:bar'),
          slider: true,
          focusable: total > 0,
          focused: focused,
          label: c.loc.rep_timeline,
          value: '${formatClock(position)} / ${formatClock(p.duration)}',
          child: ExcludeSemantics(
            child: SizedBox(
              height: height,
              child: Row(children: [
                SizedBox(
                  width: _timeWidth,
                  child: Text(formatClock(position),
                      maxLines: 1,
                      softWrap: false,
                      style: PlayerTokens.labelStrong),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => _bar(
                      context,
                      box.maxWidth,
                      focused: focused,
                      played: at(position),
                      buffered: at(p.buffered),
                      real: c.isSeeking ? at(p.position) : null,
                      position: position,
                    ),
                  ),
                ),
                SizedBox(
                  width: _timeWidth,
                  child: Text(
                    total <= 0 ? '' : '−${formatClock(left)}',
                    maxLines: 1,
                    softWrap: false,
                    textAlign: TextAlign.end,
                    style:
                        PlayerTokens.label.copyWith(color: PlayerTokens.text2),
                  ),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _bar(
    BuildContext context,
    double width, {
    required bool focused,
    required double played,
    required double buffered,
    required double? real,
    required Duration position,
  }) {
    final thick = focused ? 6.0 : 4.0;
    final x = width * played;
    Widget segment(double w, Color color) => Positioned(
          left: 0,
          top: (height - thick) / 2,
          child: Container(
            width: w,
            height: thick,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(thick / 2),
            ),
          ),
        );
    const bubbleWidth = 220.0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        segment(width, PlayerTokens.trackRest),
        segment(width * buffered, PlayerTokens.trackBuffer),
        segment(x, PlayerTokens.accent(context)),
        if (real != null)
          Positioned(
            left: (width * real - 1).clamp(0.0, width),
            top: (height - 14) / 2,
            child: Container(width: 2, height: 14, color: PlayerTokens.text),
          ),
        if (focused)
          Positioned(
            left: x - 7,
            top: (height - 14) / 2,
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                  color: PlayerTokens.focus, shape: BoxShape.circle),
            ),
          ),
        if (controller.isSeeking)
          Positioned(
            left: (x - bubbleWidth / 2).clamp(-60.0, width - bubbleWidth + 60),
            bottom: height + 2,
            width: bubbleWidth,
            child: _SeekBubble(controller: controller, position: position),
          ),
      ],
    );
  }
}

class _SeekBubble extends StatelessWidget {
  const _SeekBubble({required this.controller, required this.position});
  final TvPlayerController controller;
  final Duration position;

  @override
  Widget build(BuildContext context) {
    final offset = controller.seekOffset;
    final sign = offset.isNegative ? '−' : '+';
    return Center(
      child: Container(
        key: const ValueKey('player_seek_bubble'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: PlayerTokens.overVideo,
          borderRadius: BorderRadius.circular(PlayerTokens.radius),
          border: Border.all(color: PlayerTokens.hairline),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(formatClock(position),
                style: PlayerTokens.seekTarget),
            const SizedBox(width: 8),
            Text('$sign${formatClock(offset.abs())}',
                style: PlayerTokens.label
                    .copyWith(color: PlayerTokens.accentText(context))),
          ]),
          if (controller.seekNeedsOk)
            Text(controller.loc.rep_hint_jump, style: PlayerTokens.caption),
        ]),
      ),
    );
  }
}

/// Anterior · −10 · pausa · +10 · siguiente, y «Desde el inicio» a la derecha.
class TvTransportButtons extends StatelessWidget {
  const TvTransportButtons({super.key, required this.controller});
  final TvPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final center = c.transportButtons.where((id) => id != 'restart').toList();
    return SizedBox(
      height: PlayerTokens.playSize,
      child: Stack(alignment: Alignment.center, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < center.length; i++) ...[
            if (i > 0) const SizedBox(width: 16),
            _button(context, center[i]),
          ],
        ]),
        Align(
          alignment: Alignment.centerRight,
          child: _button(context, 'restart'),
        ),
      ]),
    );
  }

  Widget _button(BuildContext context, String id) {
    final c = controller;
    final loc = c.loc;
    final focused = c.layer == TvPlayerLayer.transport && c.focusId == id;
    final enabled = c.isTransportEnabled(id);
    final tone = TvTone.of(context, focused: focused, enabled: enabled);
    final paused = c.snap.paused || c.snap.completed;
    final (icon, name) = switch (id) {
      'prev' => (RensiIcons.previous, loc.rep_prev_episode),
      'back10' => (RensiIcons.back10, loc.rep_back_10),
      'play' => paused
          ? (RensiIcons.play, loc.rep_play)
          : (RensiIcons.pause, loc.rep_pause),
      'fwd10' => (RensiIcons.forward10, loc.rep_forward_10),
      'next' => (RensiIcons.next, loc.next_episode),
      _ => (RensiIcons.restart, loc.rep_restart),
    };
    final play = id == 'play';
    final size = play ? PlayerTokens.playSize : PlayerTokens.buttonSize;
    if (id == 'restart') {
      return TvPlate(
        key: const ValueKey('f:player:restart'),
        focused: focused,
        enabled: enabled,
        semanticLabel: name,
        height: size,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        onTap: () => c.activate(id),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 20, color: tone.primary),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PlayerTokens.bodyStrong.copyWith(color: tone.primary)),
          ),
        ]),
      );
    }
    return TvPlate(
      key: ValueKey('f:player:$id'),
      focused: focused,
      enabled: enabled,
      semanticLabel: name,
      shape: play ? BoxShape.circle : BoxShape.rectangle,
      width: size,
      height: size,
      onTap: () => c.activate(id),
      child: Center(
        child: Icon(icon, size: play ? 32 : 24, color: tone.primary),
      ),
    );
  }
}

/// Fichas con nombre y valor actual: se ve el estado sin abrir nada.
class TvOptionsBar extends StatelessWidget {
  const TvOptionsBar({super.key, required this.controller});
  final TvPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final ids = c.optionIds;
    // Sin «Grabar» (apagada de fábrica), la fila de siempre, sin tocar.
    if (!RecordingGate.on) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < ids.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            // Flexible: con siete fichas o letra grande encogen antes que salirse.
            Flexible(child: _chip(context, ids[i], PlayerTokens.chipWidth)),
          ],
        ],
      );
    }
    // Las fichas encogen hasta un mínimo legible; si aun así no caben (diez
    // fichas: grabar, último canal y «volver al directo» a la vez), la fila
    // se desplaza y la ficha con el foco queda siempre a la vista.
    return LayoutBuilder(builder: (context, box) {
      const gap = 8.0;
      final n = ids.length;
      final extra = ids.contains('go_live') ? _goLiveExtra : 0.0;
      final room = box.maxWidth.isFinite
          ? (box.maxWidth - gap * (n - 1) - extra) / n
          : PlayerTokens.chipWidth;
      final width =
          room.clamp(PlayerTokens.chipMinWidth, PlayerTokens.chipWidth);
      final row = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < n; i++) ...[
            if (i > 0) const SizedBox(width: gap),
            _InView(
              show: c.focusId == ids[i],
              child: _chip(context, ids[i],
                  ids[i] == 'go_live' ? width + _goLiveExtra : width),
            ),
          ],
        ],
      );
      return Center(
        child: SingleChildScrollView(
          key: const ValueKey('f:player:opts:scroll'),
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          child: row,
        ),
      );
    });
  }

  /// «Volver al directo» no tiene rótulo corto en ningún idioma: más ancha.
  static const _goLiveExtra = 56.0;

  Widget _chip(BuildContext context, String id, double width) {
    final c = controller;
    final s = c.snap;
    final loc = c.loc;
    final focused = c.focusId == id;
    // «Grabar» en un canal que no se puede: apagada (pero con foco y OK, que
    // dice por qué).
    final off = id == 'record' && (!s.canRecord || s.recordSaving);
    final tone = TvTone.of(context, focused: focused, enabled: !off || focused);
    final (icon, name, value) = switch (id) {
      'go_live' => (RensiIcons.liveOn, loc.rep_back_to_live, loc.rep_live),
      'pause' => (
          s.paused ? RensiIcons.play : RensiIcons.pause,
          loc.ret_chip_pause,
          s.paused ? loc.ret_chip_resume_do : loc.ret_chip_pause_do,
        ),
      'audio' => (RensiIcons.audio, loc.rep_audio, audioValue(s, loc)),
      'subs' => (RensiIcons.subtitles, loc.rep_subtitles, subtitleValue(s, loc)),
      'speed' => (RensiIcons.speed, loc.rep_speed, speedLabel(s.speed, loc)),
      'fit' => (RensiIcons.aspect, loc.rep_screen, fitLabel(s.fit, loc)),
      'episodes' => (
          PlayerIcons.episodes,
          loc.rep_episodes,
          episodeCode(s.season, s.episode, loc).isEmpty
              ? '${s.queueIndex + 1} / ${s.queueLength}'
              : episodeCode(s.season, s.episode, loc),
        ),
      'record' => (
          RensiIcons.record,
          loc.dvr_record,
          s.recordSaving
              ? loc.ret_rec_saving
              : !s.canRecord
                  ? loc.ret_rec_chip_off
                  : s.recording
                  ? loc.ret_rec_chip_stop
                  : loc.ret_rec_chip_start,
        ),
      'channels' => (
          PlayerIcons.channelList,
          loc.rep_channels,
          '${s.queueIndex + 1} / ${s.queueLength}',
        ),
      // Rótulo corto (cabe en los 10 idiomas) y, debajo, a qué canal vuelve.
      'last_channel' => (
          RensiIcons.history,
          loc.ret_chip_last,
          c.lastChannelTitle ?? '—',
        ),
      'favorite' => (
          s.isFavorite ? RensiIcons.favoriteOn : RensiIcons.favorite,
          loc.rep_favorite,
          s.isFavorite ? loc.rep_yes : loc.rep_no,
        ),
      _ => (RensiIcons.more, loc.rep_more, loc.rep_more_value),
    };
    return TvPlate(
      key: ValueKey('f:player:opt:$id'),
      focused: focused,
      semanticLabel: '$name, $value',
      width: width,
      height: PlayerTokens.chipHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      onTap: () => c.activate(id),
      child: Row(children: [
        Icon(icon, size: 20, color: tone.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // El rótulo tampoco se corta: en los idiomas de palabras largas
              // encoge un poco («Sous-titres», «Vorheriger»).
              FittedBox(
                key: ValueKey('f:player:opt:$id:name'),
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(name,
                    maxLines: 1,
                    style:
                        PlayerTokens.caption.copyWith(color: tone.secondary)),
              ),
              // El valor es lo importante de la ficha: encoge antes que cortarse.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value,
                    style: PlayerTokens.bodyStrong.copyWith(color: tone.primary)),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

/// Trae a la vista a su hijo cuando le toca ([show]): la ficha con el foco en
/// una fila que no cabe entera.
class _InView extends StatelessWidget {
  const _InView({required this.show, required this.child});
  final bool show;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (show) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final position = Scrollable.maybeOf(context)?.position;
        if (position == null || position.maxScrollExtent <= 0) return;
        Scrollable.ensureVisible(context, alignment: 0.5);
      });
    }
    return child;
  }
}
