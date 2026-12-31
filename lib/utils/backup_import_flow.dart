import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/backup/restore_flow.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/services/backup_service.dart';

/// Abre «Restaurar una copia».
///
/// Tras restaurar, la app se reabre entera (`restartAfterRestore`) y quien
/// llamó ya no está en pantalla, así que siempre devuelve null: el tipo se
/// conserva por los sitios que ya la usan.
Future<BackupImportResult?> runBackupImportFlow(BuildContext context) async {
  await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const RestoreScreen()));
  return null;
}

/// Pide una dirección web, descarga la copia y la enseña. Ver
/// [runBackupImportFlow] sobre el valor devuelto.
Future<BackupImportResult?> runBackupImportFromUrlFlow(
  BuildContext context,
) async {
  await restoreFromUrl(context);
  return null;
}
