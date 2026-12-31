import '../../design/copia_parts.dart';
import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Copia automática semanal en el propio aparato.
final backupAuto = PrefKey<bool>(
  'backup_auto',
  defaultValue: true,
  setting: SettingDescriptor.toggle(
    section: SettingSection.backup,
    title: (loc) => loc.bak_auto_title,
    subtitle: (loc) => loc.bak_auto_subtitle,
    icon: CopiaIcons.weekly,
  ),
);

/// Dónde se guarda: 'app' | 'downloads' | 'usb'. Si ese sitio no está
/// disponible se usa la carpeta de la app. Se lee con `AutoBackup.target()`:
/// en la TV, sin elegir nada, es Descargas.
final backupAutoTarget = PrefKey<String>(
  'backup_auto_target',
  defaultValue: 'app',
  normalize: (v) => const {'app', 'downloads', 'usb'}.contains(v) ? v : null,
);

/// Última copia automática correcta (epoch ms).
const backupLastAt = PrefKey<int>(
  'backup_last_at',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'cuándo se hizo la última copia en este aparato',
);

/// Si la última copia automática falló.
const backupLastFailed = PrefKey<bool>(
  'backup_last_failed',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'resultado de la última copia en este aparato',
);

/// Si ya se limpiaron las copias automáticas de versiones anteriores
/// (`OldBackups.cleanAutomatic`).
const backupOldCleaned = PrefKey<bool>(
  'backup_old_cleaned',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'se revisan las copias que hay en este aparato',
);

/// Copias con claves de las que el usuario dijo «Dejar»: por su ruta aquí o por
/// su id en Drive.
const backupExposedKept = PrefKey<List<String>>(
  'backup_exposed_kept',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'respuestas sobre los archivos de este aparato',
);

/// Ajustes de otros modelos de aparato recibidos en una copia, a la espera de
/// volver a uno de ellos: `{modelo: {clave: valor}}`.
const backupOtherModels = PrefKey<String>(
  'backup_other_models',
  defaultValue: '{}',
  scope: PrefScope.device,
  reason: 'viaja aparte, en la sección de ajustes por modelo de la copia',
);

/// Época de restauración (epoch ms): ver `RestoreHooks`.
const backupRestoredAt = PrefKey<int>(
  'backup_restored_at',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'cuándo se restauró una copia en este aparato',
);

/// Última restauración que ya atendió cada interesado de `RestoreHooks`.
const backupRestoreHandled = PrefKey<int>(
  'backup_restore_handled_',
  defaultValue: 0,
  family: true,
  scope: PrefScope.device,
  reason: 'qué restauraciones de este aparato ya se atendieron',
);

/// Compilación que abrió la app por última vez: da nombre a la instantánea de
/// una actualización (`UpgradeGuard`).
const upgradeLastBuild = PrefKey<int>(
  'upgrade_last_build',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'qué versión de la app se usó por última vez en este aparato',
);

/// `RESTORE_PRE_UPGRADE` ya aplicado por esta compilación.
const upgradeRolledBackBy = PrefKey<int>(
  'upgrade_rolled_back_by',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'qué versión de retroceso ya hizo su trabajo en este aparato',
);

final copiaPrefs = PrefsFragment(
  'copia',
  keys: [
    backupAuto,
    backupAutoTarget,
    backupLastAt,
    backupLastFailed,
    backupOldCleaned,
    backupExposedKept,
    backupOtherModels,
    backupRestoredAt,
    backupRestoreHandled,
    upgradeLastBuild,
    upgradeRolledBackBy,
  ],
);
