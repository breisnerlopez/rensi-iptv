import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';

/// Textos en el idioma de la app para código sin `BuildContext` (servicios,
/// repositorios, canales de notificación). Antes de que haya interfaz, los del
/// idioma del sistema; si no está traducido, español.
///
/// Con un contexto a mano, usa siempre `context.loc`.
AppLocalizations activeLocalizations() {
  final context = appNavigatorKey.currentContext;
  final active = context == null
      ? null
      : Localizations.of<AppLocalizations>(context, AppLocalizations);
  if (active != null) return active;
  final system = WidgetsBinding.instance.platformDispatcher.locale;
  final code = AppLocalizations.supportedLocales
          .any((l) => l.languageCode == system.languageCode)
      ? system.languageCode
      : 'es';
  return lookupAppLocalizations(Locale(code));
}
