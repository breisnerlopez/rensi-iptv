import 'dart:convert';

import 'package:flutter/material.dart' show FontWeight, TextAlign;

import '../../security/pin_hash.dart';
import 'pref_key.dart';

/// Lo último que Rensi supo de si la app entera está tras el PIN
/// (`TvHomeService.homeScreenLocked`). Lo lee el lado nativo, que repone las
/// tarjetas del Inicio de la TV sin Flutter y no puede leer el PIN
/// (TvHomeRules.kt, `appLocked`).
const tvHomeAppLocked = PrefKey<bool>(
  'tv_home_app_locked',
  defaultValue: false,
  scope: PrefScope.device,
  reason: 'reflejo del PIN de este aparato, que tampoco viaja; se recalcula',
);

/// Títulos que se pasaron a incógnito a mitad: no se publican en el Inicio de
/// la TV hasta que se vuelvan a ver sin él. `[{p, ids, s, at}]`.
const tvHomePrivateTitles = PrefKey<String>(
  'tv_home_private_titles',
  defaultValue: '[]',
  scope: PrefScope.device,
  reason: 'rastro de una sesión privada en este aparato: no debe salir de él',
);

/// Las claves que existían antes del registro. Se siguen leyendo y escribiendo
/// con los métodos de `UserPreferences` o del servicio dueño; aquí se declara
/// su tipo y qué hace con ellas la copia de seguridad.
final corePrefs = PrefsFragment(
  'base',
  keys: [
    // ── UserPreferences ─────────────────────────────────────────────────────
    const PrefKey<String>('last_playlist', defaultValue: ''),
    // El mismo número suena muy distinto en una TV y en un teléfono.
    const PrefKey<double>('volume',
        defaultValue: 100,
        // Es de cada aparato: solo lo mueven el deslizador del envío y la
        // atenuación por avisos, y ni la TV ni el teléfono tienen otro control
        // para subirlo. Un 0 llegado de otro lo dejaría mudo sin remedio (y
        // un 0 no se restaura nunca: `BackupRestorer`).
        scope: PrefScope.backupPerModel),
    const PrefKey<String>('audio_track',
        defaultValue: 'auto', normalize: trackPreference),
    const PrefKey<String>('subtitle_track',
        defaultValue: 'auto', normalize: trackPreference),
    const PrefKey<String>('video_quality', defaultValue: 'auto'),
    const PrefKey<bool>('background_play', defaultValue: true),
    const PrefKey<double>('subtitle_font_size', defaultValue: 32),
    const PrefKey<double>('subtitle_height', defaultValue: 1.4),
    const PrefKey<double>('subtitle_letter_spacing', defaultValue: 0),
    const PrefKey<double>('subtitle_word_spacing', defaultValue: 0),
    const PrefKey<int>('subtitle_text_color', defaultValue: 0xffffffff),
    const PrefKey<int>('subtitle_background_color', defaultValue: 0xaa000000),
    PrefKey<int>('subtitle_font_weight', defaultValue: FontWeight.normal.index),
    PrefKey<int>('subtitle_text_align', defaultValue: TextAlign.center.index),
    const PrefKey<double>('subtitle_padding', defaultValue: 24),
    PrefKey<String>(
      'locale',
      defaultValue: '',
      normalize: (v) => RegExp(r'^[a-z]{2,3}$').hasMatch(v) ? v : null,
    ),
    const PrefKey<List<String>>('hidden_categories', defaultValue: []),
    const PrefKey<List<String>>('locked_categories', defaultValue: []),
    const PrefKey<String>('theme_mode', defaultValue: 'dark'),
    const PrefKey<bool>('brightness_gesture', defaultValue: true),
    const PrefKey<bool>('volume_gesture', defaultValue: true),
    const PrefKey<bool>('seek_gesture', defaultValue: true),
    const PrefKey<bool>('speed_up_on_long_press', defaultValue: true),
    const PrefKey<bool>('seek_on_double_tap', defaultValue: true),
    const PrefKey<bool>('auto_pip_on_home', defaultValue: true),
    const PrefKey<bool>('tv_standalone_allowed', defaultValue: false),
    const PrefKey<bool>('dvr_experimental_enabled', defaultValue: false),
    const PrefKey<bool>('pause_cast_on_call', defaultValue: true),
    const PrefKey<double>('playback_speed', defaultValue: 1),
    const PrefKey<String>('video_fit', defaultValue: 'contain'),
    const PrefKey<String>('xmltv_url', defaultValue: ''),
    const PrefKey<bool>('amoled_enabled', defaultValue: false),
    const PrefKey<String>('accent_id', defaultValue: ''),
    const PrefKey<bool>('tv_home_publish_movies', defaultValue: true),
    const PrefKey<bool>('tv_home_publish_series', defaultValue: true),
    const PrefKey<bool>('tv_home_publish_live', defaultValue: true),
    const PrefKey<bool>('tv_home_watch_next', defaultValue: true),
    tvHomeAppLocked,
    tvHomePrivateTitles,
    // Viaja la preferencia. El plano de hardware depende del chip: al llegar
    // de otro aparato la valida `DeviceFit` y, si aquí no vale, «Automático».
    PrefKey<String>(
      'video_surface',
      defaultValue: 'auto',
      normalize: (v) =>
          RegExp(r'^[a-z0-9_]{1,40}$').hasMatch(v) ? v : null,
    ),
    // Viaja la preferencia. El decodificador bueno en un teléfono puede dejar
    // una TV en verde: al llegar de otro aparato la valida `DeviceFit`.
    PrefKey<String>(
      'video_decoder_mode',
      defaultValue: 'auto',
      normalize: (v) =>
          RegExp(r'^[a-z0-9_]{1,40}$').hasMatch(v) ? v : null,
    ),
    const PrefKey<int>(
      'ok_hint_shown_count',
      defaultValue: 0,
      scope: PrefScope.device,
      reason: 'cuántas veces se enseñó la ayuda en esta instalación',
    ),
    const PrefKey<bool>(
      'tmdb_onboarding_seen',
      defaultValue: false,
      scope: PrefScope.device,
      reason: 'aviso que se enseña una sola vez por instalación',
    ),
    const PrefKey<String>(
      'cast_device_id',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'identidad de este aparato: clonarla haría que dos se hicieran '
          'pasar por el mismo',
    ),
    const PrefKey<int>(
      'lastSync_',
      defaultValue: 0,
      family: true,
      scope: PrefScope.cache,
      reason: 'fecha del catálogo guardado aquí, que no viaja',
    ),
    const PrefKey<bool>(
      'empty_answer:',
      defaultValue: false,
      family: true,
      scope: PrefScope.cache,
      reason: 'el servidor respondió vacío una vez: se aclara en la siguiente '
          'sincronización del catálogo de este aparato',
    ),
    // ── Otros servicios ─────────────────────────────────────────────────────
    const PrefKey<List<String>>('recent.searches', defaultValue: []),
    PrefKey<String>(
      'tmdb.wishlist',
      defaultValue: '[]',
      normalize: (v) => v.isEmpty || jsonDecode(v) is List ? v : null,
    ),
    for (final cache in [
      'tmdb.search.',
      'tmdb.details.',
      'tmdb.discover.',
      'tmdb.genres.',
    ])
      PrefKey<Object>(
        cache,
        defaultValue: '',
        family: true,
        scope: PrefScope.cache,
        reason: 'respuestas de TMDb guardadas; se vuelven a pedir',
      ),
    const PrefKey<bool>(
      'playlist.secrets.migrated.v1',
      defaultValue: false,
      scope: PrefScope.device,
      reason: 'marca de una migración interna de esta instalación',
    ),
    const PrefKey<String>(
      'standalone.consent.',
      defaultValue: '',
      family: true,
      scope: PrefScope.device,
      reason: 'permisos entre este teléfono y una TV emparejada',
    ),
  ],
  secrets: [
    const SecretPref('tmdb.credential'),
    // Viaja el resumen con sal, nunca el PIN.
    SecretPref(
      'parental.pin',
      normalize: (v) => PinHash.tryParse(v) == null ? null : v,
    ),
    const SecretPref(
      'playlist.',
      family: true,
      scope: PrefScope.device,
      reason: 'dirección, usuario y contraseña de cada lista: viajan dentro de '
          'la sección de listas',
    ),
    const SecretPref(
      'cast.',
      family: true,
      scope: PrefScope.device,
      reason: 'certificado, identidad y emparejamientos de este aparato',
    ),
    const SecretPref(
      'tv.standalone.creds.',
      family: true,
      scope: PrefScope.device,
      reason: 'credenciales prestadas por un teléfono emparejado con esta TV',
    ),
  ],
  tables: const [
    BackupTable('playlists'),
    BackupTable('watch_histories'),
    BackupTable('favorites'),
    BackupTable('reminders'),
    BackupTable(
      'downloads',
      scope: PrefScope.device,
      reason: 'describe archivos de vídeo que están en este aparato',
    ),
    BackupTable(
      'categories',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
      keepForFilePlaylists: true,
    ),
    BackupTable(
      'm3u_items',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
      keepForFilePlaylists: true,
    ),
    BackupTable(
      'm3u_series',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
      keepForFilePlaylists: true,
    ),
    BackupTable(
      'm3u_episodes',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
      keepForFilePlaylists: true,
    ),
    BackupTable(
      'user_infos',
      scope: PrefScope.cache,
      reason: 'datos de la cuenta que devuelve el proveedor',
    ),
    BackupTable(
      'server_infos',
      scope: PrefScope.cache,
      reason: 'datos del servidor que devuelve el proveedor',
    ),
    BackupTable(
      'live_streams',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
    ),
    BackupTable(
      'vod_streams',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
    ),
    BackupTable(
      'series_streams',
      scope: PrefScope.cache,
      reason: 'catálogo: se vuelve a descargar del proveedor',
    ),
    BackupTable(
      'series_infos',
      scope: PrefScope.cache,
      reason: 'ficha de serie: se vuelve a pedir al proveedor',
    ),
    BackupTable(
      'seasons',
      scope: PrefScope.cache,
      reason: 'ficha de serie: se vuelve a pedir al proveedor',
    ),
    BackupTable(
      'episodes',
      scope: PrefScope.cache,
      reason: 'ficha de serie: se vuelve a pedir al proveedor',
    ),
    BackupTable(
      'epg_programs',
      scope: PrefScope.cache,
      reason: 'guía: se vuelve a descargar',
    ),
  ],
);

/// Versiones anteriores guardaban la palabra «null» al elegir en el reproductor
/// una pista que no decía su idioma. No es una preferencia: ni se enseña ni
/// viaja en la copia.
String? trackPreference(String value) => value == 'null' ? null : value;
