import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Los ajustes que llegan de otro aparato y que la app lee una sola vez al
/// arrancar (apariencia, idioma) se ponen a la vista sin reabrirla. Los demás
/// se leen cada vez que se usan.
abstract final class ReceivedSettings {
  static StreamSubscription<void>? _listening;

  static void listen() {
    _listening ??= EventBus()
        .on<dynamic>(SettingsSync.receivedEvent)
        .listen((_) => unawaited(refresh()));
  }

  static bool _asking = false;

  /// Quien ya tenía la función encendida en la 2.24.1 solo compartía seis
  /// ajustes. Antes de que viajen los demás se le pregunta, una vez; con
  /// «Ahora no» se queda como estaba. Hasta que conteste, también.
  static Future<void> askScope([BuildContext? from]) async {
    if (_asking || playing() || !await driveSyncSettingsAsk.read()) return;
    final context = from ?? appNavigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _asking = true;
    try {
      final l = context.loc;
      final yes = await showRensiDialog<bool>(
        context,
        title: l.drv_set_ask_title,
        message: l.drv_set_ask_body,
        actions: [
          RensiDialogAction(
              label: l.drv_set_not_now, value: false, autofocus: true),
          RensiDialogAction(label: l.drv_accept, value: true),
        ],
      );
      // Cerrar sin elegir no es contestar: se volverá a preguntar.
      if (yes == null) return;
      await driveSyncSettingsBasic.write(!yes);
      await driveSyncSettingsAsk.remove();
    } finally {
      _asking = false;
    }
  }

  /// Lo que hace falta para preguntar sin molestar. Las pruebas ponen lo suyo.
  @visibleForTesting
  static bool Function() homeReady =
      () => TvHomeService.instance.homeReady.value;
  @visibleForTesting
  static bool Function() playing = () => PlayerState.isPlayerActive;
  @visibleForTesting
  static Duration every = const Duration(seconds: 2);

  static bool _waiting = false;

  /// La pregunta no sale encima del arranque ni de un vídeo: espera a que el
  /// bloqueo de la app esté resuelto, a que Inicio esté pintado y a que no
  /// haya reproductor abierto (si la app arrancó directa a un vídeo, hasta
  /// que se vuelva a Inicio). Sale una vez por sesión; si se cierra sin
  /// contestar, queda para «Continuar en otro aparato».
  static Future<void> askScopeWhenReady(
      [BuildContext? Function()? where]) async {
    if (_waiting) return;
    _waiting = true;
    try {
      try {
        await AppLock.check();
      } catch (_) {
        // Sin bloqueo que resolver.
      }
      while (await driveSyncSettingsAsk.read()) {
        final context = (where ?? () => appNavigatorKey.currentContext)();
        if (context != null &&
            context.mounted &&
            homeReady() &&
            !playing() &&
            !AppLock.locked.value) {
          return await askScope(context);
        }
        await Future<void>.delayed(every);
      }
    } finally {
      _waiting = false;
    }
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
