import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «diagnostico»: actualizaciones, ayudas
/// y bienvenida. `show_remote_hints` la declara «ajustes».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const diagnosticoPrefs = PrefsFragment(
  'diagnostico',
  keys: [
    PrefKey<String>('update_check', defaultValue: 'daily'),
    // La app publicada ignora la beta de una copia hecha en la de pruebas.
    PrefKey<String>('update_channel', defaultValue: 'stable'),
    PrefKey<String>('update_skipped_tag', defaultValue: ''),
    PrefKey<List<String>>('remote_hint_counts', defaultValue: []),
    PrefKey<bool>('setup_card_dismissed', defaultValue: false),
    PrefKey<int>(
      'update_last_check',
      defaultValue: 0,
      scope: PrefScope.device,
      reason: 'cuándo buscó este aparato una actualización',
    ),
    PrefKey<int>(
      'update_retry_after',
      defaultValue: 0,
      scope: PrefScope.device,
      reason: 'espera de este aparato tras una búsqueda fallida',
    ),
    PrefKey<String>(
      'update_found',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'versión encontrada para el procesador de este aparato',
    ),
    PrefKey<String>(
      'first_sync_pending',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'lista cuyo catálogo se quedó a medio bajar en este aparato',
    ),
    PrefKey<String>(
      'update_pending_install',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'instalación a medias en este aparato',
    ),
    PrefKey<String>(
      'update_seen_version',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'novedades ya enseñadas en esta instalación',
    ),
    PrefKey<bool>(
      'welcome_done',
      defaultValue: false,
      scope: PrefScope.device,
      reason: 'bienvenida que se enseña una vez por instalación',
    ),
    PrefKey<int>(
      'crash_notice_seen',
      defaultValue: 0,
      scope: PrefScope.device,
      reason: 'último cierre inesperado de este aparato ya avisado',
    ),
  ],
);
