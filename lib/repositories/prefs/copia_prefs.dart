import 'package:flutter/material.dart' show Icons;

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
    icon: Icons.event_repeat,
  ),
);

/// Dónde se guarda: 'app' | 'downloads' | 'usb'. Si ese sitio no está
/// disponible se usa la carpeta de la app.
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

/// Ajustes de otros modelos de aparato recibidos en una copia, a la espera de
/// volver a uno de ellos: `{modelo: {clave: valor}}`.
const backupOtherModels = PrefKey<String>(
  'backup_other_models',
  defaultValue: '{}',
  scope: PrefScope.device,
  reason: 'viaja aparte, en la sección de ajustes por modelo de la copia',
);

final copiaPrefs = PrefsFragment(
  'copia',
  keys: [
    backupAuto,
    backupAutoTarget,
    backupLastAt,
    backupLastFailed,
    backupOtherModels,
  ],
);
