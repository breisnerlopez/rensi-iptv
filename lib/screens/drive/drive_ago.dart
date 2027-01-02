import 'package:clock/clock.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// «ahora mismo», «hace 5 min», «hace 3 h», «hace 2 d».
String driveAgo(AppLocalizations l, DateTime at, {DateTime? now}) {
  final passed = (now ?? clock.now()).difference(at);
  if (passed.inMinutes < 1) return l.drv_ago_now;
  if (passed.inHours < 1) return l.drv_ago_min(passed.inMinutes);
  if (passed.inDays < 1) return l.drv_ago_h(passed.inHours);
  return l.drv_ago_days(passed.inDays);
}
