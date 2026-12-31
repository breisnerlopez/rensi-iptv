import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_screen.dart';

/// Cuándo habla el actualizador sin que se le pregunte: comprobación periódica,
/// «se ha actualizado» y el enlace `rensi://update?tag=…`. Siempre con un aviso
/// que no roba el foco, y nunca encima de una reproducción.
abstract final class UpdatePrompts {
  static StreamSubscription<void>? _links;
  static AppLifecycleListener? _lifecycle;

  /// Tras arrancar se deja respirar a la app antes de usar la red.
  static const _settle = Duration(seconds: 12);

  @visibleForTesting
  static void stop() {
    _links?.cancel();
    _links = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    _firstCheck?.cancel();
  }

  static Timer? _firstCheck;

  static UpdateController _updater = UpdateController.instance;

  static Future<void> start({UpdateController? controller}) async {
    final updater = _updater = controller ?? UpdateController.instance;
    final justUpdated = await updater.consumeJustUpdated();
    _links ??= SystemBridge.instance.updateLinks.listen((_) => _openLink());
    _lifecycle ??= AppLifecycleListener(
      onResume: () {
        unawaited(updater.onResumed());
        // Una TV casi nunca cierra la app: se mira también al volver a ella.
        unawaited(_checkAndTell());
      },
    );
    unawaited(_openLink());
    unawaited(_resumeInstall());
    _firstCheck = Timer(_settle, () {
      if (justUpdated) {
        _tell(
          (loc) => loc.dia_updated_to('${updater.installed?.version ?? ''}'),
        );
      }
      unawaited(_checkAndTell());
    });
  }

  /// Android mató la app al dar el permiso de instalar: se sigue sola.
  static Future<void> _resumeInstall() async {
    if (!await _updater.recallInstall()) return;
    await _navigatorReady();
    unawaited(appNavigatorKey.currentState?.push(UpdateScreen.route()));
    await _updater.install();
  }

  /// La app puede estar aún pintando su primera pantalla.
  static Future<void> _navigatorReady() async {
    for (var i = 0; i < 40 && appNavigatorKey.currentState == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  static Future<void> _checkAndTell() async {
    final updater = _updater;
    if (app.PlayerState.isPlayerActive) return;
    if (await updater.checkIfDue()) {
      _tell((loc) => loc.dia_update_toast('${updater.release?.version}'));
    }
  }

  static void _tell(String Function(AppLocalizations loc) message) {
    final context = appNavigatorKey.currentState?.overlay?.context;
    if (context == null || !context.mounted || app.PlayerState.isPlayerActive) {
      return;
    }
    final loc = AppLocalizations.of(context);
    if (loc == null) return;
    RensiToast.show(
      context,
      message(loc),
      icon: RensiIcons.refresh,
      actionLabel: loc.dia_view,
      onAction: () => appNavigatorKey.currentState?.push(UpdateScreen.route()),
    );
  }

  static Future<void> _openLink() async {
    final link = Uri.tryParse(
      await SystemBridge.instance.takeUpdateLink() ?? '',
    );
    // Ojo: Uri.tryParse('') no es null. Casi siempre se arranca sin enlace.
    if (link == null || link.scheme != 'rensi' || link.host != 'update') return;
    final tag = link.queryParameters['tag'];
    await _navigatorReady();
    unawaited(appNavigatorKey.currentState?.push(UpdateScreen.route(tag: tag)));
  }
}
