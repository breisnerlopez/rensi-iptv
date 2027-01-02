import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

typedef SettingText = String Function(AppLocalizations loc);

/// Sección de Ajustes en la que se pinta un ajuste.
enum SettingSection {
  appearance,
  playback,
  audioSubtitles,
  catalog,
  live,
  remote,
  sources,
  parental,
  accounts,
  casting,
  downloads,
  backup,
  advanced,
}

enum SettingKind { toggle, choice, slider, text }

/// Dónde tiene sentido ofrecer el ajuste.
enum SettingAudience { everywhere, tvOnly, touchOnly }

/// Un valor elegible de un ajuste de tipo [SettingKind.choice].
class SettingOption<T extends Object> {
  const SettingOption(this.value, this.label);
  final T value;
  final SettingText label;
}

/// Cómo se muestra en Ajustes una clave de preferencias. Solo describe: quien
/// pinta es la pantalla de Ajustes, que recorre `PrefsRegistry.settings`. Así
/// un flujo ofrece un ajuste nuevo sin editar esa pantalla.
class SettingDescriptor<T extends Object> {
  const SettingDescriptor.toggle({
    required this.section,
    required this.title,
    this.subtitle,
    this.icon,
    this.order = 100,
    this.audience = SettingAudience.everywhere,
  })  : kind = SettingKind.toggle,
        changes = null,
        options = const [],
        min = null,
        max = null,
        step = null;

  const SettingDescriptor.choice({
    required this.section,
    required this.title,
    required this.options,
    this.subtitle,
    this.icon,
    this.order = 100,
    this.audience = SettingAudience.everywhere,
    this.changes,
  })  : kind = SettingKind.choice,
        min = null,
        max = null,
        step = null;

  const SettingDescriptor.slider({
    required this.section,
    required this.title,
    required double this.min,
    required double this.max,
    required double this.step,
    this.subtitle,
    this.icon,
    this.order = 100,
    this.audience = SettingAudience.everywhere,
  })  : kind = SettingKind.slider,
        changes = null,
        options = const [];

  const SettingDescriptor.text({
    required this.section,
    required this.title,
    this.subtitle,
    this.icon,
    this.order = 100,
    this.audience = SettingAudience.everywhere,
  })  : kind = SettingKind.text,
        changes = null,
        options = const [],
        min = null,
        max = null,
        step = null;

  final SettingSection section;
  final SettingKind kind;
  final SettingText title;
  final SettingText? subtitle;
  final IconData? icon;
  final List<SettingOption<T>> options;
  final double? min;
  final double? max;
  final double? step;

  /// Posición dentro de la sección, de menor a mayor.
  final int order;
  final SettingAudience audience;

  /// Los textos de las opciones (o la ayuda) cuentan algo que cambia solo:
  /// cuando avisa, la fila se repinta sin rehacer la lista.
  final Listenable? changes;
}
