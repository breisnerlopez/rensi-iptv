import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/utils/subtitle_configuration.dart';

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../settings_actions.dart';
import '../settings_store.dart';
import 'cinema_section.dart';

const _section = SettingSection.audioSubtitles;

final List<SettingOption<String>> _languages = [
  SettingOption('spa', (loc) => loc.aju_lang_spa),
  SettingOption('eng', (loc) => loc.aju_lang_eng),
  SettingOption('por', (loc) => loc.aju_lang_por),
  SettingOption('fra', (loc) => loc.aju_lang_fra),
  SettingOption('ita', (loc) => loc.aju_lang_ita),
  SettingOption('deu', (loc) => loc.aju_lang_deu),
];

final List<SettingOption<int>> _textColors = [
  SettingOption(0xffffffff, (loc) => loc.aju_color_white),
  SettingOption(0xffffeb3b, (loc) => loc.aju_color_yellow),
  SettingOption(0xffff9800, (loc) => loc.aju_color_orange),
  SettingOption(0xfff44336, (loc) => loc.aju_color_red),
  SettingOption(0xff4caf50, (loc) => loc.aju_color_green),
  SettingOption(0xff2196f3, (loc) => loc.aju_color_blue),
  SettingOption(0xff9c27b0, (loc) => loc.aju_color_purple),
  SettingOption(0xff000000, (loc) => loc.aju_color_black),
];

final List<SettingOption<int>> _backgrounds = [
  SettingOption(0x00000000, (loc) => loc.aju_background_none),
  for (final (alpha, percent) in const [
    (0x40, 25),
    (0x80, 50),
    (0xaa, 67),
    (0xff, 100),
  ])
    SettingOption(alpha << 24, (loc) => loc.aju_background_black(percent)),
  SettingOption(0xffffffff, (loc) => loc.aju_color_white),
];

/// Lo que vuelve a su valor de fábrica con «Restablecer».
const subtitleStyleKeys = [
  'subtitle_font_size',
  'subtitle_height',
  'subtitle_letter_spacing',
  'subtitle_word_spacing',
  'subtitle_padding',
  'subtitle_text_color',
  'subtitle_background_color',
  'subtitle_font_weight',
  'subtitle_text_align',
  'subtitle_outline',
  'subtitle_position',
];

SettingsEntry _slider(String name, SettingText title, int order, double min,
        double max, double step) =>
    prefEntry(
      name,
      SettingDescriptor<double>.slider(
        section: _section,
        title: title,
        subtitle: (loc) => loc.aju_stepper_help,
        order: order,
        min: min,
        max: max,
        step: step,
      ),
      group: (loc) => loc.aju_group_style,
    );

final subtitleEntries = <SettingsEntry>[
  prefEntry(
    'audio_track',
    SettingDescriptor<String>.choice(
      section: _section,
      title: (loc) => loc.preferred_audio,
      subtitle: (loc) => loc.aju_audio_help,
      order: 10,
      options: [
        SettingOption('auto', (loc) => loc.video_decoding_auto),
        ..._languages,
      ],
    ),
  ),
  prefEntry(
    'subtitle_track',
    SettingDescriptor<String>.choice(
      section: _section,
      title: (loc) => loc.preferred_subtitles,
      subtitle: (loc) => loc.aju_subtitles_help,
      order: 20,
      options: [
        SettingOption('auto', (loc) => loc.video_decoding_auto),
        SettingOption('off', (loc) => loc.aju_subtitles_off),
        ..._languages,
      ],
    ),
  ),
  prefEntry(
    'subtitle_track_second',
    SettingDescriptor<String>.choice(
      section: _section,
      title: (loc) => loc.cin_second_language,
      subtitle: (loc) => loc.cin_second_language_help,
      order: 21,
      options: [
        SettingOption('none', (loc) => loc.cin_none),
        ..._languages,
      ],
    ),
    enabledWhen: (s) =>
        !const {'auto', 'off', 'null'}.contains(s.value('subtitle_track', 'auto')),
  ),
  prefEntry(
    'subtitle_forced',
    SettingDescriptor.toggle(
      section: _section,
      title: (loc) => loc.cin_forced,
      subtitle: (loc) => loc.cin_forced_help,
      order: 22,
    ),
    enabledWhen: (s) => s.value('subtitle_track', 'auto') != 'off',
  ),
  subtitlePresetEntry(subtitleStyleKeys),
  CardEntry(
    id: 'subtitle_preview',
    category: SettingsCategory.audioSubtitles,
    order: 30,
    title: (loc) => loc.preview,
    pinned: true,
    builder: (_, store) => SubtitlePreview(store: store),
  ),
  _slider('subtitle_font_size', (loc) => loc.font_size, 40, 24, 96, 4),
  prefEntry(
    'subtitle_text_color',
    SettingDescriptor<int>.choice(
      section: _section,
      title: (loc) => loc.text_color,
      subtitle: (loc) => loc.aju_text_color_help,
      order: 41,
      options: _textColors,
    ),
    group: (loc) => loc.aju_group_style,
    swatch: (v) => Color(v as int),
  ),
  prefEntry(
    'subtitle_background_color',
    SettingDescriptor<int>.choice(
      section: _section,
      title: (loc) => loc.background_color,
      order: 42,
      options: _backgrounds,
    ),
    group: (loc) => loc.aju_group_style,
    swatch: (v) => Color(v as int),
  ),
  prefEntry(
    'subtitle_outline',
    SettingDescriptor<int>.choice(
      section: _section,
      title: (loc) => loc.cin_subs_outline,
      subtitle: (loc) => loc.cin_subs_outline_help,
      order: 42,
      options: [
        SettingOption(0, (loc) => loc.cin_outline_none),
        SettingOption(1, (loc) => loc.cin_outline_thin),
        SettingOption(2, (loc) => loc.cin_outline_thick),
      ],
    ),
    group: (loc) => loc.aju_group_style,
  ),
  prefEntry(
    'subtitle_position',
    SettingDescriptor<int>.slider(
      section: _section,
      title: (loc) => loc.cin_subs_position,
      subtitle: (loc) => loc.aju_stepper_help,
      order: 42,
      min: 0,
      max: 40,
      step: 5,
    ),
    group: (loc) => loc.aju_group_style,
    format: (_, v) => '${v.round()} %',
  ),
  prefEntry(
    'subtitle_font_weight',
    SettingDescriptor<int>.choice(
      section: _section,
      title: (loc) => loc.font_weight,
      order: 43,
      options: [
        SettingOption(FontWeight.w300.index, (loc) => loc.thin),
        SettingOption(FontWeight.normal.index, (loc) => loc.normal),
        SettingOption(FontWeight.w500.index, (loc) => loc.medium),
        SettingOption(FontWeight.bold.index, (loc) => loc.bold),
        SettingOption(FontWeight.w900.index, (loc) => loc.extreme_bold),
      ],
    ),
    group: (loc) => loc.aju_group_style,
  ),
  prefEntry(
    'subtitle_text_align',
    SettingDescriptor<int>.choice(
      section: _section,
      title: (loc) => loc.text_align,
      order: 44,
      options: [
        SettingOption(TextAlign.left.index, (loc) => loc.left),
        SettingOption(TextAlign.center.index, (loc) => loc.center),
        SettingOption(TextAlign.right.index, (loc) => loc.right),
        SettingOption(TextAlign.justify.index, (loc) => loc.justify),
      ],
    ),
    group: (loc) => loc.aju_group_style,
  ),
  _slider('subtitle_padding', (loc) => loc.aju_subtitle_margin, 45, 8, 48, 4),
  _slider('subtitle_height', (loc) => loc.font_height, 46, 1, 2.5, 0.1),
  _slider('subtitle_letter_spacing', (loc) => loc.letter_spacing, 47, -2, 5, 0.5),
  _slider('subtitle_word_spacing', (loc) => loc.word_spacing, 48, -2, 10, 1),
  ActionEntry(
    id: 'subtitle_reset',
    category: SettingsCategory.audioSubtitles,
    order: 49,
    title: (loc) => loc.aju_subtitle_reset,
    group: (loc) => loc.aju_group_style,
    onPressed: (context, store) async {
      final loc = context.loc;
      final message = loc.aju_subtitle_reset_done;
      final sure = await confirmDestructive(
        context,
        title: loc.aju_subtitle_reset,
        message: loc.aju_subtitle_reset_body,
        action: loc.aju_subtitle_reset_action,
      );
      if (!sure) return;
      for (final name in subtitleStyleKeys) {
        await store.write(name, PrefsRegistry.find(name)!.defaultValue);
      }
      if (context.mounted) RensiToast.show(context, message);
    },
  ),
];

/// Cómo quedan los subtítulos, sobre un fondo oscuro como el del vídeo.
class SubtitlePreview extends StatelessWidget {
  const SubtitlePreview({super.key, required this.store});

  final SettingsStore store;

  T _of<T>(String name) =>
      store.value(name, PrefsRegistry.find(name)!.defaultValue) as T;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        height: 88,
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.hardEdge,
        padding: EdgeInsets.all(_of<double>('subtitle_padding') / 3) +
            EdgeInsets.only(bottom: 88 * _of<int>('subtitle_position') / 100),
        decoration: BoxDecoration(
          // Como el vídeo: oscuro también con el tema claro.
          color: RensiColors.dark().bg,
          border: Border.all(color: RensiColors.of(context).hairline),
          borderRadius: RensiRadius.controlAll,
        ),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            context.loc.sample_text,
            maxLines: 2,
            textAlign: TextAlign.values[_of<int>('subtitle_text_align')],
            // El reproductor los pinta a pantalla completa; aquí, a escala.
            textScaler: const TextScaler.linear(.4),
            style: TextStyle(
              fontSize: _of<double>('subtitle_font_size'),
              height: _of<double>('subtitle_height'),
              letterSpacing: _of<double>('subtitle_letter_spacing'),
              wordSpacing: _of<double>('subtitle_word_spacing'),
              color: Color(_of<int>('subtitle_text_color')),
              backgroundColor: Color(_of<int>('subtitle_background_color')),
              shadows: subtitleOutline(_of<int>('subtitle_outline'),
                  Color(_of<int>('subtitle_text_color'))),
              fontWeight:
                  FontWeight.values[_of<int>('subtitle_font_weight')],
            ),
          ),
        ),
      );
}
