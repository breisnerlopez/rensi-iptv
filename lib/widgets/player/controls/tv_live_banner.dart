// Banner del canal: qué canal es, qué emite ahora y qué viene después.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/screens/help/remote_hints.dart';

import 'player_controls_delegate.dart';
import 'track_labels.dart';
import 'tv_player_controller.dart';
import 'tv_live_shift_bar.dart';
import 'tv_player_parts.dart';
import 'tv_transport.dart';

/// El banner enseña el canal que se ve (y no uno al que se va con el zapping).
bool current0(TvPlayerController c) => c.bannerIndex == c.snap.queueIndex;

class TvLiveBanner extends StatelessWidget {
  const TvLiveBanner({super.key, required this.controller});
  final TvPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final s = c.snap;
    final loc = c.loc;
    final index = c.bannerIndex;
    final entry = c.delegate.queueEntryAt(index);
    final current = current0(c);
    final shift = current0(c) ? c.shift : null;
    final behind = shift == null ? Duration.zero : c.shiftBehind;
    final clock = DateTime.now();
    // Viendo algo de hace un rato, el programa es el de entonces.
    final now = clock.subtract(behind);
    final programmes = c.programmesOf(index) ?? const <PlayerProgramme>[];
    PlayerProgramme? live;
    PlayerProgramme? next;
    for (final p in programmes) {
      if (!now.isBefore(p.start) && now.isBefore(p.end)) {
        live = p;
      } else if (p.start.isAfter(now) && next == null) {
        next = p;
      }
    }
    final badges = [
      if (current)
        if (resolutionBadge(s.videoWidth, s.videoHeight) case final b?) b,
      if (current)
        if (fpsBadge(s) case final f?) f,
      if (current)
        if (channelsLabel(resolvedAudio(s)?.channels, loc) case final ch?) ch,
      if (current && s.incognito) loc.rep_incognito,
    ];
    String range(PlayerProgramme p) =>
        '${clockLabel(context, p.start)} – ${clockLabel(context, p.end)}';

    return Semantics(
      liveRegion: true,
      child: Row(
        key: const ValueKey('player_live_banner'),
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          TvThumb(
            url: entry?.imageUrl ?? s.imageUrl,
            width: 72,
            height: 72,
            fit: BoxFit.contain,
            fallback: RensiIcons.liveOn,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  if (s.queueLength > 1) ...[
                    Text('${entry?.displayNumber ?? index + 1}',
                        style: PlayerTokens.heading
                            .copyWith(color: PlayerTokens.text2)),
                    const SizedBox(width: 10),
                  ],
                  Flexible(
                    child: Text(entry?.title ?? s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PlayerTokens.title(context)),
                  ),
                  if (entry?.isFavorite ?? s.isFavorite) ...[
                    const SizedBox(width: 8),
                    Icon(RensiIcons.favoriteOn,
                        size: 18, color: PlayerTokens.gold),
                  ],
                  const SizedBox(width: 12),
                  if (shift == null || s.paused || behind < liveShiftEdge)
                    TvBadge(s.paused && current ? loc.rep_paused : loc.rep_live,
                        color: s.paused && current ? null : PlayerTokens.live),
                  for (final b in badges) ...[
                    const SizedBox(width: 6),
                    TvBadge(b),
                  ],
                ]),
                const SizedBox(height: 4),
                // Con las fichas abiertas OK es de la ficha: ahí el directo tiene la suya.
                if (s.paused && current && c.layer != TvPlayerLayer.options)
                  Text(shift?.canPause ?? false ? loc.ret_hint_resume : loc.rep_hint_back_to_live,
                      style: PlayerTokens.body)
                else if (live != null) ...[
                  Row(children: [
                    Flexible(
                      child: Text(live.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PlayerTokens.bodyStrong),
                    ),
                    const SizedBox(width: 10),
                    Text(range(live),
                        style: PlayerTokens.label
                            .copyWith(color: PlayerTokens.text2)),
                  ]),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: 420,
                    height: 4,
                    child: LinearProgressIndicator(
                      value: live.progressAt(now),
                      backgroundColor: PlayerTokens.trackRest,
                      color: PlayerTokens.accent(context),
                      borderRadius: RensiRadius.fullAll,
                    ),
                  ),
                ],
                if (shift != null) ...[
                  const SizedBox(height: 8),
                  TvLiveShiftBar(
                      shift: shift, behind: behind, liveLabel: loc.rep_live),
                  if (c.layer != TvPlayerLayer.options) ...[
                    const SizedBox(height: 4),
                    Text(loc.ret_hint_keys,
                        style: PlayerTokens.label
                            .copyWith(color: PlayerTokens.text2)),
                  ],
                ],
                // Las primeras veces: IZQUIERDA y DERECHA ya no abren la lista
                // ni el último canal.
                if (c.shiftEnabled && current && c.layer != TvPlayerLayer.options) ...[
                  const SizedBox(height: 4),
                  _FirstKeysHint(text: loc.ret_hint_first),
                ],
                if (next != null && shift == null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${loc.rep_next_programme}  ${clockLabel(context, next.start)}  ${next.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PlayerTokens.label.copyWith(color: PlayerTokens.text2),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 24),
          Text(clockLabel(context, clock), style: PlayerTokens.heading),
        ],
      ),
    );
  }
}

/// Las tres primeras veces que sale el banner con el retroceso encendido:
/// dónde ha quedado la lista de canales y qué hace ATRÁS. Después no vuelve
/// (y no sale con «Mostrar ayudas del mando» apagado).
class _FirstKeysHint extends StatefulWidget {
  const _FirstKeysHint({required this.text});
  final String text;

  @override
  State<_FirstKeysHint> createState() => _FirstKeysHintState();
}

class _FirstKeysHintState extends State<_FirstKeysHint> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    RemoteHints.instance.claim('live_shift_keys').then((v) {
      if (mounted && v) setState(() => _show = true);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) => !_show
      ? const SizedBox.shrink()
      : Text(widget.text,
          key: const ValueKey('player_shift_first_hint'),
          style: PlayerTokens.label.copyWith(color: PlayerTokens.text2));
}
