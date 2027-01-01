import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Los ajustes que llegan de otro aparato y que la app lee una sola vez al
/// arrancar (apariencia, idioma) se ponen a la vista sin reabrirla. Los demás
/// se leen cada vez que se usan.
abstract final class ReceivedSettings {
  static StreamSubscription<void>? _listening;
  static StreamSubscription<void>? _unfit;

  static void listen() {
    _listening ??= EventBus()
        .on<dynamic>(SettingsSync.receivedEvent)
        .listen((_) => unawaited(refresh()));
    _unfit ??= EventBus()
        .on<dynamic>(SettingsSync.unfitEvent)
        .listen((_) => warnUnfit());
  }

  /// Una vez por ajuste: lo de otro aparato no vale aquí y se mantiene lo de
  /// aquí. Después queda a la vista en la ficha de ese aparato.
  @visibleForTesting
  static void warnUnfit([BuildContext? from]) {
    final context = from ?? appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    RensiToast.show(context, context.loc.drv_dev_unfit);
  }

  @visibleForTesting
  static Future<void> refresh([BuildContext? from]) async {
    try {
      final context = from ?? appNavigatorKey.currentContext;
      if (context == null) return;
      final theme = context.read<ThemeProvider>();
      final locale = context.read<LocaleProvider>();
      final accent = await UserPreferences.getAccentId();
      await theme.setTheme(await UserPreferences.getThemeMode());
      await theme.setAmoled(await UserPreferences.getAmoled());
      if (accent.isNotEmpty) {
        await theme.setAccent(AppThemes.accents.firstWhere(
          (a) => a.id == accent,
          orElse: () => AppThemes.defaultAccent,
        ));
      }
      final language = await UserPreferences.getLocale();
      if (language != null && language.isNotEmpty) {
        await locale.setLocale(Locale(language));
      }
    } catch (_) {
      // Se verá al abrir la app de nuevo.
    }
  }
}
