import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import '../../widgets/tv_only_guard.dart';

/// Añadir una carpeta compartida «con cualquiera que tenga el enlace», sin
/// cuenta. En TV el enlace se pega desde el teléfono. Devuelve `true` al añadir.
class DriveLinkScreen extends StatefulWidget {
  const DriveLinkScreen({super.key, required this.service, this.createServer});

  final DriveService service;

  /// Sustituible en los tests.
  final DriveConsentServer Function(
    DriveConsentTexts texts,
    Future<void> Function(String) onLink,
  )? createServer;

  @override
  State<DriveLinkScreen> createState() => _DriveLinkScreenState();
}

class _DriveLinkScreenState extends State<DriveLinkScreen> {
  final _text = TextEditingController();
  DriveConsentServer? _server;
  String? _error;
  bool _working = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (ResponsiveHelper.isTenFoot(context)) unawaited(_startServer());
  }

  @override
  void dispose() {
    unawaited(_server?.stop());
    _text.dispose();
    super.dispose();
  }

  Future<void> _startServer() async {
    final l = context.loc;
    final base = driveConsentTexts(context);
    final texts = DriveConsentTexts(
      title: base.title,
      intro: base.intro,
      codeLabel: base.codeLabel,
      stepOne: '',
      openGoogle: '',
      pickNote: '',
      openGoogleAll: '',
      allNote: '',
      warning: '',
      stepTwo: l.drv_link_page_step,
      pasteHint: l.drv_link_hint,
      send: base.send,
      success: base.success,
      wrongCode: base.wrongCode,
      wrongAddress: l.drv_link_invalid,
      failed: l.drv_link_unreadable,
      rtl: base.rtl,
    );
    final server = widget.createServer?.call(texts, _add) ??
        DriveConsentServer(
            auth: widget.service.auth, texts: texts, onLink: _add);
    setState(() => _error = null);
    try {
      await server.start();
      if (!mounted) return await server.stop();
      setState(() => _server = server);
      await server.result;
      _done();
    } on DriveException catch (e) {
      if (!mounted || e.error == DriveError.cancelled) return;
      // Sin dirección privada no es Google quien falla: es esta red.
      setState(() => _error = e.error == DriveError.offline && e.detail == 'lan'
          ? l.pta_no_device_network
          : driveErrorText(l, e.error));
    } catch (_) {
      if (mounted) setState(() => _error = l.drv_err_offline);
    }
  }

  Future<void> _add(String link) => widget.service.library.addLink(link);

  Future<void> _submit() async {
    if (_working) return;
    final l = context.loc;
    setState(() {
      _working = true;
      _error = null;
    });
    String? error;
    try {
      await _add(_text.text);
    } on DriveException catch (e) {
      error = switch (e.error) {
        DriveError.invalidResponse => l.drv_link_invalid,
        DriveError.notFound || DriveError.forbidden => l.drv_link_unreadable,
        _ => driveErrorText(l, e.error),
      };
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _error = error;
    });
    if (error == null) _done();
  }

  void _done() {
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) =>
      TvOnlyGuard(reason: 'cuenta de Drive', child: _guarded(context));

  Widget _guarded(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final server = _server, error = _error;
    final cancel = RensiButton(
      key: const ValueKey('f:drive-enlace:cancelar'),
      label: l.drv_cancel,
      autofocus: m.isTv,
      onPressed: () => Navigator.of(context).pop(),
    );
    final Widget body;
    if (!m.isTv) {
      body = SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: m.marginH),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.drv_link_help, style: t.bodyLarge),
            const SizedBox(height: RensiSpace.s4),
            TextField(
              key: const ValueKey('f:drive-enlace:campo'),
              controller: _text,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration:
                  InputDecoration(labelText: l.drv_link_hint, errorText: error),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: RensiSpace.s4),
            RensiButton.primary(
              key: const ValueKey('f:drive-enlace:anadir'),
              label: l.drv_link_add,
              loading: _working,
              onPressed: _submit,
            ),
            const SizedBox(height: RensiSpace.s2),
            cancel,
          ],
        ),
      );
    } else if (error != null) {
      body = RensiStateView.error(message: error, onAction: _startServer);
    } else if (server == null) {
      body = DriveBusy(label: l.drv_preparing);
    } else {
      body = ValueListenableBuilder(
        valueListenable: server.pinChanges,
        builder: (context, _, __) => Padding(
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
        child: Row(children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.drv_link_help, style: t.bodyLarge),
                  const SizedBox(height: RensiSpace.s3),
                  Text(l.drv_library_step_scan, style: t.bodyLarge),
                  const SizedBox(height: RensiSpace.s3),
                  Text(l.drv_library_address(server.address, server.pin),
                      style: t.body.copyWith(color: c.text2)),
                  const SizedBox(height: RensiSpace.s4),
                  cancel,
                ],
              ),
            ),
          ),
          const SizedBox(width: RensiSpace.s6),
          DriveQr(data: server.qrData, label: l.drv_qr_label, size: 240),
        ]),
      ));
    }
    return DrivePage(title: l.drv_link_title, child: body);
  }
}

/// Avanzado: usar un cliente de Google creado por el propio usuario, por si el
/// de la app llega a su tope de cuentas. Devuelve `true` si cambió.
class DriveOwnClientScreen extends StatefulWidget {
  const DriveOwnClientScreen({super.key, required this.service});
  final DriveService service;

  @override
  State<DriveOwnClientScreen> createState() => _DriveOwnClientScreenState();
}

class _DriveOwnClientScreenState extends State<DriveOwnClientScreen> {
  final _id = TextEditingController();
  final _secret = TextEditingController();
  final _secretFocus = FocusNode();
  bool _hasOwn = false;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final own = await widget.service.auth.store.readOwnClient();
    if (!mounted || own == null) return;
    setState(() {
      _hasOwn = true;
      _id.text = own.id;
    });
  }

  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    _secretFocus.dispose();
    super.dispose();
  }

  Future<void> _save(DriveOAuthClient? client) async {
    final auth = widget.service.auth;
    await auth.useDesktopClient(client);
    await auth.store.writeOwnClient(client);
    await widget.service.refresh();
    if (mounted) Navigator.of(context).pop(true);
  }

  void _submit() {
    final id = _id.text.trim(), secret = _secret.text.trim();
    if (!id.endsWith('.apps.googleusercontent.com') || secret.isEmpty) {
      return setState(() => _invalid = true);
    }
    unawaited(_save(DriveOAuthClient(id: id, secret: secret)));
  }

  @override
  Widget build(BuildContext context) =>
      TvOnlyGuard(reason: 'cuenta de Drive', child: _guarded(context));

  Widget _guarded(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return DrivePage(
      title: l.drv_own_client,
      child: DriveSettingsList(children: [
        Text(l.drv_own_client_help, style: t.body.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s4),
        TvFieldTraversal(
          child: TextField(
            key: const ValueKey('f:drive-cliente:id'),
            controller: _id,
            autofocus: true,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: l.drv_own_client_id),
            onSubmitted: (_) => _secretFocus.requestFocus(),
          ),
        ),
        const SizedBox(height: RensiSpace.s3),
        TvFieldTraversal(
          child: TextField(
            key: const ValueKey('f:drive-cliente:secreto'),
            controller: _secret,
            focusNode: _secretFocus,
            obscureText: true,
            autocorrect: false,
            decoration: InputDecoration(labelText: l.drv_own_client_secret),
            onSubmitted: (_) => _submit(),
          ),
        ),
        if (_invalid)
          Padding(
            padding: const EdgeInsets.only(top: RensiSpace.s2),
            child: Text(l.drv_own_client_invalid,
                style: t.body.copyWith(color: c.errorText)),
          ),
        const SizedBox(height: RensiSpace.s4),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          RensiButton.primary(
            key: const ValueKey('f:drive-cliente:guardar'),
            label: l.drv_accept,
            onPressed: _submit,
          ),
          if (_hasOwn)
            RensiButton(
              key: const ValueKey('f:drive-cliente:quitar'),
              label: l.drv_own_client_remove,
              onPressed: () => _save(null),
            ),
          RensiButton(
            key: const ValueKey('f:drive-cliente:cancelar'),
            label: l.drv_cancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      ]),
    );
  }
}
