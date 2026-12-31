import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_key_capture.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

/// Tecla pulsada en respuesta a «Pulsa el botón».
typedef PressedKey = ({RawKeyPress raw, KeySlot slot});

/// Espera 10 s a que llegue un botón que no sea flecha, OK ni ATRÁS. OK y ATRÁS
/// cancelan: son los que siempre están a mano para salir.
Future<PressedKey?> showPressKeyDialog(BuildContext context, String message) =>
    showDialog<PressedKey>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PressKeyDialog(message: message),
    );

class _PressKeyDialog extends StatefulWidget {
  const _PressKeyDialog({required this.message});
  final String message;

  @override
  State<_PressKeyDialog> createState() => _PressKeyDialogState();
}

class _PressKeyDialogState extends State<_PressKeyDialog> {
  static const int _seconds = 10;

  late final PressTracker _tracker = PressTracker(onPress: _onPress);
  Timer? _ticker;
  int _left = _seconds;
  bool _timedOut = false;
  bool _coreWarning = false;
  bool _closed = false;

  // El mismo objeto para empezar y terminar: la captura comprueba quién la pidió.
  late final void Function(RawKeyPress) _listener = _tracker.add;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  void _begin() {
    _left = _seconds;
    _timedOut = false;
    _coreWarning = false;
    RemoteKeyCapture.instance.start(_listener);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left > 1) {
        setState(() => _left--);
        return;
      }
      _end();
      setState(() => _timedOut = true);
    });
  }

  void _end() {
    _ticker?.cancel();
    _ticker = null;
    RemoteKeyCapture.instance.stop(_listener);
  }

  void _close([PressedKey? result]) {
    if (_closed || !mounted) return;
    _closed = true;
    _end();
    Navigator.of(context).pop(result);
  }

  void _onPress(RawKeyPress raw, bool long, Duration held) {
    final store = RemoteBindingsStore.instance;
    final key = store.bindings.canonical(raw.key);
    if (key == RemoteKeys.ok || key == RemoteKeys.back) return _close();
    if (key.isDpad) {
      setState(() => _coreWarning = true);
      return;
    }
    if (RemoteKeys.neverAssignable.contains(key)) return;
    unawaited(store.recordPress(raw, long: long));
    _close((
      raw: raw,
      slot: (key: key, press: long ? KeyPress.long : KeyPress.short),
    ));
  }

  @override
  void dispose() {
    if (!_closed && !_timedOut) _end();
    _tracker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (_timedOut) {
      return AlertDialog(
        title: Text(loc.map_press_timeout_title),
        content: Text(loc.map_press_timeout),
        actions: [
          TextButton(
            onPressed: () => setState(_begin),
            child: Text(loc.map_retry),
          ),
          FilledButton(
            autofocus: true,
            onPressed: _close,
            child: Text(loc.map_close),
          ),
        ],
      );
    }
    return AlertDialog(
      icon: const Icon(RensiIcons.remote, size: 40),
      title: Text(loc.map_press_title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message, textAlign: TextAlign.center),
          if (_coreWarning) ...[
            const SizedBox(height: 10),
            Text(loc.map_press_core, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 14),
          Text(
            loc.map_press_countdown(_left),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        // Para el toque; con el mando, OK o ATRÁS.
        TextButton(onPressed: _close, child: Text(loc.map_cancel)),
      ],
    );
  }
}
