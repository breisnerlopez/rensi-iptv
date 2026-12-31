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

/// Aviso de que la actualización de los datos falló y la app está en modo solo
/// lectura.
abstract final class UpgradeNotice {
  /// Qué hace «Enviar informe». Por defecto, en móvil comparte el texto y en TV
  /// lo enseña para hacerle una foto; la pantalla de Diagnóstico puede
  /// sustituirlo.
  static Future<void> Function(BuildContext context)? onSendReport;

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
    final failure = UpgradeGuard.failure.value;
    if (failure == null) return;
    final loc = context.loc;
    final send = await showRensiDialog<bool>(
      context,
      title: loc.bak_upgrade_failed_title,
      message: loc.bak_upgrade_failed_body,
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
    await showRensiDialog<void>(
      context,
      title: loc.bak_upgrade_report,
      message: '${loc.bak_upgrade_report_photo}\n\n$text',
      actions: [RensiDialogAction(label: loc.bak_close, value: null)],
    );
  }

  /// Versión, aparato y causa; nada de quien usa la app.
  static Future<String> report(UpgradeFailure failure) async {
    var version = '?';
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version}+${info.buildNumber}';
    } catch (_) {/* sin plugin */}
    final cause = failure.error.replaceAll(RegExp(r'\s+'), ' ').trim();
    return 'Rensi IPTV $version · ${await DeviceModel.current()}\n'
        'DB ${failure.from} → ${failure.to}\n'
        '${cause.length > 300 ? '${cause.substring(0, 300)}…' : cause}';
  }
}
