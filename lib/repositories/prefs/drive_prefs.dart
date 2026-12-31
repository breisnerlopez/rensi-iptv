import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «drive».
/// Cómo se añade uno: lib/repositories/prefs/README.md

/// Copia automática en Drive. Encendida por defecto: solo actúa cuando el
/// usuario ya conectó su cuenta.
const driveBackupAuto = PrefKey<bool>('drive_backup_auto', defaultValue: true);

/// Cuenta conectada la última vez, para ofrecer «Reconectar ‹cuenta›».
const driveAccountLabel =
    PrefKey<String>('drive_account_label', defaultValue: '');

/// Carpetas de vídeos elegidas: JSON `[{"id": …, "name": …}]`.
const driveFolders = PrefKey<String>('drive_folders', defaultValue: '');

const driveBackupState = PrefKey<String>(
  'drive_backup_state',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'cuándo subió ESTE aparato su última copia y con qué resultado',
);

const driveSyncEnabled = PrefKey<bool>(
  'drive_sync_enabled',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'vista previa: restaurar una copia no debe encenderla en otro aparato',
);

/// Bajas hechas por el usuario pendientes de contar a sus otros aparatos.
const driveSyncJournal = PrefKey<List<String>>(
  'drive_sync_journal',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'bajas de este aparato aún sin sincronizar',
);

const driveSyncRestored = PrefKey<bool>(
  'drive_sync_restored',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'este aparato restauró una copia tras su última sincronización',
);

const _drive = {BackupDestination.drive};

final drivePrefs = PrefsFragment(
  'drive',
  keys: [
    driveBackupAuto,
    driveAccountLabel,
    driveFolders,
    driveBackupState,
    driveSyncEnabled,
    driveSyncJournal,
    driveSyncRestored,
  ],
  secrets: const [
    // El permiso no se guarda en el mismo Drive que abre.
    SecretPref('drive.tokens.',
        family: true, isAccount: true, excludedFrom: _drive),
    SecretPref('drive.own_client', excludedFrom: _drive),
    SecretPref(
      'drive.backup.passphrase',
      scope: PrefScope.device,
      reason: 'dentro de una copia sin cifrar dejaría abiertas las demás',
    ),
  ],
);
