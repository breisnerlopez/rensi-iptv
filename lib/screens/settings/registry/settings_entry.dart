import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/prefs/setting_descriptor.dart';
import 'package:rensi_iptv/widgets/player/controls/track_labels.dart';

import '../settings_dialogs.dart';
import '../settings_store.dart';
import 'settings_category.dart';

/// Texto de una fila que depende del estado (el valor a la derecha, un resumen).
typedef SettingValueText = String? Function(
    AppLocalizations loc, SettingsStore store);
typedef SettingTest = bool Function(SettingsStore store);
typedef SettingAction = Future<void> Function(
    BuildContext context, SettingsStore store);
typedef SettingChange<T> = Future<void> Function(
    BuildContext context, SettingsStore store, T value);

/// Lo que la pantalla le da a una fila para pintarse.
class EntryHost {
  const EntryHost({
    required this.tv,
    this.focusNode,
    this.onFocusChange,
  });

  final bool tv;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
}

/// Una fila (o una tarjeta) de Ajustes. La pantalla las recibe del
/// `SettingsRegistry`; quien añade una no edita la pantalla.
///
/// [id] es único: si otra entrada llega con el mismo, la última sustituye a la
/// anterior en su sitio. Para lo que se guarda en una preferencia es el nombre
/// de la clave.
abstract class SettingsEntry {
  const SettingsEntry({
    required this.id,
    required this.category,
    required this.title,
    this.help,
    this.changes,
    this.subtitle,
    this.group,
    this.order = 100,
    this.audience = SettingAudience.everywhere,
    this.visibleWhen,
    this.enabledWhen,
  });

  final String id;
  final SettingsCategory category;
  final SettingText title;

  /// Una frase. En TV sale al pie al enfocar la fila; en móvil, debajo.
  final SettingText? help;

  /// [help] (o el valor que enseña la fila) cuenta algo que cambia solo
  /// (dónde se guarda ahora): cuando avisa, se repintan SOLO ese texto y esa
  /// fila, sin rehacer la lista ni tocar el foco.
  final Listenable? changes;

  /// Segunda línea siempre visible.
  final SettingValueText? subtitle;

  /// Título de grupo: se pinta sobre la primera fila que lo lleva.
  final SettingText? group;

  final int order;
  final SettingAudience audience;

  /// Falso = la fila no existe en este aparato.
  final SettingTest? visibleWhen;

  /// Falso = se ve apagada y la cruceta la salta.
  final SettingTest? enabledWhen;

  bool isVisible(SettingsStore store, {required bool tv}) =>
      switch (audience) {
        SettingAudience.everywhere => true,
        SettingAudience.tvOnly => tv,
        SettingAudience.touchOnly => !tv,
      } &&
      (visibleWhen?.call(store) ?? true);

  bool isEnabled(SettingsStore store) => enabledWhen?.call(store) ?? true;

  Widget build(BuildContext context, SettingsStore store, EntryHost host);
}

/// Interruptor: OK lo cambia.
class ToggleEntry extends SettingsEntry {
  const ToggleEntry({
    required super.id,
    required super.category,
    required super.title,
    required this.value,
    required this.onChanged,
    super.help,
    super.subtitle,
    super.group,
    super.order,
    super.audience,
    super.visibleWhen,
    super.enabledWhen,
  });

  final SettingTest value;
  final SettingChange<bool> onChanged;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) =>
      RensiListRow.toggle(
        title: title(context.loc),
        subtitle: subtitle?.call(context.loc, store),
        on: value(store),
        onChanged:
            isEnabled(store) ? (v) => onChanged(context, store, v) : null,
        focusNode: host.focusNode,
        onFocusChange: host.onFocusChange,
      );
}

/// Un valor de una lista cerrada: OK abre el panel con las opciones.
class ChoiceEntry<T extends Object> extends SettingsEntry {
  const ChoiceEntry({
    required super.id,
    required super.category,
    required super.title,
    required this.options,
    required this.value,
    required this.onChanged,
    this.swatch,
    super.help,
    super.changes,
    super.subtitle,
    super.group,
    super.order,
    super.audience,
    super.visibleWhen,
    super.enabledWhen,
  });

  final List<SettingOption<T>> options;
  final T Function(SettingsStore store) value;
  final SettingChange<T> onChanged;

  /// Pone [value] si es una de las opciones, para quien no conoce el tipo
  /// (el asistente). `false` si no lo es.
  Future<bool> apply(
      BuildContext context, SettingsStore store, Object value) async {
    if (value is! T || !options.any((o) => o.value == value)) return false;
    await onChanged(context, store, value);
    return true;
  }

  /// Si los valores son colores, el de cada uno.
  final Color Function(T value)? swatch;

  Future<void> _choose(BuildContext context, SettingsStore store) async {
    final loc = context.loc;
    final chosen = await askSettingChoice<T>(
      context,
      title: title(loc),
      options: [for (final o in options) (o.value, o.label(loc))],
      current: value(store),
      swatch: swatch,
    );
    if (chosen == null || !context.mounted) return;
    await onChanged(context, store, chosen);
  }

  /// Un valor guardado que no está entre las opciones (el reproductor apunta el
  /// idioma de la pista elegida, que puede ser cualquiera o no venir): su
  /// nombre si es un idioma y, si no dice nada, la opción por defecto. Nunca
  /// «null».
  String? _unlisted(AppLocalizations loc, T current) {
    final Object? value = current;
    final text = switch (value) {
      final String code => languageName(code),
      null => null,
      _ => '$value',
    };
    return text ?? options.firstOrNull?.label(loc);
  }

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) {
    final listen = changes;
    if (listen == null) return _row(context, store, host);
    // El texto de la opción cambia solo: se repinta esta fila y nada más
    // (mismo nodo de foco, la lista no se rehace).
    return ListenableBuilder(
        listenable: listen,
        builder: (context, _) => _row(context, store, host));
  }

  Widget _row(BuildContext context, SettingsStore store, EntryHost host) {
    final loc = context.loc;
    final current = value(store);
    final label =
        options.where((o) => o.value == current).firstOrNull?.label(loc) ??
            _unlisted(loc, current);
    final color = swatch?.call(current);
    return RensiListRow(
      title: title(loc),
      subtitle: subtitle?.call(loc, store),
      value: color == null ? label : null,
      semanticValue: label,
      trailing: color == null ? null : SettingSwatch(color: color, label: label),
      enabled: isEnabled(store),
      onPressed: () => _choose(context, store),
      focusNode: host.focusNode,
      onFocusChange: host.onFocusChange,
    );
  }
}

/// Un número que cambia con IZQUIERDA y DERECHA (en táctil, con ‹ ›).
class StepperEntry extends SettingsEntry {
  const StepperEntry({
    required super.id,
    required super.category,
    required super.title,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.format,
    required this.onChanged,
    super.help,
    super.group,
    super.order,
    super.audience,
    super.visibleWhen,
    super.enabledWhen,
  });

  final double Function(SettingsStore store) value;
  final double min, max, step;
  final String Function(AppLocalizations loc, double value) format;
  final SettingChange<double> onChanged;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) {
    final loc = context.loc;
    final now = value(store);
    if (!isEnabled(store)) {
      return RensiListRow(
        title: title(loc),
        value: format(loc, now),
        enabled: false,
        onPressed: null,
        focusNode: host.focusNode,
      );
    }
    void move(int dir) {
      // Redondeado al paso: sumar 0,1 veinte veces no da 2.
      final steps = ((value(store) - min) / step).round() + dir;
      final next = (min + steps * step).clamp(min, max).toDouble();
      final clean = double.parse(next.toStringAsFixed(4));
      if (clean != value(store)) onChanged(context, store, clean);
    }

    if (!host.tv) return _touchRow(context, format(loc, now), move);
    return RensiListRow.stepper(
      title: title(loc),
      value: format(loc, now),
      onStep: move,
      focusNode: host.focusNode,
      onFocusChange: host.onFocusChange,
    );
  }

  /// En táctil los botones van FUERA de la fila: `RensiFocusable` pone su zona
  /// de toque encima del contenido y se tragaría las pulsaciones de ‹ ›.
  Widget _touchRow(BuildContext context, String shown, ValueChanged<int> move) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final name = title(context.loc);
    Widget arrow(IconData icon, int dir) => Semantics(
          label: name,
          child: IconButton(
              onPressed: () => move(dir), icon: Icon(icon, color: c.text)),
        );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: m.rowHeight),
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: m.rowPadding),
        child: Row(children: [
          Expanded(
            child: Text(name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.bodyLarge),
          ),
          arrow(RensiIcons.chevronStart, -1),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48),
            child: Text(shown,
                textAlign: TextAlign.center,
                style: t.body.copyWith(color: c.text2)),
          ),
          arrow(RensiIcons.chevronEnd, 1),
        ]),
      ),
    );
  }
}

/// Texto libre: la fila enseña lo guardado y OK lo edita.
class TextEntry extends SettingsEntry {
  const TextEntry({
    required super.id,
    required super.category,
    required super.title,
    required this.value,
    required this.onChanged,
    this.display,
    this.hint,
    this.secret = false,
    this.url = false,
    super.help,
    super.subtitle,
    super.group,
    super.order,
    super.audience,
    super.visibleWhen,
    super.enabledWhen,
  });

  final String Function(SettingsStore store) value;
  final SettingChange<String> onChanged;

  /// Qué se ve a la derecha; por defecto, el texto.
  final SettingValueText? display;
  final String? hint;

  /// No se enseña ni se rellena con lo guardado.
  final bool secret;

  /// Solo admite direcciones http(s) (o nada).
  final bool url;

  Future<void> _edit(BuildContext context, SettingsStore store) async {
    final loc = context.loc;
    final text = await askSettingText(
      context,
      title: title(loc),
      message: help?.call(loc),
      initial: secret ? '' : value(store),
      hint: hint,
      secret: secret,
      url: url,
    );
    if (text == null || !context.mounted) return;
    await onChanged(context, store, text);
  }

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) {
    final loc = context.loc;
    final shown = display == null
        ? (secret ? null : value(store))
        : display!(loc, store);
    return RensiListRow(
      title: title(loc),
      subtitle: subtitle?.call(loc, store),
      value: shown == null || shown.isEmpty ? loc.aju_not_set : shown,
      enabled: isEnabled(store),
      onPressed: () => _edit(context, store),
      focusNode: host.focusNode,
      onFocusChange: host.onFocusChange,
    );
  }
}

/// Abre algo o hace algo.
class ActionEntry extends SettingsEntry {
  const ActionEntry({
    required super.id,
    required super.category,
    required super.title,
    required this.onPressed,
    this.value,
    this.opens = false,
    this.destructive = false,
    super.help,
    super.subtitle,
    super.group,
    super.order,
    super.audience,
    super.visibleWhen,
    super.enabledWhen,
  });

  final SettingAction onPressed;
  final SettingValueText? value;

  /// Lleva a otra pantalla: se marca con «›».
  final bool opens;
  final bool destructive;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) =>
      RensiListRow(
        title: title(context.loc),
        subtitle: subtitle?.call(context.loc, store),
        value: value?.call(context.loc, store),
        chevron: opens,
        destructive: destructive,
        enabled: isEnabled(store),
        onPressed: () => onPressed(context, store),
        focusNode: host.focusNode,
        onFocusChange: host.onFocusChange,
      );
}

/// Un dato que no se cambia. Sigue siendo una parada: con un mando es la única
/// forma de desplazar la lista hasta él.
class InfoEntry extends SettingsEntry {
  const InfoEntry({
    required super.id,
    required super.category,
    required super.title,
    this.value,
    super.help,
    super.subtitle,
    super.group,
    super.order,
    super.audience,
    super.visibleWhen,
  });

  final SettingValueText? value;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) =>
      RensiListRow(
        title: title(context.loc),
        subtitle: subtitle?.call(context.loc, store),
        subtitleLines: 4,
        value: value?.call(context.loc, store),
        onPressed: null,
        focusNode: host.focusNode,
        onFocusChange: host.onFocusChange,
      );
}

/// Filas ya hechas de otro flujo, con su propio estado. Se pintan como las
/// demás: `RensiListRow` sin caja, y `RensiRowGroup(flat: true)` si llevan
/// título.
///
/// Dentro solo hace falta que los controles sean enfocables: la pantalla se
/// ocupa de llevarlos a la vista y de recordar cuál tenía el foco. [title] se
/// usa en la búsqueda del móvil.
class CardEntry extends SettingsEntry {
  const CardEntry({
    required super.id,
    required super.category,
    required super.title,
    required this.builder,
    this.pinned = false,
    super.help,
    super.order,
    super.audience,
    super.visibleWhen,
  });

  final Widget Function(BuildContext context, SettingsStore store) builder;

  /// En dos paneles se queda quieta sobre las filas: sin verla no se sabe qué
  /// se está cambiando. Sin controles dentro.
  final bool pinned;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) =>
      builder(context, store);
}

/// La fila de la preferencia [name], pintada según [setting].
///
/// [name] debe estar declarada en `PrefsRegistry` (así viaja en la copia).
/// [fallback] es su valor por defecto, obligatorio solo si se declaró con el
/// método antiguo de `UserPreferences`. Sin [onChanged] se guarda sin más; con
/// él, es quien guarda.
SettingsEntry prefEntry(
  String name,
  SettingDescriptor<Object> setting, {
  Object? fallback,
  SettingText? group,
  SettingsCategory? category,
  SettingTest? visibleWhen,
  SettingTest? enabledWhen,
  SettingChange<Object>? onChanged,
  Listenable? changes,
  Color Function(Object value)? swatch,
  String Function(AppLocalizations loc, double value)? format,
  bool secret = false,
  bool url = false,
}) {
  final where = category ?? SettingsCategory.of(setting.section);
  final base = fallback ?? PrefsRegistry.find(name)?.defaultValue;
  assert(base != null, '«$name» no está declarada en PrefsRegistry');
  Object read(SettingsStore s) => s.value(name, base!);
  Future<void> write(BuildContext context, SettingsStore s, Object v) async {
    if (onChanged != null) return onChanged(context, s, v);
    final message = context.loc.aju_bad_value;
    if (!await s.write(name, v) && context.mounted) {
      RensiToast.show(context, message, isError: true);
    }
  }

  switch (setting.kind) {
    case SettingKind.toggle:
      return ToggleEntry(
        id: name,
        category: where,
        title: setting.title,
        help: setting.subtitle,
        group: group,
        order: setting.order,
        audience: setting.audience,
        visibleWhen: visibleWhen,
        enabledWhen: enabledWhen,
        value: (s) => read(s) == true,
        onChanged: write,
      );
    case SettingKind.choice:
      return ChoiceEntry<Object>(
        id: name,
        category: where,
        title: setting.title,
        help: setting.subtitle,
        changes: changes ?? setting.changes,
        group: group,
        order: setting.order,
        audience: setting.audience,
        visibleWhen: visibleWhen,
        enabledWhen: enabledWhen,
        options: setting.options,
        value: read,
        swatch: swatch,
        onChanged: write,
      );
    case SettingKind.slider:
      final whole = base is int;
      return StepperEntry(
        id: name,
        category: where,
        title: setting.title,
        help: setting.subtitle,
        group: group,
        order: setting.order,
        audience: setting.audience,
        visibleWhen: visibleWhen,
        enabledWhen: enabledWhen,
        min: setting.min!,
        max: setting.max!,
        step: setting.step!,
        format: format ??
            (_, v) => v == v.roundToDouble()
                ? '${v.round()}'
                : v.toStringAsFixed(1),
        value: (s) => (read(s) as num).toDouble(),
        onChanged: (context, s, v) => write(context, s, whole ? v.round() : v),
      );
    case SettingKind.text:
      return TextEntry(
        id: name,
        category: where,
        title: setting.title,
        help: setting.subtitle,
        group: group,
        order: setting.order,
        audience: setting.audience,
        visibleWhen: visibleWhen,
        enabledWhen: enabledWhen,
        secret: secret,
        url: url,
        value: (s) => '${read(s)}',
        onChanged: write,
      );
  }
}
