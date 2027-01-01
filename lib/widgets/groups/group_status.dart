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
  /// Hay cambios míos que aún no han podido subir: lo que se recomiende ahora
  /// «se enviará cuando vuelva la conexión con el grupo».
  ///
  /// PENDIENTE DE LA API (anunciado para el cierre de M2 del motor): sustituir
  /// por `service.hasPending`. Hasta entonces se deduce del último intento.
  static bool hasPending(GroupService s) => switch (s.error) {
        GroupError.offline ||
        GroupError.quota ||
        GroupError.server ||
        GroupError.invalidResponse =>
          true,
        _ => false,
      };

  /// Cuándo vuelve el servicio tras agotarse la cuota, en la hora del aparato.
  ///
  /// PENDIENTE DE LA API (cierre de M2): sustituir por `service.quotaUntil`.
  /// Hasta entonces, la medianoche del Pacífico (así se renueva la cuota) más
  /// el margen de 20 minutos con que la app reparte los reintentos.
  static DateTime quotaUntil(GroupService s, [DateTime? now]) =>
      nextPacificMidnight(now ?? clock.now())
          .add(const Duration(minutes: 20))
          .toLocal();

  /// La próxima medianoche de Los Ángeles, en UTC. El horario de verano de
  /// EE. UU. va del segundo domingo de marzo al primero de noviembre, a las
  /// 2:00 locales.
  @visibleForTesting
  static DateTime nextPacificMidnight(DateTime now) {
    final utc = now.toUtc();
    final pacific = utc.subtract(_pacificOffset(utc));
    final midnight = DateTime.utc(pacific.year, pacific.month, pacific.day + 1);
    // El desfase es el de ESA medianoche: el día del cambio de hora no es el
    // de ahora.
    return midnight.add(_pacificOffset(midnight.add(_pacificOffset(utc))));
  }

  static Duration _pacificOffset(DateTime utc) {
    DateTime sunday(int month, int nth) {
      final first = DateTime.utc(utc.year, month);
      final day = 1 + (DateTime.sunday - first.weekday) % 7 + 7 * (nth - 1);
      return DateTime.utc(utc.year, month, day);
    }

    // 2:00 PST = 10:00 UTC; 2:00 PDT = 9:00 UTC.
    final start = sunday(3, 2).add(const Duration(hours: 10));
    final end = sunday(11, 1).add(const Duration(hours: 9));
    final summer = !utc.isBefore(start) && utc.isBefore(end);
    return Duration(hours: summer ? 7 : 8);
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
    switch (s.error) {
      case null:
        return null;
      case GroupError.quota:
        final at = quotaUntil(s, here);
        final hour = MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(at),
            alwaysUse24HourFormat:
                MediaQuery.maybeOf(context)?.alwaysUse24HourFormat ?? true);
        return loc.grp_estado_quota(hour);
      case GroupError.offline:
        final last = s.lastAt;
        return last == null
            ? loc.grp_estado_offline_never
            : loc.grp_estado_offline(ago(loc, here.difference(last)));
      case GroupError.expelled:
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
