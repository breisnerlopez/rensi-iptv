import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_runtime.dart';

/// Diagnóstico › Asistente: cuántas peticiones van hoy y qué órdenes ejecutó.
/// Solo nombres de órdenes y cómo acabaron: ni frases, ni títulos, ni la clave.
class AssistantDiagnostics extends StatelessWidget {
  const AssistantDiagnostics({super.key});

  static String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    // El contador se guarda: tras reabrir la app sigue siendo el de hoy.
    unawaited(AssistantRuntime.instance.loadDay());
    return ValueListenableBuilder<int>(
      valueListenable: AssistantRuntime.changes,
      builder: (context, _, __) {
        final orders = AssistantRuntime.orders.reversed.toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              loc.asi_diag_today(AssistantRuntime.instance.askedToday),
              key: const ValueKey('asistente_diag_hoy'),
              style: t.bodyLarge.copyWith(color: c.text),
            ),
            FutureBuilder<int>(
              future: assistantDailyCap.read(),
              builder: (context, cap) => Text(
                (cap.data ?? 0) == 0
                    ? '${loc.asi_cap}: ${loc.asi_cap_none}'
                    : loc.asi_diag_cap(cap.data!),
                key: const ValueKey('asistente_diag_tope'),
                style: t.body.copyWith(color: c.text2),
              ),
            ),
            const SizedBox(height: RensiSpace.s2),
            Text(loc.asi_diag_note, style: t.caption.copyWith(color: c.text3)),
            const SizedBox(height: RensiSpace.s4),
            Text(loc.asi_diag_orders, style: t.label.copyWith(color: c.text3)),
            const SizedBox(height: RensiSpace.s2),
            if (orders.isEmpty)
              Text(loc.asi_diag_none, style: t.body.copyWith(color: c.text2))
            else
              for (final (at, line) in orders)
                Padding(
                  padding: const EdgeInsets.only(bottom: RensiSpace.s1),
                  child: Text('${_time(at)}  $line',
                      style: t.body.copyWith(color: c.text2)),
                ),
          ],
        );
      },
    );
  }
}
