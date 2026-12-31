import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_store.dart';

const _audio = SettingSection.audioSubtitles;
const _playback = SettingSection.playback;

/// «Paso directo» solo se ofrece si puede sonar: hace falta que el equipo acepte
/// Dolby o DTS y que el motor sepa mandarlos.
bool get canOfferPassthrough {
  final out = CinemaDevice.output.value;
  return out.iec61937 &&
      out.codecs.isNotEmpty &&
      EngineFeatures.current.passthrough;
}

String outputName(AppLocalizations loc, AudioOutput o) => switch (o.kind) {
      'arc' => loc.cin_out_arc,
      'hdmi' => loc.cin_out_hdmi,
      'optico' => loc.cin_out_optical,
      'usb' => o.name.isEmpty ? 'USB' : o.name,
      'auriculares' => loc.cin_out_headphones,
      'bluetooth' => o.name.isEmpty ? 'Bluetooth' : o.name,
      _ => loc.cin_out_speakers,
    };

/// Envolvente: las opciones y la segunda línea dependen del equipo conectado.
class _SurroundEntry extends ChoiceEntry<Object> {
  _SurroundEntry()
      : super(
          id: audioPassthroughPref.name,
          category: SettingsCategory.audioSubtitles,
          order: 11,
          title: (loc) => loc.cin_surround,
          help: (loc) => loc.cin_surround_help,
          subtitle: (loc, _) {
            final out = CinemaDevice.output.value;
            final what = !out.isMultichannel
                ? loc.rep_stereo
                : out.maxChannels >= 8
                    ? '7.1'
                    : '5.1';
            return loc.cin_output_now(outputName(loc, out), what);
          },
          options: const [],
          value: (s) => s.read(audioPassthroughPref),
          onChanged: (_, store, v) async {
            await store.write(audioPassthroughPref.name, v);
            // Elegir otra vez es pedir que se vuelva a intentar.
            await audioSurroundFailedPref.remove();
          },
        );

  @override
  List<SettingOption<Object>> get options => [
        SettingOption('auto', (loc) => loc.video_decoding_auto),
        SettingOption('stereo', (loc) => loc.rep_stereo),
        // Una copia restaurada puede traerlo elegido: se ve, para poder quitarlo.
        if (canOfferPassthrough || _chosen) _direct,
      ];

  static final _direct =
      SettingOption<Object>('passthrough', (loc) => loc.cin_passthrough);
  bool _chosen = false;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) {
    _chosen = value(store) == 'passthrough';
    return super.build(context, store, host);
  }
}

bool _screenChangesRate(SettingsStore _) =>
    ResponsiveHelper.isTelevisionDevice &&
    CinemaDevice.screen.value.canChangeRate;

final cinemaEntries = <SettingsEntry>[
  _SurroundEntry(),
  prefEntry(
    audioNightPref.name,
    SettingDescriptor.toggle(
      section: _audio,
      title: (loc) => loc.cin_night,
      subtitle: (loc) => loc.cin_night_help,
      order: 12,
    ),
  ),
  prefEntry(
    audioDialoguePref.name,
    SettingDescriptor<int>.choice(
      section: _audio,
      title: (loc) => loc.cin_dialogue,
      subtitle: (loc) => loc.cin_dialogue_help,
      order: 13,
      options: [
        SettingOption(0, (loc) => loc.rep_off),
        SettingOption(1, (loc) => loc.cin_medium),
        SettingOption(2, (loc) => loc.cin_high),
      ],
    ),
  ),
  StepperEntry(
    id: 'audio_delay_ms',
    category: SettingsCategory.audioSubtitles,
    order: 14,
    title: (loc) => loc.cin_delay,
    help: (loc) => loc.cin_delay_help,
    min: -5000,
    max: 5000,
    step: 50,
    value: (s) =>
        s.read(audioDelayPref.of(CinemaDevice.output.value.id)).toDouble(),
    format: (_, v) => '${v > 0 ? '+' : ''}${v.round()} ms',
    onChanged: (_, s, v) => s.write(
        audioDelayPref.of(CinemaDevice.output.value.id).name, v.round()),
  ),
  prefEntry(
    afrModePref.name,
    SettingDescriptor<String>.choice(
      section: _playback,
      title: (loc) => loc.cin_afr,
      subtitle: (loc) => loc.cin_afr_help,
      order: 14,
      options: [
        SettingOption('off', (loc) => loc.rep_off),
        SettingOption('seamless', (loc) => loc.cin_afr_seamless),
        SettingOption('always', (loc) => loc.cin_afr_always),
      ],
    ),
    visibleWhen: _screenChangesRate,
  ),
  prefEntry(
    afrScopePref.name,
    SettingDescriptor<String>.choice(
      section: _playback,
      title: (loc) => loc.cin_afr_scope,
      order: 15,
      options: [
        SettingOption('all', (loc) => loc.cin_scope_all),
        SettingOption('vod', (loc) => loc.cin_scope_vod),
        SettingOption('live', (loc) => loc.cin_scope_live),
      ],
    ),
    visibleWhen: _screenChangesRate,
    enabledWhen: (s) => s.read(afrModePref) != 'off',
  ),
];

/// Aspectos ya hechos, pensados para leerse desde el sofá. Los valores que no se
/// nombran vuelven a los de fábrica.
const Map<String, Map<String, Object>> subtitlePresets = {
  'classic': {},
  'cinema': {
    'subtitle_font_size': 52.0,
    'subtitle_background_color': 0x00000000,
    'subtitle_font_weight': 6,
    'subtitle_outline': 2,
    'subtitle_position': 5,
  },
  'boxed': {
    'subtitle_font_size': 48.0,
    'subtitle_font_weight': 4,
    'subtitle_position': 5,
  },
  'yellow': {
    'subtitle_font_size': 52.0,
    'subtitle_text_color': 0xffffeb3b,
    'subtitle_background_color': 0x00000000,
    'subtitle_font_weight': 6,
    'subtitle_outline': 2,
    'subtitle_position': 5,
  },
};

ChoiceEntry<String> subtitlePresetEntry(List<String> styleKeys) {
  Object original(String key) => PrefsRegistry.find(key)!.defaultValue;
  Object wanted(Map<String, Object> preset, String key) =>
      preset[key] ?? original(key);
  return ChoiceEntry<String>(
    id: 'subtitle_preset',
    category: SettingsCategory.audioSubtitles,
    order: 31,
    title: (loc) => loc.cin_preset,
    help: (loc) => loc.cin_preset_help,
    group: (loc) => loc.aju_group_style,
    options: [
      SettingOption('classic', (loc) => loc.cin_preset_classic),
      SettingOption('cinema', (loc) => loc.cin_preset_cinema),
      SettingOption('boxed', (loc) => loc.cin_preset_boxed),
      SettingOption('yellow', (loc) => loc.cin_preset_yellow),
      SettingOption('custom', (loc) => loc.cin_preset_custom),
    ],
    value: (s) =>
        subtitlePresets.entries
            .where((e) => styleKeys.every(
                (k) => s.value(k, original(k)) == wanted(e.value, k)))
            .firstOrNull
            ?.key ??
        'custom',
    onChanged: (context, s, v) async {
      final preset = subtitlePresets[v];
      if (preset == null) return;
      final done = context.loc.cin_preset_done;
      for (final k in styleKeys) {
        await s.write(k, wanted(preset, k));
      }
      if (context.mounted) RensiToast.show(context, done);
    },
  );
}
