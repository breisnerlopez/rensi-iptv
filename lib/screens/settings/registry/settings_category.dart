import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';

/// Secciones de Ajustes, en el orden del índice. Una sección sin nada que
/// enseñar en este aparato no aparece.
enum SettingsCategory {
  sources(RensiIcons.source),
  accounts(RensiIcons.person),
  playback(RensiIcons.play),
  audioSubtitles(RensiIcons.subtitles),
  live(RensiIcons.guide),
  appearance(RensiIcons.palette),
  tvHome(RensiIcons.home),
  parental(RensiIcons.lock),
  remote(RensiIcons.remote),
  casting(RensiIcons.cast),
  downloads(RensiIcons.download),
  backup(RensiIcons.backup),
  advanced(RensiIcons.info);

  const SettingsCategory(this.icon);

  final IconData icon;

  String title(AppLocalizations loc) => switch (this) {
        sources => loc.aju_cat_sources,
        accounts => loc.aju_cat_accounts,
        playback => loc.aju_cat_playback,
        audioSubtitles => loc.aju_cat_audio_subtitles,
        live => loc.aju_cat_live,
        appearance => loc.appearance,
        tvHome => loc.aju_cat_tv_home,
        parental => loc.parental_control,
        remote => loc.aju_cat_remote,
        casting => loc.aju_cat_casting,
        downloads => loc.downloads_title,
        backup => loc.aju_cat_backup,
        advanced => loc.aju_cat_advanced,
      };

  /// La sección que corresponde a la de un `PrefKey` con `setting:`.
  static SettingsCategory of(SettingSection section) => switch (section) {
        SettingSection.appearance || SettingSection.catalog => appearance,
        SettingSection.playback => playback,
        SettingSection.audioSubtitles => audioSubtitles,
        SettingSection.live => live,
        SettingSection.remote => remote,
        SettingSection.sources => sources,
        SettingSection.parental => parental,
        SettingSection.accounts => accounts,
        SettingSection.casting => casting,
        SettingSection.downloads => downloads,
        SettingSection.backup => backup,
        SettingSection.advanced => advanced,
      };

  static SettingsCategory byName(String name) =>
      values.asNameMap()[name] ?? sources;
}
