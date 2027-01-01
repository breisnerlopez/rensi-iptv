// Barra del retroceso en directo: de la hora más antigua guardada a la del
// directo, con lo que se está viendo marcado.
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';

import 'player_controls_delegate.dart';
import 'tv_player_parts.dart';
import 'tv_transport.dart';

class TvLiveShiftBar extends StatelessWidget {
  const TvLiveShiftBar({
    super.key,
    required this.shift,
    required this.behind,
    required this.liveLabel,
  });

  final LiveShift shift;

  /// Lo que se pinta: el destino de un salto en curso o lo que se ve.
  final Duration behind;
  final String liveLabel;

  @override
  Widget build(BuildContext context) {
    final live = behind < liveShiftEdge;
    final total = shift.available.inMilliseconds;
    final at = total <= 0
        ? 1.0
        : (1 - behind.inMilliseconds / total).clamp(0.0, 1.0);
    final accent = PlayerTokens.accent(context);
    final dim = PlayerTokens.label.copyWith(color: PlayerTokens.text2);
    final watching = shift.liveAt.subtract(behind);
    return Semantics(
      label: live
          ? liveLabel
          : '${clockLabel(context, watching)}, ${liveShiftBehindLabel(behind)}',
      child: Row(
        key: const ValueKey('player_live_shift_bar'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(clockLabel(context, shift.oldestAt), style: dim),
          const SizedBox(width: 10),
          SizedBox(
            width: 360,
            height: 14,
            child: LayoutBuilder(builder: (context, box) {
              final x = box.maxWidth * at;
              return Stack(clipBehavior: Clip.none, children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 5,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: PlayerTokens.trackRest,
                        borderRadius: RensiRadius.fullAll),
                  ),
                ),
                Positioned(
                  left: 0,
                  width: x,
                  top: 5,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: accent, borderRadius: RensiRadius.fullAll),
                  ),
                ),
                Positioned(
                  left: (x - 7).clamp(0.0, box.maxWidth - 14),
                  top: 0,
                  width: 14,
                  height: 14,
                  child: DecoratedBox(
                    decoration:
                        BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                ),
              ]);
            }),
          ),
          const SizedBox(width: 10),
          Text(clockLabel(context, shift.liveAt), style: dim),
          const SizedBox(width: 14),
          if (live)
            TvBadge(liveLabel, color: PlayerTokens.live)
          else ...[
            Text(clockLabel(context, watching), style: PlayerTokens.bodyStrong),
            const SizedBox(width: 8),
            TvBadge(liveShiftBehindLabel(behind),
                key: const ValueKey('player_live_shift_behind')),
          ],
        ],
      ),
    );
  }
}
