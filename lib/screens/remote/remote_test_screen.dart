import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_key_capture.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/remote/remote_drawing.dart';
import 'package:rensi_iptv/screens/remote/remote_labels.dart';
import 'package:rensi_iptv/screens/remote/remote_widgets.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// «Probar mando»: enseña cada botón que llega a Rensi y levanta la tabla
/// botón → código de este televisor.
///
/// Se abre ya escuchando: TODAS las teclas se enseñan, incluida ATRÁS. Mantener
/// ATRÁS, o pulsarla dos veces seguidas, termina y devuelve el mando normal.
///
/// Cada pulsación sale además en logcat (`logcat -s RENSI_KEYS`).
class RemoteTestScreen extends StatefulWidget {
  const RemoteTestScreen({super.key});

  @override
  State<RemoteTestScreen> createState() => _RemoteTestScreenState();
}

class _RemoteTestScreenState extends State<RemoteTestScreen> {
  static const Duration _doubleBack = Duration(milliseconds: 800);

  final _store = RemoteBindingsStore.instance;
  late final PressTracker _tracker =
      PressTracker(onPress: _onPress, onDown: _onDown);
  late final void Function(RawKeyPress) _listener = _tracker.add;

  bool _listening = false;
  RawKeyPress? _last;
  bool _lastLong = false;
  Duration? _lastHeld;
  Timer? _backTimer;

  void _log(String kind, [Object? data]) =>
      unawaited(RemoteKeyPlatform.instance
          .log(data == null ? kind : '$kind ${jsonEncode(data)}'));

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    unawaited(_store.ensureLoaded().then((_) => _log('OPEN', {
          'model': _store.device.model,
          'remotes': _store.device.remotes,
          'declared': _store.device.declared.toList()..sort(),
        })));
    _start();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _start() {
    _listening = true;
    RemoteKeyCapture.instance.start(_listener);
  }

  void _stop() {
    if (!_listening) return;
    _backTimer?.cancel();
    _backTimer = null;
    RemoteKeyCapture.instance.stop(_listener);
    _logTable();
    if (mounted) setState(() => _listening = false);
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    if (_listening) {
      RemoteKeyCapture.instance.stop(_listener);
      _logTable();
    }
    _backTimer?.cancel();
    _tracker.dispose();
    super.dispose();
  }

  void _onDown(RawKeyPress press) => setState(() {
        _last = press;
        _lastLong = false;
        _lastHeld = null;
      });

  void _onPress(RawKeyPress press, bool long, Duration held) {
    setState(() {
      _last = press;
      _lastLong = long;
      _lastHeld = held;
    });
    _log('KEY', {
      'id': press.key.id,
      'code': press.keyCode,
      'scan': press.scanCode,
      'name': press.androidName,
      'device': press.device,
      'press': long ? 'long' : 'short',
      'ms': held.inMilliseconds,
      'native': press.native,
    });
    unawaited(_store.recordPress(press, long: long));
    if (_store.bindings.canonical(press.key) != RemoteKeys.back) {
      _backTimer?.cancel();
      _backTimer = null;
      return;
    }
    if (long || _backTimer != null) return _stop();
    _backTimer = Timer(_doubleBack, () => _backTimer = null);
  }

  void _logTable() {
    final rows = _store.table.rows.toList();
    _log('TABLE_BEGIN', {'model': _store.device.model, 'rows': rows.length});
    for (final r in rows) {
      _log('ROW', r.toJson());
    }
    _log('TABLE_END');
    // Al registro de Diagnóstico: sale en el informe que se exporta desde allí.
    if (rows.isEmpty) return;
    DiagnosticLog.instance.info(
      'Mando',
      [
        '${_store.device.model}: ${rows.length} botones',
        for (final r in rows)
          '${r.id} (${r.keyCode ?? '-'}/${r.scanCode ?? '-'}) '
              '${[if (r.short) 'corta', if (r.long) 'larga'].join('+')}',
      ].join('\n'),
    );
  }

  Future<void> _export() async {
    _logTable();
    String? path;
    try {
      // Carpeta externa de la aplicación: se recoge con `adb pull` sin permisos.
      final dir = await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/rensi-remote-keys.json');
      await file.writeAsString(jsonEncode({
        'model': _store.device.model,
        'remotes': _store.device.remotes,
        'declared': _store.device.declared.toList()..sort(),
        'keys': [for (final r in _store.table.rows) r.toJson()],
      }));
      path = file.path;
      _log('FILE', path);
    } catch (_) {
      // Queda la baliza de logcat.
    }
    if (!mounted) return;
    await showRemoteMessage(
      context,
      [context.loc.map_test_exported, ?path].join('\n'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final seen = {
      for (final k in _store.reachable) _store.bindings.canonical(k),
    };
    final last =
        _last == null ? null : _store.bindings.canonical(_last!.key);
    final wide = ResponsiveHelper.isDesktopOrTV(context);
    final details = _Details(
      listening: _listening,
      last: _last,
      lastKey: last,
      lastLong: _lastLong,
      lastHeld: _lastHeld,
      seen: seen,
      store: _store,
      onStop: _stop,
      onResume: () => setState(_start),
      onExport: _export,
      onClear: () => unawaited(_store.clearTable()),
    );
    final inset = ResponsiveHelper.safeInset(context);
    return Scaffold(
      appBar: AppBar(title: Text(context.loc.map_test)),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(inset, 0, inset, 20),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RemoteDrawing(seen: seen, last: last),
                    const SizedBox(width: 32),
                    Expanded(child: details),
                  ],
                )
              : details,
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    required this.listening,
    required this.last,
    required this.lastKey,
    required this.lastLong,
    required this.lastHeld,
    required this.seen,
    required this.store,
    required this.onStop,
    required this.onResume,
    required this.onExport,
    required this.onClear,
  });

  final bool listening;
  final RawKeyPress? last;
  final RemoteKey? lastKey;
  final bool lastLong;
  final Duration? lastHeld;
  final Set<RemoteKey> seen;
  final RemoteBindingsStore store;
  final VoidCallback onStop, onResume, onExport, onClear;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final text = Theme.of(context).textTheme;
    final r = rensi(context);
    final missing = [
      for (final k in RemoteKeys.known)
        if (RemoteDrawing.keys.contains(k) && !seen.contains(k)) k,
    ];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            key: const ValueKey('remoteTestLast'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: r.surface2,
              borderRadius: RensiRadius.containerAll,
              border: Border.all(color: r.hairline),
            ),
            child: last == null
                ? Text(loc.map_test_waiting, style: text.titleLarge)
                : _lastPress(context, last!, lastKey!),
          ),
          const SizedBox(height: 10),
          if (listening) ...[
            Text(loc.map_test_hint, style: text.bodyMedium),
            // Para el toque. Con el mando el foco no se mueve mientras se prueba.
            if (!ResponsiveHelper.isTelevisionDevice)
              TextButton(
                onPressed: onStop,
                child: Text(loc.map_test_finish),
              ),
          ] else
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton(
                  key: const ValueKey('remoteTestClose'),
                  autofocus: true,
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(loc.map_close),
                ),
                OutlinedButton(
                  onPressed: onResume,
                  child: Text(loc.map_test_continue),
                ),
                OutlinedButton(
                  key: const ValueKey('remoteTestExport'),
                  onPressed: onExport,
                  child: Text(loc.map_test_export),
                ),
                OutlinedButton(
                  onPressed: onClear,
                  child: Text(loc.map_test_clear),
                ),
              ],
            ),
          const SizedBox(height: 14),
          Text(loc.map_test_detected(seen.length), style: text.titleMedium),
          const SizedBox(height: 4),
          Text(
            [for (final row in store.table.rows) _row(context, row)].join('  ·  '),
            key: const ValueKey('remoteTestSeen'),
            style: text.bodyMedium,
          ),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(loc.map_test_missing, style: text.titleMedium),
            const SizedBox(height: 4),
            Text(
              [for (final k in missing) loc.remoteKey(k)].join('  ·  '),
              key: const ValueKey('remoteTestMissing'),
              style: text.bodyMedium?.copyWith(color: r.text2),
            ),
            const SizedBox(height: 4),
            Text(
              loc.map_test_missing_note,
              style: text.bodySmall?.copyWith(color: r.text2),
            ),
            if (missing.any(RemoteKeys.tvOwned.contains)) ...[
              const SizedBox(height: 4),
              Text(
                loc.vivo_keys_system_note,
                key: const ValueKey('remoteTestTvOwned'),
                style: text.bodySmall?.copyWith(color: r.text2),
              ),
            ],
          ],
          if (store.device.remotes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              loc.map_remote_name(store.device.remotes.join(', ')),
              style: text.bodySmall?.copyWith(color: r.text2),
            ),
          ],
        ],
      ),
    );
  }

  String _row(BuildContext context, KeySighting s) {
    final key = store.bindings.canonical(RemoteKey.parse(s.id)!);
    return '${context.loc.remoteKey(key)} (${s.keyCode ?? s.scanCode ?? '?'})';
  }

  Widget _lastPress(BuildContext context, RawKeyPress p, RemoteKey key) {
    final loc = context.loc;
    final text = Theme.of(context).textTheme;
    final r = rensi(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(loc.remoteKey(key), style: text.headlineSmall),
        const SizedBox(height: 4),
        Text(
          lastHeld == null
              ? '…'
              : '${lastLong ? loc.map_test_long : loc.map_test_short}'
                  ' · ${loc.map_test_duration(lastHeld!.inMilliseconds)}',
          style: text.titleMedium?.copyWith(color: r.accent2),
        ),
        const SizedBox(height: 4),
        Text(
          [
            loc.map_test_codes(p.keyCode ?? '—', p.scanCode ?? '—'),
            if (p.androidName.isNotEmpty) p.androidName,
            if (p.device.isNotEmpty) p.device,
          ].join(' · '),
          style: text.bodySmall?.copyWith(color: r.text2),
        ),
      ],
    );
  }
}
