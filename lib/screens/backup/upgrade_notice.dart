import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup/upgrade_guard.dart';
import 'package:share_plus/share_plus.dart';

/// Lo que hay que contar tras actualizar los datos: que falló y con qué trabaja
/// la app, que algo no se conservó o que no se pudo volver atrás.
abstract final class UpgradeNotice {
  /// Qué hace «Enviar informe». Por defecto, en móvil comparte el texto y en TV
  /// lo enseña para hacerle una foto; la pantalla de Diagnóstico puede
  /// sustituirlo.
  static Future<void> Function(BuildContext context)? onSendReport;

  static bool get needed =>
      UpgradeGuard.failure.value != null ||
      UpgradeGuard.notKept.value.isNotEmpty ||
      UpgradeGuard.rollbackFailed;

  /// Lo enseña en cuanto haya una pantalla donde hacerlo.
  static void schedule() {
    Timer.periodic(const Duration(seconds: 2), (timer) {
      final context = appNavigatorKey.currentContext;
      if (context == null || AppLocalizations.of(context) == null) return;
      timer.cancel();
      unawaited(show(context));
    });
  }

  static Future<void> show(BuildContext context) async {
    final loc = context.loc;
    if (UpgradeGuard.rollbackFailed) {
      UpgradeGuard.rollbackFailed = false;
      await _tell(context, loc.bak_rollback, loc.bak_rollback_failed);
      if (!context.mounted) return;
    }
    final lost = UpgradeGuard.notKept.value;
    if (lost.isNotEmpty) {
      UpgradeGuard.notKept.value = const {};
      await _tell(context, loc.bak_lost_title,
          loc.bak_lost_body(_names(loc, lost).join(', ')));
      if (!context.mounted) return;
    }
    final failure = UpgradeGuard.failure.value;
    if (failure == null) return;
    final send = await showRensiDialog<bool>(
      context,
      title: loc.bak_upgrade_failed_title,
      message: switch (failure.mode) {
        UpgradeMode.provisional => loc.bak_upgrade_failed_body,
        UpgradeMode.readOnly => loc.bak_upgrade_readonly,
        UpgradeMode.unavailable => loc.bak_upgrade_unavailable,
      },
      actions: [
        RensiDialogAction(
          label: loc.bak_continue,
          value: false,
          style: RensiButtonStyle.primary,
          autofocus: true,
        ),
        RensiDialogAction(label: loc.bak_upgrade_report, value: true),
      ],
    );
    if (send != true || !context.mounted) return;
    final custom = onSendReport;
    if (custom != null) return custom(context);

    final text = await report(failure);
    if (!context.mounted) return;
    if (!RensiFormFactor.of(context).isTv) {
      try {
        await SharePlus.instance.share(ShareParams(text: text));
        return;
      } catch (_) {/* sin nada con lo que compartir: se enseña */}
      if (!context.mounted) return;
    }
    await _tell(context, loc.bak_upgrade_report,
        '${loc.bak_upgrade_report_photo}\n\n$text');
  }

  static Future<void> _tell(BuildContext context, String title, String body) =>
      showRensiDialog<void>(
        context,
        title: title,
        message: body,
        actions: [RensiDialogAction(label: context.loc.bak_close, value: null)],
      );

  /// Las tablas, con el nombre que les da el usuario.
  static Set<String> _names(AppLocalizations loc, Set<String> tables) => {
        for (final t in tables)
          switch (t) {
            'playlists' => loc.bak_lists,
            'favorites' => loc.bak_favorites,
            'watch_histories' => loc.bak_history,
            'reminders' => loc.bak_reminders,
            'downloads' => loc.bak_place_downloads,
            _ => loc.bak_lost_file_lists,
          },
      };

  /// Versión, aparato y causa; nada de quien usa la app.
  static Future<String> report(UpgradeFailure failure) async {
    var version = '?';
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version}+${info.buildNumber}';
    } catch (_) {/* sin plugin */}
    final cause = failure.error.replaceAll(RegExp(r'\s+'), ' ').trim();
    return 'Rensi IPTV $version · ${await DeviceModel.current()}\n'
        'DB ${failure.from} → ${failure.to} · ${failure.mode.name}\n'
        '${cause.length > 300 ? '${cause.substring(0, 300)}…' : cause}';
  }
}
