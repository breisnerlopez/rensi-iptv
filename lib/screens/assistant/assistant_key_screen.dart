import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/assistant/assistant_texts.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

typedef KeyRelayStarter = Future<AssistantKeyRelay?> Function({
  required KeyRelayTexts texts,
  required Future<KeyCheck> Function(String key) onKey,
});

typedef KeyChecker = Future<KeyCheck> Function(String presetId, String key);

Future<AssistantKeyRelay?> _startRelay({
  required KeyRelayTexts texts,
  required Future<KeyCheck> Function(String key) onKey,
}) =>
    AssistantKeyRelay.start(texts: texts, onKey: onKey);

/// Textos de la página del teléfono para [preset], en el idioma de la app.
KeyRelayTexts keyRelayTexts(
        AppLocalizations loc, AssistantPreset preset, Locale locale) =>
    KeyRelayTexts(
      language: locale.languageCode,
      rtl: locale.languageCode == 'ar',
      title: loc.asi_qr_title(preset.name),
      steps: [
        loc.asi_page_step1(preset.name),
        loc.asi_page_step2,
        loc.asi_page_step3,
      ],
      field: loc.asi_page_field(preset.name),
      send: loc.asi_page_send,
      saved: loc.asi_key_saved('{end}'),
      invalid: loc.asi_err_key,
      noBalance: loc.asi_key_saved_no_balance(preset.name),
      unreachable: loc.asi_err_offline,
      failed: loc.asi_err_check_failed,
      expired: loc.asi_page_expired,
      privacy: loc.asi_page_privacy,
    );

/// Poner la clave de un servicio. En la TV, con el teléfono: un código QR
/// lleva a una página que sirve la propia TV en la red de casa. En el
/// teléfono, pegándola. En los dos se comprueba antes de guardarla.
///
/// Devuelve `true` si quedó guardada.
class AssistantKeyScreen extends StatefulWidget {
  const AssistantKeyScreen({
    super.key,
    required this.preset,
    this.startRelay = _startRelay,
    this.check = checkAndSaveAssistantKey,
    this.tv,
  });

  final AssistantPreset preset;
  final KeyRelayStarter startRelay;
  final KeyChecker check;
  final bool? tv;

  @override
  State<AssistantKeyScreen> createState() => _AssistantKeyScreenState();
}

class _AssistantKeyScreenState extends State<AssistantKeyScreen> {
  AssistantKeyRelay? _relay;
  Timer? _ticker;
  bool _starting = true, _checking = false, _saved = false;

  /// Lo último que pasó con una clave, ya redactado.
  String? _note;
  bool _noteIsError = false;

  bool get _tv => widget.tv ?? ResponsiveHelper.isTelevisionDevice;

  @override
  void initState() {
    super.initState();
    if (_tv) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    } else {
      _starting = false;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _relay?.stop();
    super.dispose();
  }

  Future<void> _start() async {
    if (!mounted) return;
    _ticker?.cancel();
    await _relay?.stop();
    setState(() {
      _relay = null;
      _starting = true;
    });
    final relay = await widget.startRelay(
      texts: keyRelayTexts(
          context.loc, widget.preset, Localizations.localeOf(context)),
      onKey: _received,
    );
    if (!mounted) {
      await relay?.stop();
      return;
    }
    setState(() {
      _relay = relay;
      _starting = false;
    });
    // El minutero y el «ha caducado».
    _ticker = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  static String _ending(String key) {
    final k = key.trim();
    return k.length <= 8 ? '' : k.substring(k.length - 4);
  }

  /// Comprueba y guarda. La clave no se escribe en ningún registro ni se
  /// conserva aquí: solo sus cuatro últimas letras, para el aviso.
  Future<KeyCheck> _received(String key) async {
    if (mounted) setState(() => _checking = true);
    KeyCheck check;
    try {
      check = await widget.check(widget.preset.id, key);
    } catch (_) {
      check = KeyCheck.failed;
    }
    if (!mounted) return check;
    final ok = check == KeyCheck.saved || check == KeyCheck.noBalance;
    setState(() {
      _checking = false;
      _saved = ok;
      _noteIsError = check != KeyCheck.saved;
      _note = context.loc
          .assistantKeyCheck(check, widget.preset.name, _ending(key));
    });
    if (ok) {
      _ticker?.cancel();
      // Da tiempo a leerlo (y al teléfono, a recibir su respuesta).
      Timer(const Duration(milliseconds: 2500), () {
        if (mounted) Navigator.of(context).maybePop(true);
      });
    }
    return check;
  }

  Future<void> _type() async {
    final loc = context.loc;
    final key = await askSettingText(
      context,
      title: loc.asi_qr_title(widget.preset.name),
      message: loc.asi_service_note,
      hint: loc.asi_key,
      secret: true,
    );
    if (key != null && key.trim().isNotEmpty && mounted) {
      await _received(key);
    }
  }

  Future<void> _paste() async {
    final loc = context.loc;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    final key = text.replaceAll(RegExp(r'\s+'), '');
    if (!mounted) return;
    if (key.length < 8) {
      RensiToast.show(context, loc.asi_key_empty_clipboard, isError: true);
      return;
    }
    await _received(key);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final relay = _relay;
    final expired = relay != null && relay.isExpired && !_saved;
    final minutes = relay == null
        ? 0
        : (relay.expiresAt.difference(DateTime.now()).inSeconds / 60)
            .ceil()
            .clamp(1, 99);

    final status = _checking
        ? loc.asi_key_checking
        : _note ??
            (_starting
                ? null
                : relay == null
                    ? (_tv ? loc.asi_qr_no_network : null)
                    : expired
                        ? loc.asi_qr_expired
                        : loc.asi_qr_waiting(minutes));

    final buttons = Wrap(
      spacing: RensiSpace.s3,
      runSpacing: RensiSpace.s3,
      alignment: WrapAlignment.center,
      children: [
        if (!_tv)
          RensiButton.primary(
            key: const ValueKey('f:asistente:pegar'),
            icon: RensiIcons.paste,
            label: loc.asi_key_paste,
            autofocus: true,
            loading: _checking,
            onPressed: _paste,
          ),
        if (expired)
          RensiButton.primary(
            key: const ValueKey('f:asistente:nuevo-codigo'),
            icon: RensiIcons.refresh,
            label: loc.asi_qr_new,
            autofocus: true,
            onPressed: _start,
          ),
        RensiButton(
          key: const ValueKey('f:asistente:escribir-clave'),
          icon: RensiIcons.keyboard,
          label: loc.asi_key_type,
          autofocus: _tv && !expired,
          onPressed: _saved || _checking ? () {} : _type,
        ),
      ],
    );

    return RensiScreen(
      appBar: _tv ? null : AppBar(title: Text(loc.asi_qr_title(widget.preset.name))),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(RensiSpace.s6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_tv) ...[
                  Text(loc.asi_qr_title(widget.preset.name),
                      style: t.title.copyWith(color: c.text),
                      textAlign: TextAlign.center),
                  const SizedBox(height: RensiSpace.s2),
                ],
                Text(
                  _tv && relay != null ? loc.asi_qr_scan : loc.asi_service_note,
                  style: t.body.copyWith(color: c.text2),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: RensiSpace.s5),
                if (_tv && relay != null && !expired && !_saved) ...[
                  Semantics(
                    label: loc.asi_qr_scan,
                    image: true,
                    child: ExcludeSemantics(
                      child: TraktQr(
                          key: const ValueKey('asistente_qr'), data: relay.url),
                    ),
                  ),
                  const SizedBox(height: RensiSpace.s4),
                ],
                if (_starting) const RensiLoadingDots(),
                if (status != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      key: const ValueKey('asistente_clave_estado'),
                      style: t.bodyLarge.copyWith(
                        color: _note != null && !_checking
                            ? (_noteIsError && !_saved ? c.errorText : c.ok)
                            : c.text,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                const SizedBox(height: RensiSpace.s5),
                buttons,
                const SizedBox(height: RensiSpace.s5),
                Text(
                  loc.asi_privacy(widget.preset.name),
                  style: t.caption.copyWith(color: c.text3),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
