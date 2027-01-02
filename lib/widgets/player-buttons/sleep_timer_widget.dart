import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/sleep_timer_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Top-bar player button that opens a bottom sheet of sleep-timer presets
/// and, when a timer is running, overlays the remaining time as a chip.
class SleepTimerWidget extends StatelessWidget {
  const SleepTimerWidget({super.key});

  static const List<Duration> presets = <Duration>[
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 45),
    Duration(minutes: 60),
    Duration(minutes: 90),
    Duration(minutes: 120),
  ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration?>(
      valueListenable: SleepTimerService.instance.remaining,
      builder: (context, remaining, _) {
        final tenFoot = ResponsiveHelper.isTenFoot(context);
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            IconButton(
              // En el propio botón: por fuera, TalkBack no lo une a él.
              tooltip: context.loc.sleep_timer,
              // A larger target on TV, and not only for the finger: the
              // countdown badge below is anchored to this button's box, and
              // the badge's text grew with the 10-foot scale. Without more
              // room underneath it, the badge spills onto the neighbouring
              // toolbar icon — silently, because the Stack does not clip.
              iconSize: tenFoot ? 32 : 24,
              icon: Icon(
                remaining != null
                    ? Icons.bedtime
                    : Icons.bedtime_outlined,
                color: Colors.white,
              ),
              onPressed: () => _openSheet(context),
            ),
            if (remaining != null)
              Positioned(
                // Flush inside the button on TV. The negative offsets were
                // chosen for a 9dp badge on a phone; at 14dp they push it
                // outside the widget's own bounds.
                bottom: tenFoot ? 0 : -2,
                right: tenFoot ? 0 : -4,
                child: _CountdownChip(remaining: remaining),
              ),
          ],
        );
      },
    );
  }

  void _openSheet(BuildContext context) {
    // Con los detalles, cada opción dice a qué hora se apaga (nunca en directo).
    // La compuerta (`alma_detalles`) va dentro de la fachada.
    final alma = PlayerState.currentContent?.contentType != ContentType.liveStream
        ? Alma.of(context)
        : null;
    remoteNavigable(context, () => showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      // Las horas envejecen con la hoja abierta: al tocarla se recalculan
      // (sin temporizador).
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) => Listener(
          onPointerDown: (_) {
            if (alma != null && Alma.permite(AlmaPieza.hora)) refresh(() {});
          },
          child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Row(
                  children: [
                    const Icon(Icons.bedtime, color: Colors.white70),
                    const SizedBox(width: 12),
                    // Flexible: con letra grande el título no se sale.
                    Flexible(
                      child: Text(
                        sheetContext.loc.sleep_timer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: AppThemes.bodySize,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Colors.white12),
              ListTile(
                leading: const Icon(
                  Icons.bedtime_off_outlined,
                  color: Colors.white70,
                ),
                title: Text(
                  sheetContext.loc.sleep_timer_off,
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: SleepTimerService.instance.isActive
                    ? null
                    : const Icon(Icons.check, color: Colors.blue),
                onTap: () {
                  SleepTimerService.instance.cancel();
                  Navigator.of(sheetContext).pop();
                },
              ),
              const Divider(height: 1, color: Colors.white12),
              for (final preset in presets)
                ListTile(
                  leading: const Icon(
                    Icons.schedule,
                    color: Colors.white70,
                  ),
                  title: Text(
                    formatDuration(preset, sheetContext),
                    style: const TextStyle(color: Colors.white),
                  ),
                  subtitle: switch (alma?.sleepAt(preset)) {
                    final at? => AlmaVisible(
                        child: Text(
                          at,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: RensiColors.dark().text2),
                        ),
                      ),
                    null => null,
                  },
                  onTap: () {
                    SleepTimerService.instance.start(preset);
                    Navigator.of(sheetContext).pop();
                  },
                ),
            ],
          ),
        ),
      ),
        ),
      ),
    ));
  }

  /// Formats a duration for the picker rows (e.g. "30 min", "1 h", "1 h 30 min").
  static String formatDuration(Duration d, BuildContext context) {
    final loc = context.loc;
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    if (hours == 0) return '$minutes ${loc.sleep_timer_minutes_suffix}';
    if (minutes == 0) return '$hours ${loc.sleep_timer_hours_suffix}';
    return '$hours ${loc.sleep_timer_hours_suffix} '
        '$minutes ${loc.sleep_timer_minutes_suffix}';
  }
}

class _CountdownChip extends StatelessWidget {
  const _CountdownChip({required this.remaining});

  final Duration remaining;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          color: Colors.black87,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: Colors.white24, width: 0.5),
        ),
        child: Text(
          _formatCountdown(remaining),
          style: TextStyle(
            color: Colors.white,
            fontSize: AppThemes.tenFoot(context, 9),
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  static String _formatCountdown(Duration d) {
    if (d.inHours > 0) {
      final h = d.inHours;
      final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
      return '$h:$m';
    }
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
