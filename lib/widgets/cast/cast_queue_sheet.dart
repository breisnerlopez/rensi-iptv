// Cola de la TV: ver, saltar a un elemento, quitar, y si avanza sola.
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/cast/cast_protocol_v2.dart';
import '../../utils/app_themes.dart';
import 'cast_format.dart';

void openCastQueue(BuildContext context, CastSenderController controller) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: rensi(context).surface2,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ChangeNotifierProvider<CastSenderController>.value(
      value: controller,
      child: const FractionallySizedBox(
          heightFactor: 0.8, child: CastQueueSheet()),
    ),
  );
}

class CastQueueSheet extends StatefulWidget {
  const CastQueueSheet({super.key});

  @override
  State<CastQueueSheet> createState() => _CastQueueSheetState();
}

class _CastQueueSheetState extends State<CastQueueSheet> {
  static const _rowHeight = 64.0;

  late final ScrollController _scroll = ScrollController(
    // Abre con lo actual a la vista, aunque la serie tenga cientos.
    initialScrollOffset:
        (context.read<CastSenderController>().queueIndex - 1)
                .clamp(0, 1 << 20) *
            _rowHeight,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = context.watch<CastSenderController>();
    final queue = c.queue;
    final offline = c.isReconnecting || c.connectionLost;
    final canEdit = c.can(CastCap.queueEdit) && !offline;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(loc.cst_queue,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                        fontSize: AppThemes.h3Size,
                        fontWeight: FontWeight.bold)),
              ),
              Text(loc.cst_queue_position(c.queueIndex + 1, queue.length),
                  style: castLabelStyle(context)),
            ],
          ),
        ),
        if (c.isV2)
          SwitchListTile(
            title: Text(loc.cst_auto_next),
            value: c.autoNext,
            onChanged: offline ? null : c.setAutoNext,
          ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            itemExtent: _rowHeight,
            itemCount: queue.length,
            itemBuilder: (context, i) => _row(context, c, queue[i], i,
                current: i == c.queueIndex,
                enabled: !offline,
                canEdit: canEdit),
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, CastSenderController c, CastMedia m, int i,
      {required bool current, required bool enabled, required bool canEdit}) {
    final loc = context.loc;
    final r = rensi(context);
    return ListTile(
      selected: current,
      selectedColor: r.accent,
      leading: SizedBox(
        width: 72,
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: current
                  ? Icon(RensiIcons.play, color: r.accent, size: 18)
                  : null,
            ),
            CastArtwork(media: m, width: 52, height: 36, radius: 6),
          ],
        ),
      ),
      title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          castEpisodeCode(loc, m),
          if (m.durationMs > 0) castClock(m.durationMs),
        ].where((s) => s.isNotEmpty).join(' · '),
        style: castLabelStyle(context),
      ),
      trailing: canEdit && !current
          ? IconButton(
              tooltip: loc.cst_queue_remove,
              icon: Icon(RensiIcons.close, color: r.text3),
              onPressed: () => c.removeFromQueue(i),
            )
          : null,
      onTap: current || !enabled
          ? null
          : () {
              c.playAt(i);
              Navigator.of(context).maybePop();
            },
    );
  }
}
