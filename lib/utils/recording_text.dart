// Cómo se dicen el tamaño y la duración de una grabación.
import 'package:intl/intl.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// «1,4 GB», «320 MB»: con los números y las unidades del idioma.
String recordingSize(int bytes, AppLocalizations loc) {
  const mb = 1024 * 1024;
  if (bytes >= 1024 * mb) {
    return loc.ret_size_gb(
        NumberFormat('0.0', loc.localeName).format(bytes / (1024 * mb)));
  }
  return loc.ret_size_mb(
      NumberFormat('0', loc.localeName).format((bytes / mb).ceil()));
}

/// «1:02:35», «02:35».
String recordingLength(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60;
  return h > 0 ? '$h:${two(m)}:${two(s % 60)}' : '${two(m)}:${two(s % 60)}';
}

/// «2 h 10 min», «45 min»: un tiempo aproximado, dicho con palabras.
String recordingRoughTime(Duration d, AppLocalizations loc) {
  final minutes = d.inMinutes;
  if (minutes < 60) return loc.ret_dur_m(minutes);
  // De una hora en adelante, de diez en diez minutos: es una estimación.
  return loc.ret_dur_hm(minutes ~/ 60, minutes % 60 ~/ 10 * 10);
}
