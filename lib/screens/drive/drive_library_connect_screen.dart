import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_link_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_pair_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:url_launcher/url_launcher.dart';

/// Permiso para leer los vídeos del Drive del usuario. En TV se da desde el
/// navegador de cualquier teléfono (QR); en el móvil, en su propio navegador.
/// Devuelve `true` al conectar.
class DriveLibraryConnectScreen extends StatefulWidget {
  const DriveLibraryConnectScreen({
    super.key,
    required this.service,
    this.fullOnly = false,
    this.createServer,
    this.openBrowser,
  });

  final DriveService service;

  /// Solo la lectura de todo el Drive, en un paso: para ver carpetas enteras
  /// cuando ya se eligió con el permiso mínimo.
  final bool fullOnly;

  /// Sustituibles en los tests.
  final DriveConsentServer Function(DriveConsentTexts texts)? createServer;
  final Future<bool> Function(Uri url)? openBrowser;

  @override
  State<DriveLibraryConnectScreen> createState() =>
      _DriveLibraryConnectScreenState();
}

class _DriveLibraryConnectScreenState extends State<DriveLibraryConnectScreen> {
  DriveConsentServer? _server;
  DriveCancelToken? _waiting;
  DriveError? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_decide());
  }

  /// Null hasta saber qué había elegido: de eso depende por dónde se entra.
  bool? _wholeFolders;

  Future<void> _decide() async {
    var whole = false;
    try {
      await widget.service.library.load();
      whole = widget.service.library.hasWholeFolders;
    } catch (_) {
      // Sin poder leerlo se sigue como si no hubiera nada elegido.
    }
    if (!mounted) return;
    setState(() => _wholeFolders = whole);
    if (!_pairs && ResponsiveHelper.isTenFoot(context)) {
      unawaited(_startServer());
    }
  }

  /// El usuario pidió el camino anterior desde la pantalla del código.
  bool _oldWay = false;

  bool get _hasOldWay => widget.service.config.desktopClient.isConfigured;

  /// Código corto y QR, sin pegar nada: en la TV siempre que se pueda, y en el
  /// móvil solo si no hay otro camino (allí el navegador ya vuelve solo). Leer
  /// el Drive entero ([DriveLibraryConnectScreen.fullOnly]) no cabe en el
  /// código de dispositivo: sigue por el camino anterior. Lo mismo quien ya
  /// tenía carpetas enteras (p. ej. al reconectar): con el código las perdería.
  bool get _pairs {
    if (_oldWay || widget.fullOnly) return false;
    if (!widget.service.config.pairAvailable) return false;
    if ((_wholeFolders ?? true) && _hasOldWay) return false;
    return ResponsiveHelper.isTenFoot(context) || !_hasOldWay;
  }

  void _useOldWay() {
    setState(() => _oldWay = true);
    if (ResponsiveHelper.isTenFoot(context)) unawaited(_startServer());
  }

  @override
  void dispose() {
    unawaited(_server?.stop());
    _waiting?.cancel();
    super.dispose();
  }

  Future<void> _startServer() async {
    final texts = driveConsentTexts(context);
    final old = _server;
    setState(() => _server = _error = null);
    await old?.stop();
    final server = widget.createServer?.call(texts) ??
        DriveConsentServer(
          auth: widget.service.auth,
          texts: texts,
          fullOnly: widget.fullOnly,
        );
    try {
      await server.start();
      if (!mounted) return await server.stop();
      setState(() => _server = server);
      await server.result;
      await _done();
    } on DriveException catch (e) {
      _fail(e.error);
    } catch (_) {
      _fail(DriveError.offline);
    }
  }

  /// Lo último que se eligió, para reintentar lo mismo.
  late bool _pick = !widget.fullOnly;

  Future<void> _startBrowser({bool? pick}) async {
    _pick = pick ?? _pick;
    final cancel = DriveCancelToken();
    setState(() {
      _waiting = cancel;
      _error = null;
    });
    try {
      await DriveLoopbackConsent(
        auth: widget.service.auth,
        texts: driveConsentTexts(context),
        pick: _pick,
        openBrowser: widget.openBrowser ??
            (url) => launchUrl(url, mode: LaunchMode.externalApplication),
      ).run(cancel: cancel);
      await _done();
    } on DriveException catch (e) {
      if (!cancel.isCancelled) _fail(e.error);
    } catch (_) {
      _fail(DriveError.server);
    } finally {
      if (mounted) setState(() => _waiting = null);
    }
  }

  void _fail(DriveError e) {
    if (!mounted || e == DriveError.cancelled) return;
    setState(() => _error = e);
  }

  Future<void> _done() async {
    await widget.service.onConnected(DriveGrant.library);
    if (!mounted) return;
    RensiToast.show(context, context.loc.drv_connected_toast,
        icon: RensiIcons.check);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final tv = ResponsiveHelper.isTenFoot(context);
    final error = _error, server = _server;
    if (_wholeFolders == null) {
      return DrivePage(
        title: l.drv_library_connect_title,
        child: DriveBusy(label: l.drv_preparing),
      );
    }
    if (_pairs) {
      return DrivePairScreen(
        service: widget.service,
        openBrowser: widget.openBrowser,
        onOtherWays: _hasOldWay ? _useOldWay : null,
      );
    }
    return DrivePage(
      title: l.drv_library_connect_title,
      child: error != null
          ? RensiStateView.error(
              message: driveErrorText(l, error),
              onAction: tv ? _startServer : _startBrowser,
              secondaryLabel: l.drv_cancel,
              onSecondary: () => Navigator.of(context).pop(),
            )
          : tv
              ? server == null
                  ? DriveBusy(label: l.drv_preparing)
                  : ValueListenableBuilder(
                      valueListenable: server.pinChanges,
                      builder: (context, _, __) => _qrView(context, server),
                    )
              : _phoneView(context),
    );
  }

  Widget _qrView(BuildContext context, DriveConsentServer server) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 28,
              child: Text('$n',
                  style: t.bodyLarge.weight(700).copyWith(color: c.accentText)),
            ),
            Expanded(child: Text(text, style: t.bodyLarge)),
          ]),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.fullOnly)
                  Padding(
                    padding: const EdgeInsets.only(bottom: RensiSpace.s4),
                    child: Text(l.drv_need_all_title,
                        style: t.bodyLarge.weight(700)),
                  ),
                step(1, l.drv_library_step_scan),
                step(
                    2,
                    widget.fullOnly
                        ? l.drv_library_step_accept_all
                        : l.drv_library_step_accept),
                step(3, l.drv_library_step_paste),
                Text(l.drv_library_address(server.address, server.pin),
                    style: t.body.copyWith(color: c.text2)),
                const SizedBox(height: RensiSpace.s3),
                Text(l.drv_unverified_note,
                    style: t.label.copyWith(color: c.text2)),
                const SizedBox(height: RensiSpace.s4),
                Wrap(
                  spacing: RensiSpace.s2,
                  runSpacing: RensiSpace.s2,
                  children: [
                    RensiButton(
                      key: const ValueKey('f:drive-videos-conectar:cancelar'),
                      label: l.drv_cancel,
                      autofocus: true,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    _ownClientButton(context),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: RensiSpace.s6),
        DriveQr(data: server.qrData, label: l.drv_qr_label, size: 260),
      ]),
    );
  }

  Widget _ownClientButton(BuildContext context) => RensiButton.text(
        key: const ValueKey('f:drive-videos-conectar:propio'),
        label: context.loc.drv_own_client,
        onPressed: () async {
          final changed = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => DriveOwnClientScreen(service: widget.service),
            ),
          );
          // El QR llevaba la dirección del cliente anterior.
          if (changed == true && mounted && _server != null) {
            await _startServer();
          }
        },
      );

  Widget _phoneView(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final waiting = _waiting;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: m.marginH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.fullOnly) ...[
            Text(l.drv_need_all_title, style: t.bodyLarge.weight(700)),
            const SizedBox(height: RensiSpace.s2),
            Text(l.drv_need_all_body, style: t.bodyLarge),
          ] else
            Text(l.drv_library_phone_intro, style: t.bodyLarge),
          const SizedBox(height: RensiSpace.s3),
          Text(l.drv_unverified_note, style: t.body.copyWith(color: c.text2)),
          const SizedBox(height: RensiSpace.s5),
          if (!widget.fullOnly) ...[
            RensiButton.primary(
              key: const ValueKey('f:drive-videos-conectar:google'),
              label: l.drv_src_pick,
              autofocus: true,
              expand: true,
              loading: waiting != null && _pick,
              onPressed: () => _startBrowser(pick: true),
            ),
            const SizedBox(height: RensiSpace.s1),
            Text(l.drv_src_pick_note, style: t.body.copyWith(color: c.text2)),
            const SizedBox(height: RensiSpace.s4),
          ],
          RensiButton(
            key: const ValueKey('f:drive-videos-conectar:todo'),
            label: l.drv_src_all,
            style: widget.fullOnly
                ? RensiButtonStyle.primary
                : RensiButtonStyle.secondary,
            autofocus: widget.fullOnly,
            expand: true,
            loading: waiting != null && !_pick,
            onPressed: () => _startBrowser(pick: false),
          ),
          const SizedBox(height: RensiSpace.s1),
          Text(l.drv_src_all_note, style: t.body.copyWith(color: c.text2)),
          const SizedBox(height: RensiSpace.s4),
          const SizedBox(height: RensiSpace.s2),
          RensiButton(
            key: const ValueKey('f:drive-videos-conectar:cancelar'),
            label: l.drv_cancel,
            expand: true,
            onPressed: waiting != null
                ? waiting.cancel
                : () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: RensiSpace.s2),
          _ownClientButton(context),
        ],
      ),
    );
  }
}
