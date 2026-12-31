import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/services/pip_service.dart';

import '../registry/settings_entry.dart';

const _playback = SettingSection.playback;
const _touch = SettingAudience.touchOnly;

String speedLabel(double s) => s == s.roundToDouble() ? '${s.round()}×' : '$s×';

final playbackEntries = <SettingsEntry>[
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
