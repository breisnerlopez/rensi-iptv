import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// Conectar la cuenta para la copia de seguridad: código en pantalla y QR,
/// igual en TV y en móvil. Devuelve `true` al conectar.
class DriveConnectScreen extends StatefulWidget {
  const DriveConnectScreen({super.key, required this.service});

  final DriveService service;

  @override
  State<DriveConnectScreen> createState() => _DriveConnectScreenState();
}

class _DriveConnectScreenState extends State<DriveConnectScreen> {
  DriveDeviceCode? _code;
  DriveError? _error;
  DriveCancelToken _cancel = DriveCancelToken();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _code != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _cancel.cancel();
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _cancel.cancel();
    final cancel = _cancel = DriveCancelToken();
    setState(() => _code = _error = null);
    final auth = widget.service.auth;
    try {
      final code = await auth.requestDeviceCode();
      if (cancel.isCancelled || !mounted) return;
      setState(() => _code = code);
      await auth.waitForDevice(code, cancel: cancel);
      await widget.service.onConnected(DriveGrant.backup);
      if (!mounted) return;
      RensiToast.show(context, context.loc.drv_connected_toast,
          icon: RensiIcons.check);
      Navigator.of(context).pop(true);
    } on DriveException catch (e) {
      if (cancel.isCancelled || !mounted) return;
      setState(() => _error = e.error);
    }
  }

  Future<void> _openBrowser(DriveDeviceCode code) async {
    await Clipboard.setData(ClipboardData(text: code.userCode));
    final uri = Uri.tryParse(code.verificationUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final error = _error, code = _code;
    return DrivePage(
      title: l.drv_connect_title,
      child: error != null
          ? RensiStateView.error(
              message: driveErrorText(l, error),
              actionLabel: l.drv_new_code,
              onAction: _start,
              secondaryLabel: l.drv_cancel,
              onSecondary: () => Navigator.of(context).pop(),
            )
          : code == null
              ? DriveBusy(label: l.drv_asking_code)
              : _codeView(context, code),
    );
  }

  Widget _codeView(BuildContext context, DriveDeviceCode code) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final left = code.expiresAt.difference(widget.service.auth.now());
    final s = left.isNegative ? 0 : left.inSeconds;
    final clock = '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}';
    // Google pide enseñar la dirección tal cual; solo se puede quitar el
    // esquema.
    final address = code.verificationUrl.replaceFirst(RegExp('^https?://'), '');

    final steps = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l.drv_connect_open(address), style: t.bodyLarge),
        const SizedBox(height: RensiSpace.s4),
        Text(l.drv_connect_type, style: t.body.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s2),
        Semantics(
          label: code.userCode.split('').join(' '),
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                code.userCode,
                style: t.bodyLarge.copyWith(
                  fontSize: 44,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 4,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: RensiSpace.s2),
        Text(l.drv_connect_waiting(clock),
            style: t.label.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s4),
        Text(l.drv_connect_scope_note,
            style: t.label.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s5),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          if (!m.isTv)
            RensiButton.primary(
              key: const ValueKey('f:drive-conectar:abrir'),
              label: l.drv_copy_and_open,
              onPressed: () => _openBrowser(code),
            ),
          RensiButton(
            key: const ValueKey('f:drive-conectar:cancelar'),
            label: l.drv_cancel,
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
          RensiButton(
            key: const ValueKey('f:drive-conectar:otro'),
            label: l.drv_new_code,
            onPressed: _start,
          ),
        ]),
      ],
    );
    if (!m.isTv) {
      return SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: m.marginH),
        child: steps,
      );
    }
    return Padding(
      padding: m.screenPadding,
      child: Row(children: [
        Expanded(child: SingleChildScrollView(child: steps)),
        const SizedBox(width: RensiSpace.s7),
        DriveQr(data: code.verificationUrl, size: 240),
      ]),
    );
  }
}
