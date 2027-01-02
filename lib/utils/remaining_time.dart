import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Minutos que quedan por ver, para rotularlos. Null si no se puede saber: sin
/// duración conocida (o a cero) o con la posición en el final o más allá, que
/// es una duración mal medida; mejor callar que «Quedan 0 min».
///
/// Redondea hacia arriba y nunca baja de uno: con 20 s por ver queda «1 min»,
/// igual que la guía y las fichas.
int? remainingMinutes(Duration? position, Duration? total) {
  if (total == null || total <= Duration.zero) return null;
  final pos = position == null || position.isNegative ? Duration.zero : position;
  final left = total - pos;
  if (left <= Duration.zero) return null;
  return (left.inMilliseconds / Duration.millisecondsPerMinute).ceil();
}

/// [minutes] en horas y minutos, con el número que decide el plural del rótulo
/// que lo envuelve («1 min restante», «2 h restantes»): la única cifra cuando
/// solo hay una; con horas y minutos a la vez, siempre plural.
({int hours, int minutes, int plural}) splitRemaining(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  return (hours: h, minutes: m, plural: h == 0 ? m : (m == 0 ? h : 2));
}

/// «Queda 1 min», «Quedan 34 min», «Queda 1 h», «Quedan 1 h 5 min». Null si no
/// se sabe cuánto queda ([remainingMinutes]).
String? remainingCaption(
    AppLocalizations loc, Duration? position, Duration? total) {
  final minutes = remainingMinutes(position, total);
  if (minutes == null) return null;
  final r = splitRemaining(minutes);
  if (r.hours == 0) return loc.nav_remaining_min(r.minutes);
  if (r.minutes == 0) return loc.nav_remaining_hours(r.hours);
  return loc.nav_remaining_h(r.hours, r.minutes);
}
