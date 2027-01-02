import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «drive».
/// Cómo se añade uno: lib/repositories/prefs/README.md

/// Copia automática en Drive. Apagada hasta que el usuario la enciende: saca
/// datos del aparato sin que nadie lo pida en ese momento.
const driveBackupAuto = PrefKey<bool>('drive_backup_auto', defaultValue: false);

/// Cuenta conectada la última vez, para ofrecer «Reconectar ‹cuenta›».
const driveAccountLabel =
    PrefKey<String>('drive_account_label', defaultValue: '', isAccount: true);

/// Carpetas de vídeos elegidas: JSON `[{"id": …, "name": …}]`. Son de la cuenta:
/// llevan sus identificadores y los nombres que les puso su dueño.
const driveFolders =
    PrefKey<String>('drive_folders', defaultValue: '', isAccount: true);

const driveBackupState = PrefKey<String>(
  'drive_backup_state',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'cuándo subió ESTE aparato su última copia y con qué resultado',
);

/// Retirada: la sincronización ya no es una vista previa. Sigue declarada
/// para que lo guardado por versiones anteriores tenga dueño; se borra al
/// arrancar.
const drivePreview = PrefKey<bool>(
  'drive_preview',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'retirada: el aviso de «a prueba» se aceptaba en cada aparato',
);

/// Apagada de fábrica. No viaja: cada aparato necesita su propio permiso de
/// Drive y su contraseña de copia, y restaurar una copia no debe encenderla.
const driveSyncEnabled = PrefKey<bool>(
  'drive_sync_enabled',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'se enciende en cada aparato: restaurar una copia no debe hacerlo',
);

/// Cómo se llama ESTE aparato en «Mis aparatos» y en la lista de copias.
/// Vacío = su modelo.
const driveDeviceName = PrefKey<String>(
  'drive_device_name',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'el nombre de ESTE aparato: en otro sería el nombre equivocado',
);

/// De qué aparato llegó el avance de cada título de «Seguir viendo»: JSON.
const driveSyncOrigins = PrefKey<String>(
  'drive_sync_origins',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'qué recibió ESTE aparato de los demás: en otro no sería verdad',
);

/// Solo cruzan los seis ajustes que cruzaban en la 2.24.1 (idioma, idiomas
/// de audio y subtítulos, apariencia): el usuario dijo «Ahora no» al resto.
const driveSyncSettingsBasic = PrefKey<bool>(
  'drive_sync_settings_basic',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'qué comparte ESTE aparato se decide en él',
);

/// Cómo estaban los ajustes personales la última vez que se miraron (clave →
/// valor): JSON. Distingue «ya estaba así» de «lo acaba de cambiar» cuando
/// un ajuste empieza a viajar.
const driveSyncSettingsSeen = PrefKey<String>(
  'drive_sync_settings_seen',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'lo que ESTE aparato ya había visto de sus propios ajustes',
);

/// Falta preguntar, una vez, a quien ya sincronizaba en la 2.24.1 si sus
/// demás ajustes pasan también a viajar.
const driveSyncSettingsAsk = PrefKey<bool>(
  'drive_sync_settings_ask',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'una pregunta pendiente en ESTE aparato',
);

/// Cómo fue la última sincronización y qué aparatos había: JSON.
const driveSyncState = PrefKey<String>(
  'drive_sync_state',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'cuándo sincronizó ESTE aparato y con qué resultado',
);

/// Bajas hechas por el usuario pendientes de contar a sus otros aparatos.
const driveSyncJournal = PrefKey<List<String>>(
  'drive_sync_journal',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'bajas de este aparato aún sin sincronizar',
);

/// Regla única para los secretos de Drive: no salen del aparato, ni en la copia
/// a archivo ni en la de Drive. La copia CON contraseña sí lleva el nombre de la
/// cuenta, y con él se ofrece «Reconectar».

final drivePrefs = PrefsFragment(
  'drive',
  keys: [
    driveBackupAuto,
    driveAccountLabel,
    driveFolders,
    driveBackupState,
    drivePreview,
    driveSyncEnabled,
    driveDeviceName,
    driveSyncState,
    driveSyncOrigins,
    driveSyncSettingsBasic,
    driveSyncSettingsAsk,
    driveSyncSettingsSeen,
    driveSyncJournal,
  ],
  secrets: const [
    SecretPref(
      'drive.tokens.',
      family: true,
      scope: PrefScope.device,
      reason: 'el permiso de Drive se da en cada aparato',
    ),
    SecretPref(
      'drive.own_client',
      scope: PrefScope.device,
      reason: 'lleva un secreto, y solo sirve junto al permiso de ese aparato',
    ),
    SecretPref(
      'drive.backup.passphrase',
      scope: PrefScope.device,
      reason: 'dentro de una copia sin cifrar dejaría abiertas las demás',
    ),
  ],
);
