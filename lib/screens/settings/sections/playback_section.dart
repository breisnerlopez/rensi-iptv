import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/recordings_screen.dart';
import 'package:rensi_iptv/services/downloads/download_storage.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart'
    show gbLabel, liveShiftMinutes, storeStatusLabel;
import 'package:rensi_iptv/services/pip_service.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_dialogs.dart';
import '../settings_store.dart';

const _playback = SettingSection.playback;
const _touch = SettingAudience.touchOnly;

String speedLabel(double s) => s == s.roundToDouble() ? '${s.round()}×' : '$s×';

/// Dónde se graba: la memoria del aparato o la carpeta de la app en una unidad
/// externa. Las pruebas ponen las suyas.
@visibleForTesting
Future<List<(String path, String? volume, int? free)>> Function()
    recordingTargets = _recordingTargets;

Future<List<(String, String?, int?)>> _recordingTargets() async => [
      for (final v in await DownloadStorage().volumes())
        v.isInternal
            ? ('', null, v.freeBytes)
            : ('${v.directory.parent.path}/recordings', v.id, v.freeBytes),
    ];

String _gb(int? bytes, String locale) =>
    bytes == null ? '?' : gbLabel(bytes, locale);

Future<void> _chooseRecordingFolder(
    BuildContext context, SettingsStore store) async {
  final loc = context.loc;
  final targets = await recordingTargets();
  if (!context.mounted) return;
  final current = '${store.value('rec_location', '')}';
  final chosen = await askSettingChoice<String>(
    context,
    title: loc.ret_rec_location,
    options: [
      for (final (path, volume, free) in targets)
        (
          path,
          // Sin carpeta elegida, las grabaciones van adonde el retroceso
          // (ajuste «Dónde guardar…»).
          volume == null
              ? loc.ret_loc_follow
              : '${loc.ret_loc_external(volume)}'
                  ' · ${loc.ret_free(_gb(free, loc.localeName))}',
        ),
    ],
    current: targets.any((t) => t.$1 == current) ? current : '',
  );
  if (chosen != null) await store.write('rec_location', chosen);
}

final playbackEntries = <SettingsEntry>[
  // Dónde se guardan el retroceso y las grabaciones. La línea de debajo dice
  // dónde se guarda DE VERDAD ahora y por qué (`LiveStore.status`).
  prefEntry(
    'store_place',
    SettingDescriptor<String>.choice(
      section: _playback,
      title: (loc) => loc.alm_title,
      subtitle: (loc) => switch (LiveStore.status.value) {
        null => loc.alm_help,
        final status => '${storeStatusLabel(loc, status)}\n${loc.alm_help}',
      },
      order: 41,
      options: [
        SettingOption('auto', (loc) => loc.alm_auto),
        SettingOption('internal', (loc) => loc.alm_internal),
        SettingOption('usb', (loc) => loc.alm_usb),
      ],
    ),
    onChanged: (context, store, v) async {
      await store.write('store_place', v);
      // Vuelve a mirar qué hay montado (y mide el USB si no se había medido)
      // para que la línea cuente lo que pasará en el siguiente canal.
      await LiveShiftSession.refresh(
        minutes: await liveShiftMinutes(),
        pref: StorePref.parse('$v'),
      );
      store.refresh();
    },
  ),
  ActionEntry(
    id: 'recordings',
    // Sin un motor que sepa grabar no hay nada que enseñar.
    visibleWhen: (_) => DvrService.instance.engineCanRecord,
    category: SettingsCategory.of(_playback),
    order: 42,
    title: (loc) => loc.ret_recordings,
    help: (loc) => loc.ret_recordings_help,
    opens: true,
    onPressed: (context, _) =>
        pushSettingsPage<void>(context, const RecordingsScreen()),
  ),
  ActionEntry(
    id: 'rec_location',
    // Sin un motor que sepa grabar no hay nada que enseñar.
    visibleWhen: (_) => DvrService.instance.engineCanRecord,
    category: SettingsCategory.of(_playback),
    order: 43,
    title: (loc) => loc.ret_rec_location,
    help: (loc) => loc.ret_rec_location_help,
    value: (loc, s) =>
        s.value('rec_location', '') == '' ? loc.ret_loc_follow : null,
    subtitle: (loc, s) {
      final path = '${s.value('rec_location', '')}';
      return path == '' ? null : path;
    },
    onPressed: _chooseRecordingFolder,
  ),
  prefEntry(
    'video_decoder_mode',
    SettingDescriptor<String>.choice(
      section: _playback,
      title: (loc) => loc.video_decoding_label,
      subtitle: (loc) => loc.video_decoding_description,
      order: 10,
      options: [
        SettingOption('auto', (loc) => loc.video_decoding_auto),
        SettingOption('hw_direct', (loc) => loc.video_decoding_hw),
        SettingOption('software', (loc) => loc.video_decoding_software),
      ],
    ),
    onChanged: (context, store, v) async {
      final message = context.loc.decoder_applies_next_video;
      await store.write('video_decoder_mode', v);
      if (context.mounted) RensiToast.show(context, message);
    },
  ),
  prefEntry(
    'playback_speed',
    SettingDescriptor<double>.choice(
      section: _playback,
      title: (loc) => loc.speed,
      subtitle: (loc) => loc.aju_speed_help,
      order: 30,
      options: [
        for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
          SettingOption(s, (_) => speedLabel(s)),
      ],
    ),
  ),
  prefEntry(
    'video_fit',
    SettingDescriptor<String>.choice(
      section: _playback,
      title: (loc) => loc.aju_video_fit,
      subtitle: (loc) => loc.aju_video_fit_help,
      order: 32,
      options: [
        SettingOption('contain', (loc) => loc.aju_fit_contain),
        SettingOption('cover', (loc) => loc.aju_fit_cover),
        SettingOption('fill', (loc) => loc.aju_fit_fill),
      ],
    ),
  ),
  // En TV, INICIO pausa: seguir sonando detrás del lanzador no es una opción.
  prefEntry(
    'background_play',
    SettingDescriptor.toggle(
      section: _playback,
      title: (loc) => loc.aju_background,
      subtitle: (loc) => loc.continue_on_background_description,
      order: 40,
      audience: _touch,
    ),
  ),
  prefEntry(
    'auto_pip_on_home',
    SettingDescriptor.toggle(
      section: _playback,
      title: (loc) => loc.auto_pip_on_home,
      subtitle: (loc) => loc.auto_pip_on_home_description,
      order: 41,
      audience: _touch,
    ),
    visibleWhen: (s) => s.pipSupported,
    onChanged: (context, store, v) async {
      await store.write('auto_pip_on_home', v);
      await PipService.instance.setAutoEnter(v as bool);
    },
  ),
  for (final (i, (name, title, help)) in <(String, SettingText, SettingText)>[
    (
      'brightness_gesture',
      (loc) => loc.brightness_gesture,
      (loc) => loc.brightness_gesture_description,
    ),
    (
      'volume_gesture',
      (loc) => loc.volume_gesture,
      (loc) => loc.volume_gesture_description,
    ),
    (
      'seek_gesture',
      (loc) => loc.seek_gesture,
      (loc) => loc.seek_gesture_description,
    ),
    (
      'speed_up_on_long_press',
      (loc) => loc.speed_up_on_long_press,
      (loc) => loc.speed_up_on_long_press_description,
    ),
    (
      'seek_on_double_tap',
      (loc) => loc.aju_double_tap, // el de base no cabe a 360 dp
      (loc) => loc.seek_on_double_tap_description,
    ),
  ].indexed)
    prefEntry(
      name,
      SettingDescriptor.toggle(
        section: _playback,
        title: title,
        subtitle: help,
        order: 90 + i,
        audience: _touch,
      ),
      group: (loc) => loc.aju_group_gestures,
    ),
];
