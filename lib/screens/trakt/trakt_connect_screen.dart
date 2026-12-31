import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/trakt/trakt_review_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_auth.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_relay.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:url_launcher/url_launcher.dart';

enum _Step { loading, code, pkce, stopped, done }

typedef TraktRelayStarter = Future<TraktRelay?> Function({
  required String authorizeUrl,
  required TraktRelayTexts texts,
  required Future<bool> Function(String code) onCode,
});

/// Conexión con la cuenta de Trakt, igual en TV y en el teléfono: un código que
/// se aprueba en la web mientras la app pregunta sola si ya está.
///
/// Si Trakt no deja canjear ese código (error de cliente), pasa al segundo
/// flujo: se aprueba en el teléfono y Trakt enseña un código que se escribe
/// aquí o en la página local que abre el QR.
class TraktConnectScreen extends StatefulWidget {
  const TraktConnectScreen({
    super.key,
    this.service,
    this.openUrl,
    this.startRelay = TraktRelay.start,
    this.now = DateTime.now,
  });

  final TraktService? service;
  final Future<bool> Function(Uri)? openUrl;
  final TraktRelayStarter startRelay;
  final DateTime Function() now;

  @override
  State<TraktConnectScreen> createState() => _TraktConnectScreenState();
}

class _TraktConnectScreenState extends State<TraktConnectScreen> {
  late final TraktService _service = widget.service ?? TraktService.instance;
  _Step _step = _Step.loading;
  TraktDeviceCode? _code;
  TraktPkceSession? _pkce;
  TraktRelay? _relay;
  Timer? _ticker;
  int _left = 0;
  late DateTime _expiresAt;

  /// Trakt no admite el segundo método con este identificador de app.
  bool _noPkce = false;
  int _untilPoll = 0;
  int _interval = 5;
  bool _busy = false;

  /// Aviso bajo el código (sin red, código rechazado) o motivo de la parada.
  String? _note;

  /// Descarta respuestas de un intento anterior o de una pantalla cerrada.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestCode());
  }

  @override
  void dispose() {
    _attempt++;
    _ticker?.cancel();
    _relay?.stop();
    _service.removeListener(_onSynced);
    super.dispose();
  }

  void _reset(_Step step) {
    _attempt++;
    _ticker?.cancel();
    _relay?.stop();
    _relay = null;
    _busy = false;
    setState(() {
      _step = step;
      _note = null;
    });
  }

  // ── Código de dispositivo ─────────────────────────────────────────────────

  Future<void> _requestCode() async {
    if (!mounted) return;
    _reset(_Step.loading);
    final attempt = _attempt;
    try {
      await _service.load();
      final code = await _service.auth.requestDeviceCode();
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _code = code;
        _step = _Step.code;
        _left = code.expiresIn.inSeconds;
        _expiresAt = widget.now().add(code.expiresIn);
        _interval = _untilPoll = code.interval.inSeconds;
      });
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    } on TraktException catch (e) {
      if (!mounted || attempt != _attempt) return;
      _stop(traktErrorText(context, e.kind));
    }
  }

  void _stop(String why) {
    _reset(_Step.stopped);
    setState(() => _note = why);
  }

  void _tick() {
    // Por reloj y no por tics: en segundo plano el temporizador se para.
    _left = _expiresAt.difference(widget.now()).inSeconds;
    if (_left <= 0) return _stop(context.loc.trk_link_expired);
    if (--_untilPoll <= 0 && !_busy) {
      _untilPoll = _interval;
      _poll();
    }
    setState(() {});
  }

  Future<void> _poll() async {
    final attempt = _attempt;
    _busy = true;
    try {
      final r = await _service.auth.pollDevice(_code!);
      // Aprobado en el teléfono justo al salir o al pedir otro código: la
      // sesión ya existe, así que se termina de conectar.
      if (r == TraktPoll.approved && attempt != _attempt) return _finish();
      if (!mounted || attempt != _attempt) return;
      _note = null;
      switch (r) {
        case TraktPoll.pending:
          break;
        case TraktPoll.slowDown:
          _interval += 5;
        case TraktPoll.approved:
          _finish();
        case TraktPoll.expired:
          _stop(context.loc.trk_link_expired);
        case TraktPoll.denied:
          _stop(context.loc.trk_link_denied);
      }
    } on TraktException catch (e) {
      if (!mounted || attempt != _attempt) return;
      if (e.isTransient) {
        // El código sigue vivo: avisar y continuar preguntando.
        setState(() => _note = traktErrorText(context, e.kind));
      } else {
        unawaited(_startPkce());
      }
    } finally {
      if (attempt == _attempt) _busy = false;
    }
  }

  // ── Código de autorización con PKCE ───────────────────────────────────────

  Future<void> _startPkce() async {
    final loc = context.loc;
    final tv = ResponsiveHelper.isDesktopOrTV(context);
    _reset(_Step.loading);
    final attempt = _attempt;
    final session = _service.auth.startPkce();
    final accepted = await _service.auth.pkceAccepted(session);
    if (!mounted || attempt != _attempt) return;
    if (!accepted) {
      _noPkce = true;
      return _stop(loc.trk_err_client);
    }
    setState(() {
      _pkce = session;
      _step = _Step.pkce;
    });
    if (!tv) return;
    final relay = await widget.startRelay(
      authorizeUrl: session.authorizeUrl,
      texts: TraktRelayTexts(
        approve: loc.trk_page_step1,
        open: loc.trk_link_open,
        enter: loc.trk_page_step2,
        send: loc.trk_review_send,
        done: loc.trk_page_sent,
        rejected: loc.trk_pkce_bad,
      ),
      onCode: _exchange,
    );
    if (!mounted || attempt != _attempt) {
      await relay?.stop();
      return;
    }
    setState(() => _relay = relay);
  }

  Future<bool> _exchange(String code) async {
    final session = _pkce;
    if (_busy || session == null) return false;
    final attempt = _attempt;
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await _service.auth.exchangeCode(code, session);
      // La página del teléfono aún tiene que recibir su «Listo».
      Timer(const Duration(milliseconds: 600), _finish);
      return true;
    } on TraktException catch (e) {
      if (!mounted || attempt != _attempt) return false;
      setState(() {
        _busy = false;
        _note = e.isTransient
            ? traktErrorText(context, e.kind)
            : context.loc.trk_pkce_bad;
      });
      return false;
    }
  }

  Future<void> _typeCode() async {
    final code =
        await askTraktText(context, title: context.loc.trk_pkce_enter);
    if (code != null && code.isNotEmpty && mounted) await _exchange(code);
  }

  // ── Final ─────────────────────────────────────────────────────────────────

  void _finish() {
    if (!mounted) {
      unawaited(_service.onConnected());
      return;
    }
    if (_step == _Step.done) return;
    _reset(_Step.done);
    _service.onConnected().whenComplete(() {
      if (!mounted) return;
      _service.syncing ? _service.addListener(_onSynced) : _onSynced();
    });
  }

  void _onSynced() {
    if (!mounted || _service.syncing) return;
    _service.removeListener(_onSynced);
    if (_service.plan.isEmpty) {
      Navigator.of(context).pop(true);
    } else {
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => TraktReviewScreen(service: _service),
      ));
    }
  }

  Future<void> _open(String url, {String? copy}) async {
    if (copy != null) {
      await Clipboard.setData(ClipboardData(text: copy));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.loc.trk_link_copied)));
    }
    final open = widget.openUrl ??
        (Uri u) => launchUrl(u, mode: LaunchMode.externalApplication);
    try {
      await open(Uri.parse(url));
    } catch (_) {
      // Sin navegador: la dirección y el código están en pantalla.
    }
  }

  // ── Pantalla ──────────────────────────────────────────────────────────────

  static String _clock(int s) =>
      '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  Widget _cancel({bool autofocus = false}) => TraktButton(
        key: const ValueKey('f:trakt:cancelar'),
        label: context.loc.trk_cancel,
        autofocus: autofocus,
        onPressed: () => Navigator.of(context).maybePop(),
      );

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final r = rensi(context);
    final tv = ResponsiveHelper.isDesktopOrTV(context);
    final theme = Theme.of(context);

    String? qr;
    final info = <Widget>[];
    final buttons = <Widget>[];
    switch (_step) {
      case _Step.loading:
        info.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: CircularProgressIndicator()),
        ));
        buttons.add(_cancel(autofocus: tv));
      case _Step.code:
        final code = _code!;
        qr = code.directUrl;
        info.addAll([
          Text(
            tv
                ? loc.trk_link_scan(
                    code.verificationUrl.replaceFirst('https://', ''))
                : loc.trk_link_phone,
            style: TextStyle(fontSize: 16, height: 1.4, color: r.text2),
          ),
          const SizedBox(height: 16),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              code.userCode,
              key: const ValueKey('trakt:codigo'),
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontFamily: 'Hanken Grotesk',
                fontSize: 52,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: 6,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            loc.trk_link_waiting(_clock(_left)),
            style: TextStyle(fontSize: 14, color: r.text2),
          ),
        ]);
        buttons.addAll([
          if (!tv)
            TraktButton(
              key: const ValueKey('f:trakt:abrir'),
              label: loc.trk_link_open,
              primary: true,
              onPressed: () => _open(code.directUrl, copy: code.userCode),
            ),
          TraktButton(
            key: const ValueKey('f:trakt:otro_codigo'),
            label: loc.trk_link_new_code,
            autofocus: tv,
            onPressed: _requestCode,
          ),
          if (!_noPkce)
            TraktButton(
              key: const ValueKey('f:trakt:otro_metodo'),
              label: loc.trk_link_other,
              onPressed: _startPkce,
            ),
          _cancel(),
        ]);
      case _Step.pkce:
        final url = _pkce!.authorizeUrl;
        qr = _relay?.url ?? url;
        info.add(Text(
          tv ? loc.trk_pkce_scan : loc.trk_pkce_phone,
          style: TextStyle(fontSize: 16, height: 1.5, color: r.text2),
        ));
        if (_relay != null) {
          info.addAll([
            const SizedBox(height: 12),
            Text(
              _relay!.url,
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ]);
        }
        buttons.addAll([
          if (!tv)
            TraktButton(
              key: const ValueKey('f:trakt:abrir'),
              label: loc.trk_link_open,
              primary: true,
              onPressed: () => _open(url),
            ),
          TraktButton(
            key: const ValueKey('f:trakt:escribir'),
            label: loc.trk_pkce_enter,
            autofocus: tv,
            onPressed: _busy ? null : _typeCode,
          ),
          _cancel(),
        ]);
      case _Step.stopped:
        buttons.addAll([
          TraktButton(
            key: const ValueKey('f:trakt:reintentar'),
            label: loc.trk_link_new_code,
            primary: true,
            autofocus: tv,
            onPressed: _requestCode,
          ),
          if (!_noPkce)
            TraktButton(
              key: const ValueKey('f:trakt:otro_metodo'),
              label: loc.trk_link_other,
              onPressed: _startPkce,
            ),
          _cancel(),
        ]);
      case _Step.done:
        info.addAll([
          Row(
            children: [
              Icon(Icons.check_circle, color: r.accent2, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  loc.trk_link_done,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(loc.trk_syncing, style: TextStyle(color: r.text2)),
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ]);
    }
    if (_note != null) {
      info.addAll([
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Text(
            _note!,
            key: const ValueKey('trakt:aviso'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
      ]);
    }

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(loc.trk_link_title, style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        ...info,
        const SizedBox(height: 24),
        // Clave por paso: al cambiar de paso el foco inicial se vuelve a dar.
        // En TV van en columna: el recorrido con la cruceta no depende de lo
        // largo que sea cada texto en cada idioma.
        if (tv)
          IntrinsicWidth(
            key: ValueKey(_step),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, b) in buttons.indexed) ...[
                  if (i > 0) const SizedBox(height: 6),
                  b,
                ],
              ],
            ),
          )
        else
          Wrap(
            key: ValueKey(_step),
            spacing: 12,
            runSpacing: 10,
            children: buttons,
          ),
      ],
    );

    return Scaffold(
      appBar: tv ? null : AppBar(),
      body: SafeArea(
        child: RensiSafeColumn(
          child: Center(
            child: SingleChildScrollView(
              child: tv && qr != null
                  ? Row(
                      children: [
                        TraktQr(data: qr, size: 260),
                        const SizedBox(width: 40),
                        Expanded(child: column),
                      ],
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: column,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
