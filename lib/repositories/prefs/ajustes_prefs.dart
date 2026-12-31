import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Claves, secretos y tablas del flujo «ajustes».
/// Cómo se añade uno: lib/repositories/prefs/README.md

// ── Apariencia ──────────────────────────────────────────────────────────────

/// Margen extra alrededor de toda la app en TV, en tanto por ciento del lado,
/// para paneles que recortan los bordes. Depende de la pantalla.
final tvOverscan = PrefKey<double>(
  'tv_overscan',
  defaultValue: 0,
  scope: PrefScope.backupPerModel,
  normalize: (v) => v.clamp(0.0, tvOverscanMax).toDouble(),
);

const double tvOverscanMax = 6;

const startSectionValues = [
  'home', 'movies', 'series', 'live', 'last', 'channel', //
];

/// Con qué se abre la app: una sección, donde se dejó ('last') o el último
/// canal ('channel').
final startSection = PrefKey<String>(
  'start_section',
  defaultValue: 'home',
  normalize: (v) => startSectionValues.contains(v) ? v : null,
  setting: SettingDescriptor.choice(
    section: SettingSection.appearance,
    title: (loc) => loc.aju_start_section,
    subtitle: (loc) => loc.aju_start_section_help,
    order: 60,
    options: [
      SettingOption('home', (loc) => loc.nav_home),
      SettingOption('movies', (loc) => loc.movies),
      SettingOption('series', (loc) => loc.series_plural),
      SettingOption('live', (loc) => loc.live),
      SettingOption('last', (loc) => loc.aju_start_last),
      SettingOption('channel', (loc) => loc.aju_start_channel),
    ],
  ),
);

/// Línea de ayuda con lo que hacen los botones del mando.
final showRemoteHints = PrefKey<bool>(
  'show_remote_hints',
  defaultValue: true,
  setting: SettingDescriptor.toggle(
    section: SettingSection.appearance,
    title: (loc) => loc.aju_remote_hints,
    subtitle: (loc) => loc.aju_remote_hints_help,
    order: 62,
    audience: SettingAudience.tvOnly,
  ),
);

/// Franja con el resumen del título enfocado en el Inicio.
final homeContextStrip = PrefKey<bool>(
  'home_context_strip',
  defaultValue: true,
  setting: SettingDescriptor.toggle(
    section: SettingSection.appearance,
    title: (loc) => loc.aju_context_strip,
    subtitle: (loc) => loc.aju_context_strip_help,
    order: 61,
    audience: SettingAudience.tvOnly,
  ),
);

/// Abrir Rensi al encender el televisor. Necesita parte nativa.
final launchOnBoot = PrefKey<bool>(
  'launch_on_boot',
  defaultValue: false,
  scope: PrefScope.backupPerModel,
  setting: SettingDescriptor.toggle(
    section: SettingSection.advanced,
    title: (loc) => loc.aju_launch_on_boot,
    subtitle: (loc) => loc.aju_launch_on_boot_help,
    order: 20,
    audience: SettingAudience.tvOnly,
  ),
);

// ── Reproducción y fuentes ──────────────────────────────────────────────────

/// Abrir siempre los vídeos en otro reproductor.
final externalPlayerDefault = PrefKey<bool>(
  'external_player_default',
  defaultValue: false,
  setting: SettingDescriptor.toggle(
    section: SettingSection.playback,
    title: (loc) => loc.aju_external_player,
    subtitle: (loc) => loc.aju_external_player_help,
    order: 80,
  ),
);

/// Cada cuántas horas se vuelve a descargar el catálogo; 0 = solo a mano.
final sourcesRefreshHours = PrefKey<int>(
  'sources_refresh_h',
  defaultValue: 4,
  normalize: (v) => const {0, 4, 12, 24, 72}.contains(v) ? v : null,
  setting: SettingDescriptor.choice(
    section: SettingSection.sources,
    title: (loc) => loc.aju_refresh_every,
    subtitle: (loc) => loc.aju_refresh_every_help,
    order: 30,
    options: [
      SettingOption(0, (loc) => loc.aju_only_by_hand),
      for (final h in const [4, 12, 24, 72])
        SettingOption(h, (loc) => loc.aju_hours(h)),
    ],
  ),
);

/// Identificación que se envía al proveedor. Vacío = la de siempre.
final userAgentGlobal = PrefKey<String>(
  'user_agent_global',
  defaultValue: '',
  normalize: cleanUserAgent,
  setting: SettingDescriptor.text(
    section: SettingSection.sources,
    title: (loc) => loc.aju_user_agent,
    subtitle: (loc) => loc.aju_user_agent_help,
    order: 35,
  ),
);

/// Lo mismo para una sola lista: `userAgentBySource.of(playlistId)`.
const userAgentBySource = PrefKey<String>(
  'user_agent_source_',
  defaultValue: '',
  family: true,
  normalize: cleanUserAgent,
);

/// Una cabecera HTTP no admite saltos de línea ni caracteres de control.
String? cleanUserAgent(String value) {
  final v = value.trim();
  if (v.length > 300 || v.contains(RegExp(r'[^\x20-\x7e]'))) return null;
  return v;
}

/// El User-Agent para pedir algo de [playlistId]: manda el que declara el
/// propio contenido ([itemUserAgent], listas M3U), luego el de la lista, luego
/// el general. Null = que lo ponga quien llama.
Future<String?> resolveUserAgent({
  String? playlistId,
  String? itemUserAgent,
}) async {
  if (itemUserAgent != null && itemUserAgent.trim().isNotEmpty) {
    return itemUserAgent.trim();
  }
  if (playlistId != null) {
    final own = await userAgentBySource.of(playlistId).read();
    if (own.isNotEmpty) return own;
  }
  final global = await userAgentGlobal.read();
  return global.isEmpty ? null : global;
}

// ── Control parental ────────────────────────────────────────────────────────

/// Minutos que Rensi sigue desbloqueado tras acertar el PIN. 0 = lo pide cada
/// vez; -1 = hasta cerrar la app.
final parentalGraceMinutes = PrefKey<int>(
  'parental_grace_min',
  defaultValue: 30,
  normalize: (v) => parentalGraceOptions.contains(v) ? v : null,
);

const parentalGraceOptions = [0, 5, 15, 30, 60, -1];

/// Qué más pide el PIN, además de las categorías bloqueadas: nombres de
/// `ParentalScope`.
final parentalScopePref = PrefKey<List<String>>(
  'parental_scope',
  defaultValue: const [],
  normalize: (v) => v.where(const {'app', 'settings', 'sources'}.contains).toList(),
);

const parentalFailures = PrefKey<int>(
  'parental_failures',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'intentos fallidos del PIN en este aparato',
);

const parentalBlockedUntil = PrefKey<int>(
  'parental_blocked_until',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'espera tras fallar el PIN en este aparato',
);

// ── Estado de la pantalla ───────────────────────────────────────────────────

const settingsLastSection = PrefKey<String>(
  'settings_last_section',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'dónde se quedó el foco en Ajustes, no es una elección',
);

final ajustesPrefs = PrefsFragment(
  'ajustes',
  keys: [
    tvOverscan,
    startSection,
    showRemoteHints,
    homeContextStrip,
    launchOnBoot,
    externalPlayerDefault,
    sourcesRefreshHours,
    userAgentGlobal,
    userAgentBySource,
    parentalGraceMinutes,
    parentalScopePref,
    parentalFailures,
    parentalBlockedUntil,
    settingsLastSection,
  ],
);
