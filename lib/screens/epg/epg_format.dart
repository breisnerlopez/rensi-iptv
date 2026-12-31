import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';

String epgClock(int seconds) {
  final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
}

String epgRange(int start, int end) => '${epgClock(start)} – ${epgClock(end)}';

/// «Hoy», «Mañana», «Ayer» o «vie 2 ene».
String epgDay(BuildContext context, DateTime day, DateTime today) {
  // Por componentes: el día del cambio de hora no dura 24 h.
  final n = DateTime.utc(day.year, day.month, day.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;
  final loc = context.loc;
  if (n == 0) return loc.epg_today;
  if (n == 1) return loc.epg_tomorrow;
  if (n == -1) return loc.epg_yesterday;
  final locale = Localizations.localeOf(context).toString();
  return DateFormat('E d MMM', locale).format(day);
}

String epgGroupName(BuildContext context, EpgGroup g) => switch (g.kind) {
      EpgGroupKind.favorites => context.loc.epg_group_favorites,
      EpgGroupKind.recents => context.loc.epg_group_recents,
      EpgGroupKind.all => context.loc.epg_group_all,
      EpgGroupKind.category => g.name,
    };

/// Texto de un código de `EpgRefreshException`.
String epgProblem(AppLocalizations loc, String code) => switch (code) {
      'http' => loc.epg_error_http,
      'parse' => loc.epg_error_parse,
      'too_large' => loc.epg_error_too_large,
      'no_url' => loc.epg_error_url,
      'empty' => loc.epg_error_empty,
      'storage' => loc.epg_error_storage,
      _ => loc.epg_error_network,
    };
