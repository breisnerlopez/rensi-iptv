import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// Vincular los vídeos de Drive sin teclear ni pegar nada: código corto y QR.
///
/// La TV pide un código de dispositivo a Google y lo enseña. El QR abre en el
/// teléfono la página pública del selector con ese código puesto; allí la
/// persona acepta en Google y marca sus vídeos. La TV sondea a Google, queda
/// vinculada sola y va contando los vídeos que ya ve. Nada pasa de la página a
/// la TV: las dos hablan solo con Google (`docs/dev/drive-sin-pegar.md`).
///
/// Devuelve `true` si al salir hay cuenta vinculada.
class DrivePairScreen extends StatefulWidget {
  const DrivePairScreen({
    super.key,
    required this.service,
    this.onOtherWays,
    this.openBrowser,
    this.pageResponds,
    this.countEvery = const Duration(seconds: 4),
  });

  final DriveService service;

  /// Abre el camino anterior (página en la red local). Null → no se ofrece.
  final VoidCallback? onOtherWays;

  /// Sustituible en los tests.
  final Future<bool> Function(Uri url)? openBrowser;

  /// Si la página del selector responde. Sustituible en los tests; de fábrica
  /// se le pide a la propia página.
  final Future<bool> Function(Uri page)? pageResponds;

  /// Cada cuánto se mira, ya vinculada, si hay vídeos nuevos. Se alarga
  /// mientras no cambia nada.
  final Duration countEvery;

  /// Tope del retroceso al contar vídeos.
  static const maxCountEvery = Duration(seconds: 30);

  /// La página está publicada Y configurada: responde ella y su `config.js`
  /// trae el identificador del cliente web (en el repositorio va vacío; una
  /// página subida sin rellenarlo no sirve para elegir). Una respuesta de
  /// error o sin configurar → `false`; un fallo de red lanza.
  static Future<bool> pageReady(http.Client client, Uri page) async {
    const timeout = Duration(seconds: 10);
    final html = await client.get(page).timeout(timeout);
    if (html.statusCode >= 400) return false;
    final config = await client.get(page.resolve('config.js')).timeout(timeout);
    if (config.statusCode >= 400) return false;
    return RegExp(r'''clientId\s*:\s*['"][^'"\s]+\.apps\.googleusercontent\.com['"]''')
        .hasMatch(config.body);
  }

  @override
  State<DrivePairScreen> createState() => _DrivePairScreenState();
}

class _DrivePairScreenState extends State<DrivePairScreen> {
  DriveDeviceCode? _code;
  DriveError? _error;
  bool _linked = false;

  /// Hay permiso guardado aunque ahora se esté pidiendo otro código («Vincular
  /// otra cuenta»): si se sale sin aceptarlo, la cuenta anterior sigue valiendo.
  bool _hasGrant = false;
  int? _videos;
  DriveCancelToken _cancel = DriveCancelToken();
  Timer? _clock;
  Timer? _counter;
  late Duration _countEvery = widget.countEvery;

  /// Google no responde: se sigue intentando y se dice.
  bool _offline = false;

  /// La página del selector contesta con un error (sin publicar, caída). El
  /// código sigue sirviendo para conectar la cuenta, directamente en Google.
  bool _pageDown = false;

  DriveAuth get _auth => widget.service.auth;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _code != null && !_linked) setState(() {});
    });
  }

  @override
  void dispose() {
    _cancel.cancel();
    _clock?.cancel();
    _counter?.cancel();
    super.dispose();
  }

  /// Si la tele ya se vinculó así, no hace falta otro código: solo elegir más.
  Future<void> _init() async {
    unawaited(_checkPage());
    final t = await _auth.tokens(DriveGrant.library);
    if (!mounted) return;
    // Cualquier permiso de «solo lo elegido» vale, venga del código o del
    // camino anterior: lo que se marque en la página se concede a la app.
    if (t != null && t.canReadLibrary && !t.canReadAll) {
      setState(() => _linked = _hasGrant = true);
      unawaited(_count());
    } else {
      await _start();
    }
  }

  /// Solo una respuesta de error cuenta como «no disponible»: si es la tele la
  /// que no tiene red, ya lo dirá la petición del código.
  Future<void> _checkPage() async {
    final page = widget.service.config.linkPageUri;
    if (page == null) return;
    bool ok;
    try {
      ok = await (widget.pageResponds ?? _pageResponds)(page);
    } catch (_) {
      ok = true;
    }
    if (mounted && _pageDown == ok) setState(() => _pageDown = !ok);
  }

  Future<bool> _pageResponds(Uri page) =>
      DrivePairScreen.pageReady(_auth.client, page);

  Future<void> _start() async {
    _cancel.cancel();
    _counter?.cancel();
    final cancel = _cancel = DriveCancelToken();
    setState(() {
      _code = null;
      _error = null;
      _linked = false;
      _videos = null;
      _offline = false;
    });
    unawaited(_checkPage());
    try {
      final code = await _auth.requestDeviceCode();
      if (cancel.isCancelled || !mounted) return;
      setState(() => _code = code);
      await _auth.waitForDevice(
        code,
        cancel: cancel,
        grant: DriveGrant.library,
        onNetwork: (down) {
          if (mounted && !cancel.isCancelled) setState(() => _offline = down);
        },
      );
      try {
        await widget.service.onConnected(DriveGrant.library);
      } on DriveException {
        rethrow;
      } catch (_) {
        // El permiso ya está guardado: sin el nombre de la cuenta se sigue.
        await widget.service.refresh();
      }
      if (cancel.isCancelled || !mounted) return;
      RensiToast.show(context, context.loc.drv_connected_toast,
          icon: RensiIcons.check);
      setState(() {
        _linked = _hasGrant = true;
        _offline = false;
        _countEvery = widget.countEvery;
      });
      unawaited(_count());
    } on DriveException catch (e) {
      if (cancel.isCancelled || !mounted) return;
      setState(() => _error = e.error);
    } catch (_) {
      // Un fallo que no es de Google (almacén del sistema, por ejemplo) no
      // puede dejar la pantalla esperando para siempre.
      if (cancel.isCancelled || !mounted) return;
      setState(() => _error = DriveError.server);
    }
  }

  /// Cuántos vídeos ve ya la tele. El permiso alcanza solo a lo elegido, así
  /// que basta una consulta; se repite con retroceso mientras no cambie.
  Future<void> _count() async {
    _counter?.cancel();
    final cancel = _cancel;
    int? n;
    try {
      final files = await DriveClient(auth: _auth, grant: DriveGrant.library)
          .listAll('trashed = false');
      n = files.where((f) => f.isVideo).length;
    } on DriveException catch (e) {
      if (cancel.isCancelled || !mounted) return;
      if (e.error == DriveError.reconnect ||
          e.error == DriveError.notConnected) {
        await widget.service.refresh();
        if (mounted) {
          setState(() {
            _error = e.error;
            _linked = _hasGrant = false;
          });
        }
        return;
      }
      // Sin red o Google ocupado: se vuelve a mirar, más despacio.
    }
    if (cancel.isCancelled || !mounted || !_linked) return;
    final down = n == null;
    if (down != _offline) setState(() => _offline = down);
    if (n != null && n != _videos) {
      setState(() => _videos = n);
      _countEvery = widget.countEvery;
    } else {
      final next = _countEvery * 1.5;
      _countEvery = next > DrivePairScreen.maxCountEvery
          ? DrivePairScreen.maxCountEvery
          : next;
    }
    _counter = Timer(_countEvery, () => unawaited(_count()));
  }

  Uri? _pageUrl({bool withCode = true}) => _pageDown
      ? null
      : widget.service.config.pairUrl(
          userCode: withCode ? _code?.userCode : null,
          language: Localizations.localeOf(context).languageCode,
        );

  Widget _offlineNote(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: RensiSpace.s2),
        child: Semantics(
          liveRegion: true,
          child: Text(
            context.loc.drv_pair_offline,
            key: const ValueKey('drive-vincular:sin-red'),
            style: RensiType.of(context)
                .body
                .copyWith(color: RensiColors.of(context).accentText),
          ),
        ),
      );

  Future<void> _open(Uri? url) async {
    if (url == null) return;
    await (widget.openBrowser ??
        (u) => launchUrl(u, mode: LaunchMode.externalApplication))(url);
  }

  void _close() => Navigator.of(context).pop(_hasGrant);

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final error = _error, code = _code;
    return PopScope(
      // Ya vinculada, ATRÁS también cuenta como «hecho».
      canPop: !_hasGrant,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: DrivePage(
        title: l.drv_pair_title,
        child: error != null
            ? RensiStateView.error(
                message: driveErrorText(l, error),
                actionLabel: l.drv_new_code,
                onAction: _start,
                secondaryLabel: l.drv_cancel,
                onSecondary: _close,
              )
            : _linked
                ? _linkedView(context)
                : code == null
                    ? DriveBusy(label: l.drv_asking_code)
                    : _codeView(context, code),
      ),
    );
  }

  Widget _step(BuildContext context, int n, String text) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Padding(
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
  }

  Widget _layout(BuildContext context, Widget body, Widget? qr) {
    final m = RensiMetrics.of(context);
    if (!m.isTv || qr == null) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
        child: body,
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
      child: Row(children: [
        Expanded(child: SingleChildScrollView(child: body)),
        const SizedBox(width: RensiSpace.s6),
        qr,
      ]),
    );
  }

  Widget _codeView(BuildContext context, DriveDeviceCode code) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final left = code.expiresAt.difference(_auth.now());
    final s = left.isNegative ? 0 : left.inSeconds;
    final clock = '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}';
    // Sin la página, el QR va derecho a Google con el código puesto: la cuenta
    // se conecta igual y los vídeos se eligen cuando la página vuelva.
    final url = _pageUrl() ?? Uri.tryParse(code.verificationUrlComplete);
    final other = widget.onOtherWays;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (m.isTv) ...[
          _step(context, 1, l.drv_pair_step_scan),
          if (_pageDown)
            _step(context, 2, l.drv_pair_step_accept_direct)
          else ...[
            _step(context, 2, l.drv_pair_step_accept),
            _step(context, 3, l.drv_pair_step_pick),
          ],
          Text(l.drv_pair_any_network, style: t.body.copyWith(color: c.text2)),
          const SizedBox(height: RensiSpace.s3),
        ] else if (!_pageDown) ...[
          Text(l.drv_pair_phone_intro, style: t.bodyLarge),
          const SizedBox(height: RensiSpace.s4),
        ],
        if (_pageDown) ...[
          Text(l.drv_pair_page_down,
              key: const ValueKey('drive-vincular:sin-pagina'),
              style: t.body.copyWith(color: c.accentText)),
          const SizedBox(height: RensiSpace.s3),
        ],
        Text(l.drv_pair_code_note, style: t.body.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s2),
        DriveUserCode(code.userCode),
        const SizedBox(height: RensiSpace.s2),
        Semantics(
          liveRegion: true,
          child: Text(l.drv_connect_waiting(clock),
              style: t.label.copyWith(color: c.text2)),
        ),
        if (_offline) _offlineNote(context),
        const SizedBox(height: RensiSpace.s5),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          if (!m.isTv)
            RensiButton.primary(
              key: const ValueKey('f:drive-vincular:abrir'),
              label: l.drv_pair_open_phone,
              autofocus: true,
              onPressed: () => _open(url),
            ),
          RensiButton(
            key: const ValueKey('f:drive-vincular:cancelar'),
            label: l.drv_cancel,
            autofocus: m.isTv,
            onPressed: _close,
          ),
          RensiButton(
            key: const ValueKey('f:drive-vincular:otro'),
            label: l.drv_new_code,
            onPressed: _start,
          ),
          if (other != null)
            RensiButton.text(
              key: const ValueKey('f:drive-vincular:otras'),
              label: l.drv_pair_other_ways,
              onPressed: other,
            ),
        ]),
      ],
    );
    return _layout(
      context,
      body,
      url == null
          ? null
          : DriveQr(data: '$url', label: l.drv_qr_label, size: 260),
    );
  }

  Widget _linkedView(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final account = widget.service.account;
    final n = _videos;
    final url = _pageUrl(withCode: false);

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          Icon(RensiIcons.check, color: c.accentText),
          const SizedBox(width: RensiSpace.s2),
          Expanded(
            child: Text(
              m.isTv ? l.drv_pair_linked : l.drv_pair_linked_phone,
              style: t.bodyLarge.weight(700),
            ),
          ),
        ]),
        if (account.isNotEmpty) ...[
          const SizedBox(height: RensiSpace.s1),
          Text(l.drv_account(account), style: t.body.copyWith(color: c.text2)),
        ],
        const SizedBox(height: RensiSpace.s4),
        Semantics(
          liveRegion: true,
          child: Text(
            n == null
                ? l.drv_preparing
                : n == 0
                    ? l.drv_pair_none
                    : l.drv_pair_count(n),
            key: const ValueKey('drive-vincular:cuenta'),
            style: t.bodyLarge,
          ),
        ),
        if (_offline) _offlineNote(context),
        const SizedBox(height: RensiSpace.s3),
        if (_pageDown)
          Text(l.drv_pair_page_down_linked,
              key: const ValueKey('drive-vincular:sin-pagina'),
              style: t.body.copyWith(color: c.accentText))
        else
          Text(l.drv_pair_pick_hint, style: t.body.copyWith(color: c.text2)),
        if (n == 0 && !_pageDown) ...[
          const SizedBox(height: RensiSpace.s2),
          Text(l.drv_pair_same_account,
              style: t.body.copyWith(color: c.text2)),
        ],
        const SizedBox(height: RensiSpace.s5),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          RensiButton.primary(
            key: const ValueKey('f:drive-vincular:listo'),
            label: l.drv_pair_done,
            autofocus: true,
            onPressed: _close,
          ),
          if (_pageDown)
            RensiButton(
              key: const ValueKey('f:drive-vincular:reintentar'),
              label: l.dis_retry,
              onPressed: _checkPage,
            )
          else if (!m.isTv)
            RensiButton(
              key: const ValueKey('f:drive-vincular:elegir'),
              label: l.drv_src_pick_more,
              onPressed: () => _open(url),
            ),
          RensiButton(
            key: const ValueKey('f:drive-vincular:otra-cuenta'),
            label: l.drv_pair_other_account,
            onPressed: _start,
          ),
        ]),
      ],
    );
    return _layout(
      context,
      body,
      url == null
          ? null
          : DriveQr(data: '$url', label: l.drv_pair_qr_more, size: 260),
    );
  }
}
