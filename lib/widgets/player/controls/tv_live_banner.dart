// Banner del canal: qué canal es, qué emite ahora y qué viene después.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';

import 'player_controls_delegate.dart';
import 'track_labels.dart';
import 'tv_player_controller.dart';
import 'tv_player_parts.dart';
import 'tv_transport.dart';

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
    final current = index == s.queueIndex;
    final now = DateTime.now();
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
                  Text(loc.rep_hint_back_to_live, style: PlayerTokens.body)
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
                if (next != null) ...[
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
          Text(clockLabel(context, now), style: PlayerTokens.heading),
        ],
      ),
    );
  }
}
