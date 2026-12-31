import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/update/update_controller.dart';

/// Lo que ha ido mal, dicho para quien está en el sofá.
String updateProblemText(AppLocalizations loc, UpdateProblem p) => switch (p) {
      UpdateProblem.offline => loc.dia_up_offline,
      UpdateProblem.rateLimited => loc.dia_up_rate_limited,
      UpdateProblem.server => loc.dia_up_server,
      UpdateProblem.noApk => loc.dia_up_no_apk,
      UpdateProblem.noSpace => loc.dia_up_no_space,
      UpdateProblem.download => loc.dia_up_download_failed,
      UpdateProblem.corrupt => loc.dia_up_corrupt,
      UpdateProblem.wrongApp ||
      UpdateProblem.wrongSignature =>
        loc.dia_up_signature,
      UpdateProblem.rejected => loc.dia_up_rejected,
      UpdateProblem.noInstaller => loc.dia_up_no_installer,
      UpdateProblem.unavailable => loc.dia_up_unavailable,
    };

/// Notas de GitHub (Markdown) como texto corrido. Fuera lo que no es novedad:
/// de la plantilla del repositorio, los nombres de los APK y cómo instalarlos.
String plainReleaseNotes(String markdown) {
  final out = <String>[];
  var skipping = false;
  for (final raw in markdown.replaceAll('\r', '').split('\n')) {
    final line = raw.trimRight();
    if (line.trimLeft().startsWith('#')) {
      skipping = RegExp(r'descarga|download|instalaci|install',
              caseSensitive: false)
          .hasMatch(line);
      if (skipping) continue;
      out.add(line.replaceFirst(RegExp(r'^\s*#+\s*'), ''));
      continue;
    }
    if (RegExp(r'^\s*-{3,}\s*$').hasMatch(line)) {
      skipping = true; // Pie legal de la plantilla.
      continue;
    }
    if (skipping) continue;
    out.add(line.replaceFirst(RegExp(r'^\s*[-*]\s+'), '• '));
  }
  return out
      .join('\n')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
