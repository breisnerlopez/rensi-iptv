import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// Lo que las pantallas del grupo dicen del estado del servicio: sin conexión
/// con la antigüedad de los datos, límite diario con la hora de vuelta, o
/// nada. Nunca un error genérico ni un «Reintentar» que gaste cuota.
abstract final class GroupStatus {
  /// Lo que se recomiende o marque ahora no puede salir todavía: en vez de
  /// «Recomendada», se dice «Se enviará cuando vuelva la conexión con el
  /// grupo». (Recién hecho un cambio siempre hay algo pendiente unos segundos;
  /// eso no es un problema que contar.)
  static bool cannotSendNow(GroupService s) =>
      s.quotaUntil != null ||
      switch (s.error) {
        GroupError.offline ||
        GroupError.quota ||
        GroupError.server ||
        GroupError.invalidResponse =>
          true,
        _ => false,
      };

  /// Entre dos consultas «al abrir la pantalla» pasa al menos esto: entrar y
  /// salir de la lista diez veces seguidas no gasta diez veces.
  static const openGap = Duration(minutes: 3);

  /// Para pruebas: la hora con la que se mide [openGap].
  @visibleForTesting
  static DateTime Function()? debugNow;

  static final _opened = Expando<DateTime>('grupo: última consulta al abrir');

  /// Se puede pedir la sincronización de «al abrir la pantalla»: hay grupo,
  /// la cuota del servicio no está agotada y la última consulta (de una
  /// pantalla o del planificador) no es de hace menos de [openGap].
  static bool maySyncOnOpen(GroupService s) {
    if (!s.isConfigured || !s.hasGroup || s.quotaUntil != null) return false;
    final now = (debugNow ?? clock.now)();
    for (final last in [_opened[s], s.lastAt]) {
      if (last == null) continue;
      final since = now.difference(last);
      if (!since.isNegative && since < openGap) return false;
    }
    return true;
  }

  /// La consulta de «al abrir Lista o Actividad». Es de las que la app hace
  /// sola (`auto`): cuenta en el presupuesto del día y, agotado, no sale; así
  /// abrir pantallas nunca deja sin lecturas a lo que llega en segundo plano.
  /// Lo mío pendiente lo sube el planificador con su calma, no esto. El
  /// motivo de un fallo queda en `error` y sale en la franja.
  static void syncOnOpen(GroupService s) {
    if (!maySyncOnOpen(s)) return;
    _opened[s] = (debugNow ?? clock.now)();
    unawaited(s.sync(auto: true).catchError((Object _) => false));
  }

  /// «hace 2 h».
  static String ago(AppLocalizations loc, Duration d) {
    if (d.inMinutes < 1) return loc.grp_hace_ahora;
    if (d.inMinutes < 60) return loc.grp_hace_min(d.inMinutes);
    if (d.inHours < 24) return loc.grp_hace_h(d.inHours);
    return loc.grp_hace_d(d.inDays);
  }

  /// El aviso que toca ahora, o null si todo va bien.
  static String? message(BuildContext context, GroupService s,
      {DateTime? now}) {
    final loc = context.loc;
    final here = now ?? clock.now();
    // La cuota manda: mientras dure no se pide nada, diga lo que diga el
    // último intento.
    final until = s.quotaUntil;
    if (until != null) {
      final hour = MaterialLocalizations.of(context).formatTimeOfDay(
          TimeOfDay.fromDateTime(until),
          alwaysUse24HourFormat:
              MediaQuery.maybeOf(context)?.alwaysUse24HourFormat ?? true);
      return loc.grp_estado_quota(hour);
    }
    switch (s.error) {
      case null || GroupError.quota:
        // Cuota ya renovada: el planificador lo reintenta solo.
        return null;
      case GroupError.offline:
        final last = s.lastAt;
        return last == null
            ? loc.grp_estado_offline_never
            : loc.grp_estado_offline(ago(loc, here.difference(last)));
      case GroupError.expelled || GroupError.banned:
        return loc.grp_fin_expelled;
      case GroupError.gone:
        return loc.grp_fin_gone;
      default:
        return loc.grp_estado_server;
    }
  }
}

/// Franja con el estado del grupo. No se enfoca (no hay nada que pulsar: el
/// servicio vuelve solo) y el lector de pantalla la anuncia al aparecer.
class GroupStatusBanner extends StatelessWidget {
  const GroupStatusBanner({super.key, required this.service, this.now});

  final GroupService service;

  /// Para pruebas.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final text = GroupStatus.message(context, service, now: now);
    if (text == null) return const SizedBox.shrink();
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        key: const ValueKey('grp:estado'),
        margin: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, RensiSpace.s3),
        padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s3, vertical: RensiSpace.s2),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: BorderRadius.circular(RensiRadius.image),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(
                service.quotaUntil == null &&
                        service.error == GroupError.offline
                    ? RensiIcons.offline
                    : RensiIcons.info,
                size: m.iconSize,
                color: c.text2,
              ),
            ),
            const SizedBox(width: RensiSpace.s2),
            Expanded(
              child: Text(text, style: t.body.copyWith(color: c.text)),
            ),
          ],
        ),
      ),
    );
  }
}
