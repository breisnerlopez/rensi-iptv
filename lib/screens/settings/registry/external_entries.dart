// Lo que otros flujos ponen en Ajustes.
//
// AL FUSIONAR una rama con tarjeta propia, quitar la marca de sus líneas:
//
//     dart tool/settings_enable.dart trakt
//
// (o a mano: cada línea del flujo empieza por `// @trakt `). Nada más.
//
// Un ajuste sencillo —una preferencia y su fila— no pasa por aquí: basta con
// `setting:` en el `PrefKey` de `lib/repositories/prefs/<flujo>_prefs.dart`.
import 'package:flutter/widgets.dart' show Widget;
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart' show RensiToast;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';

import 'package:rensi_iptv/playback/video_surface_setting_tile.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/alma/tu_anio_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_settings_card.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/screens/settings/trakt_settings_card.dart';
import 'package:rensi_iptv/screens/settings/drive_settings_card.dart';
import 'package:rensi_iptv/screens/settings/group_settings_card.dart';
import 'package:rensi_iptv/screens/settings/remote_settings_card.dart';
import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';
import 'package:rensi_iptv/widgets/video_decoder_dropdown.dart';

import 'package:rensi_iptv/screens/diagnostics/diagnostics_settings_entry.dart';
import 'package:rensi_iptv/screens/downloads/download_settings.dart';
import 'package:rensi_iptv/screens/help/help_screen.dart';
import 'package:rensi_iptv/screens/settings/opensubtitles_key_card.dart';
import 'package:rensi_iptv/update/update_settings_entry.dart';

import 'settings_category.dart';
import 'settings_category.dart' as trakt;
import 'settings_category.dart' as drive;
import 'settings_category.dart' as mando;
import 'settings_category.dart' as casting;
import 'settings_category.dart' as decoder;
import 'settings_entry.dart';

/// Preferencias ya declaradas (con su fila, sus textos y su sitio en la copia)
/// que todavía nadie lee, o que aún no toca ofrecer: enseñarlas sería ofrecer un interruptor que no hace
/// nada. Quien conecte una borra su nombre de aquí y la fila aparece.
const awaitingConsumer = <String>{
  'show_remote_hints', // se cambia en la pantalla de Ayuda, que la aplica
  'external_player_default', // al abrir un vídeo → ExternalPlayerService
  'user_agent_global', // resolveUserAgent() en reproductor y descargas
  'launch_on_boot', // parte nativa: receptor de BOOT_COMPLETED
  // «Detalles con alma»: las claves existen y viajan en la copia, pero una fila
  // no se enseña hasta que haya algo detrás. Quitar su línea es lo único que
  // hace falta para que aparezca (y regenerar docs/SETTINGS-INVENTORY.md).
  // Las tres se enseñan ya: `alma_detalles` (relojes, fichas, Inicio, «Tu
  // año»), `alma_huevos` (sorpresas de la ficha y de «Tu año») y `alma_juegos`
  // (la sala de atrás, con «A oscuras»).
  'companion_control', // «Conectar el móvil»: la fila la pone la cara app
  'companion_web', // la página del navegador: la fila la pone la cara web
};

/// La clave la aporta otra rama, y ya hay quien la lea.
bool _declared(String name) =>
    PrefsRegistry.find(name) != null && !awaitingConsumer.contains(name);

/// La fila de un interruptor de «Detalles con alma». Al cambiarlo se refresca
/// lo que leen las pantallas (`AlmaSwitches.now`); si no se pudo guardar, se
/// avisa y no se refresca nada.
SettingsEntry almaEntry(PrefKey<Object> key) => prefEntry(
      key.name,
      key.setting!,
      group: (loc) => loc.alma_group,
      onChanged: (context, store, value) async {
        final message = context.loc.aju_bad_value;
        if (await store.write(key.name, value)) {
          await AlmaSwitches.read();
        } else if (context.mounted) {
          RensiToast.show(context, message, isError: true);
        }
      },
    );

final externalEntries = <SettingsEntry>[
  // «Detalles con alma»: los interruptores con fila, en su grupo.
  for (final key in almaPrefs.keys)
    if (key.setting != null && _declared(key.name)) almaEntry(key),
  // «Tu año»: se abre desde aquí y no existe hasta que se abre. Obedece a
  // «Detalles sobre lo que ves» (habla del historial).
  ActionEntry(
    id: 'alma_tu_anio',
    category: SettingsCategory.appearance,
    order: 89,
    title: (loc) => loc.anio_title,
    help: (loc) => loc.anio_local,
    group: (loc) => loc.alma_group,
    opens: true,
    visibleWhen: (s) =>
        s.value(almaDetalles.name, almaDetalles.defaultValue) == true,
    onPressed: (context, _) => abrirTuAnio(context),
  ),
  CardEntry(
    id: 'trakt',
    category: trakt.SettingsCategory.accounts,
    order: 10,
    title: (_) => 'Trakt',
    builder: (_, __) => const TraktSettingsCard(),
  ),
  CardEntry(
    id: 'opensubtitles_key',
    category: SettingsCategory.accounts,
    order: 95,
    title: (loc) => loc.rep_os_title,
    help: (loc) => loc.rep_os_hint,
    builder: (_, __) => const OpenSubtitlesKeyCard(),
  ),
  CardEntry(
    id: 'google_drive',
    category: drive.SettingsCategory.accounts,
    order: 20,
    title: (_) => 'Google Drive',
    builder: (_, __) => const DriveSettingsCard(),
  ),
  // El asistente está apagado hasta que se pone la clave (en la tarjeta de
  // debajo): guardarla lo enciende. Esta fila dice cómo está y lo apaga o lo
  // vuelve a encender después; sin clave no enciende nada y lo dice.
  ToggleEntry(
    id: assistantOn.name,
    category: SettingsCategory.accounts,
    order: 29,
    title: (loc) => loc.asi_switch_title,
    help: (loc) => loc.asi_switch_help,
    value: (_) => AssistantSettings.instance.on.value,
    onChanged: (context, store, value) async {
      final needsKey = context.loc.asi_switch_needs_key;
      final done = await AssistantSettings.instance.setOn(value);
      if (!done && context.mounted) {
        RensiToast.show(context, needsKey, isError: true);
      }
      store.refresh();
    },
  ),
  CardEntry(
    id: 'assistant',
    category: SettingsCategory.accounts,
    order: 30,
    title: (loc) => loc.asi_title,
    help: (loc) => loc.asi_settings_hint,
    // Siempre a la vista: es donde se pone la clave. Al guardarla o quitarla
    // el interruptor de encima se mueve solo.
    builder: (_, store) => AssistantSettingsCard(onPower: store.refresh),
  ),
  CardEntry(
    id: 'grupos',
    category: SettingsCategory.accounts,
    order: 30,
    title: (loc) => loc.grupos_title,
    builder: (_, __) => const GroupSettingsCard(),
  ),
  CardEntry(
    id: 'remote',
    category: mando.SettingsCategory.remote,
    title: (loc) => loc.aju_cat_remote,
    audience: SettingAudience.tvOnly,
    builder: (_, __) => const RemoteSettingsCard(),
  ),
  CardEntry(
    id: 'casting',
    category: casting.SettingsCategory.casting,
    order: 10,
    title: (loc) => loc.aju_cat_casting,
    builder: (_, __) => const CastSettingsSection(),
  ),
  // Las unidades se conocen al preguntar al aparato, no por el registro.
  CardEntry(
    id: 'dl_location',
    category: SettingsCategory.downloads,
    order: 15,
    title: (loc) => loc.des_location,
    builder: (_, __) => const DownloadLocationRow(),
  ),
  // Sustituye a la fila propia: dice en qué modo resuelve «Automático» aquí.
  CardEntry(
    id: 'video_decoder_mode',
    category: decoder.SettingsCategory.playback,
    order: 10,
    title: (loc) => loc.video_decoding_label,
    help: (loc) => loc.video_decoding_description,
    builder: (_, store) => VideoDecoderDropdown(
      value: store.value('video_decoder_mode', 'auto') as String,
      onChanged: (v) {
        if (v != null) store.write('video_decoder_mode', v);
      },
    ),
  ),

  for (final (id, order, title, row) in <(
    String,
    int,
    String Function(AppLocalizations),
    Widget
  )>[
    ('updates', 70, (loc) => loc.dia_update_title, const UpdateSettingsEntry()),
    ('diagnostics', 81, (loc) => loc.dia_title,
      const DiagnosticsSettingsEntry()),
    ('help', 5, (loc) => loc.dia_help_title, const HelpSettingsEntry()),
  ])
    CardEntry(
      id: id,
      category: SettingsCategory.advanced,
      order: order,
      title: title,
      builder: (_, __) => row,
    ),

  prefEntry(
    'update_check',
    SettingDescriptor<String>.choice(
      section: SettingSection.advanced,
      title: (loc) => loc.dia_up_every,
      subtitle: (loc) => loc.dia_up_every_help,
      order: 71,
      options: [
        SettingOption('daily', (loc) => loc.dia_up_daily),
        SettingOption('weekly', (loc) => loc.dia_up_weekly),
        SettingOption('never', (loc) => loc.dia_up_never),
      ],
    ),
  ),
  ToggleEntry(
    id: 'update_channel',
    category: SettingsCategory.advanced,
    order: 72,
    title: (loc) => loc.dia_up_beta,
    help: (loc) => loc.dia_up_beta_help,
    // La app de pruebas nace en el canal beta y guarda el suyo aparte.
    value: (s) => s.isQa
        ? s.value('update_channel', 'beta') != 'stable'
        : s.value('update_channel', 'stable') == 'beta',
    onChanged: (_, s, on) async {
      await UserPreferences.setUpdateChannel(on ? 'beta' : 'stable',
          isQa: s.isQa);
      s.refresh();
    },
  ),

  // Salida de vídeo: dice qué resuelve «Automática» aquí y ofrece reiniciar.
  CardEntry(
    id: 'video_surface',
    category: SettingsCategory.playback,
    order: 12,
    title: (loc) => loc.aju_surface,
    audience: SettingAudience.tvOnly,
    help: (loc) => loc.son_surface_description,
    builder: (_, store) => VideoSurfaceSettingTile(
      value: store.value('video_surface', 'auto') as String,
      onChanged: (v) => store.write('video_surface', v),
    ),
  ),

  // Controles del reproductor (feat/reproductor-mando).
  if (_declared('player_menu_duration'))
    prefEntry(
      'player_menu_duration',
      SettingDescriptor<String>.choice(
        section: SettingSection.playback,
        title: (loc) => loc.aju_menu_duration,
        subtitle: (loc) => loc.aju_menu_duration_help,
        order: 50,
        options: [
          SettingOption('short', (loc) => loc.aju_menu_short),
          SettingOption('normal', (loc) => loc.normal),
          SettingOption('long', (loc) => loc.aju_menu_long),
          SettingOption('never', (loc) => loc.aju_menu_never),
        ],
      ),
      fallback: 'normal',
    ),
  if (_declared('autoplay_next'))
    prefEntry(
      'autoplay_next',
      SettingDescriptor.toggle(
        section: SettingSection.playback,
        title: (loc) => loc.aju_autoplay_next,
        subtitle: (loc) => loc.aju_autoplay_next_help,
        order: 60,
      ),
      fallback: true,
      group: (loc) => loc.series_plural,
    ),
  if (_declared('next_episode_card_s'))
    prefEntry(
      'next_episode_card_s',
      SettingDescriptor<int>.choice(
        section: SettingSection.playback,
        title: (loc) => loc.aju_next_card,
        subtitle: (loc) => loc.aju_next_card_help,
        order: 61,
        options: [
          SettingOption(0, (loc) => loc.aju_never),
          for (final s in const [10, 20, 30, 45, 60, 90])
            SettingOption(s, (loc) => loc.aju_seconds_before(s)),
        ],
      ),
      fallback: 30,
      group: (loc) => loc.series_plural,
    ),
  if (_declared('still_there_enabled'))
    prefEntry(
      'still_there_enabled',
      SettingDescriptor.toggle(
        section: SettingSection.playback,
        title: (loc) => loc.aju_still_there,
        subtitle: (loc) => loc.aju_still_there_help,
        order: 62,
      ),
      fallback: true,
      group: (loc) => loc.series_plural,
    ),
  if (_declared('zap_invert'))
    prefEntry(
      'zap_invert',
      SettingDescriptor.toggle(
        section: SettingSection.live,
        title: (loc) => loc.aju_zap_invert,
        subtitle: (loc) => loc.aju_zap_invert_help,
        order: 20,
        audience: SettingAudience.tvOnly,
      ),
      fallback: false,
    ),
];
