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
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';

import 'package:rensi_iptv/screens/settings/trakt_settings_card.dart';
// @drive import 'package:rensi_iptv/screens/settings/drive_settings_card.dart';
// @mando import 'package:rensi_iptv/screens/settings/remote_settings_card.dart';
// @casting import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';
// @casting import 'package:rensi_iptv/redesign/rensi_settings.dart';
// @decoder import 'package:rensi_iptv/redesign/rensi_settings.dart' as deco;
// @decoder import 'package:rensi_iptv/widgets/video_decoder_dropdown.dart';

import 'settings_category.dart' as trakt;
// @drive import 'settings_category.dart' as drive;
// @mando import 'settings_category.dart' as mando;
// @casting import 'settings_category.dart' as casting;
// @decoder import 'settings_category.dart' as decoder;
import 'settings_entry.dart';

/// Preferencias ya declaradas (con su fila, sus textos y su sitio en la copia)
/// que todavía nadie lee: enseñarlas sería ofrecer un interruptor que no hace
/// nada. Quien conecte una borra su nombre de aquí y la fila aparece.
const awaitingConsumer = <String>{
  'start_section', // armazón: sección inicial de HomeShell
  'home_context_strip', // Inicio de TV: franja del título enfocado
  'show_remote_hints', // línea de ayuda del mando
  'external_player_default', // al abrir un vídeo → ExternalPlayerService
  'sources_refresh_h', // Duration de `_staleAfter` en la pantalla de inicio
  'user_agent_global', // resolveUserAgent() en reproductor y descargas
  'launch_on_boot', // parte nativa: receptor de BOOT_COMPLETED
  'player_menu_duration', // espera @controles
  'autoplay_next', // espera @controles
  'next_episode_card_s', // espera @controles
  'still_there_enabled', // espera @controles
  'zap_invert', // espera @controles
};

/// La clave la aporta otra rama, y ya hay quien la lea.
bool _declared(String name) =>
    PrefsRegistry.find(name) != null && !awaitingConsumer.contains(name);

final externalEntries = <SettingsEntry>[
  CardEntry(
    id: 'trakt',
    category: trakt.SettingsCategory.accounts,
    order: 10,
    title: (_) => 'Trakt',
    builder: (_, __) => const TraktSettingsCard(),
  ),
  // @drive CardEntry(
  // @drive   id: 'google_drive',
  // @drive   category: drive.SettingsCategory.accounts,
  // @drive   order: 20,
  // @drive   title: (_) => 'Google Drive',
  // @drive   builder: (_, __) => const DriveSettingsCard(),
  // @drive ),
  // @mando CardEntry(
  // @mando   id: 'remote',
  // @mando   category: mando.SettingsCategory.remote,
  // @mando   title: (loc) => loc.aju_cat_remote,
  // @mando   audience: SettingAudience.tvOnly,
  // @mando   builder: (_, __) => const RemoteSettingsCard(),
  // @mando ),
  // @casting CardEntry(
  // @casting   id: 'casting',
  // @casting   category: casting.SettingsCategory.casting,
  // @casting   order: 10,
  // @casting   title: (loc) => loc.aju_cat_casting,
  // @casting   builder: (_, __) =>
  // @casting       const RensiSettingsCard(child: CastSettingsSection()),
  // @casting ),
  // Sustituye a la fila propia: dice en qué modo resuelve «Automático» aquí.
  // @decoder CardEntry(
  // @decoder   id: 'video_decoder_mode',
  // @decoder   category: decoder.SettingsCategory.playback,
  // @decoder   order: 10,
  // @decoder   title: (loc) => loc.video_decoding_label,
  // @decoder   builder: (_, store) => deco.RensiSettingsCard(
  // @decoder     child: VideoDecoderDropdown(
  // @decoder       value: store.value('video_decoder_mode', 'auto') as String,
  // @decoder       onChanged: (v) {
  // @decoder         if (v != null) store.write('video_decoder_mode', v);
  // @decoder       },
  // @decoder     ),
  // @decoder   ),
  // @decoder ),

  // Salida de vídeo (sonda/plano-video).
  if (_declared('video_surface'))
    prefEntry(
      'video_surface',
      SettingDescriptor<String>.choice(
        section: SettingSection.playback,
        title: (loc) => loc.aju_surface,
        subtitle: (loc) => loc.aju_surface_help,
        order: 12,
        audience: SettingAudience.tvOnly,
        options: [
          SettingOption('auto', (loc) => loc.video_decoding_auto),
          SettingOption('plano', (loc) => loc.aju_surface_plane),
          SettingOption('textura', (loc) => loc.aju_surface_texture),
        ],
      ),
      fallback: 'auto',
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
