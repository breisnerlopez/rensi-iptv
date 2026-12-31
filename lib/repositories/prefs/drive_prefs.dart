import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «drive».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final drivePrefs = PrefsFragment(
  'drive',
  keys: const [
    PrefKey<bool>('drive_backup_auto', defaultValue: true),
    PrefKey<String>('drive_account_label', defaultValue: ''),
    PrefKey<String>('drive_folders', defaultValue: ''),
    PrefKey<bool>(
      'drive_sync_enabled',
      defaultValue: false,
      scope: PrefScope.device,
      reason: 'vista previa que puede borrar datos en otros aparatos: se '
          'enciende a mano en cada uno. Cuando deje de serlo, viajará',
    ),
    PrefKey<String>(
      'drive_backup_state',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'cuándo y cómo acabó la última copia de este aparato',
    ),
  ],
  secrets: const [
    // `drive.tokens.backup` y `drive.tokens.library`.
    SecretPref(
      'drive.tokens.',
      family: true,
      isAccount: true,
      excludedFrom: {BackupDestination.drive},
    ),
    SecretPref(
      'drive.own_client',
      excludedFrom: {BackupDestination.drive},
    ),
    SecretPref(
      'drive.backup.passphrase',
      scope: PrefScope.device,
      reason: 'abre las copias cifradas: no puede ir dentro de una copia',
    ),
  ],
);
