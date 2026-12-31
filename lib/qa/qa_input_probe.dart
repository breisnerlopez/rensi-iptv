import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'qa_bridge.dart';

/// Balizas `KEY` (cada tecla que llega a Flutter) y `FOCUS` (dónde queda el
/// foco). Solo observa: nunca consume una tecla.
class QaInputProbe {
  QaInputProbe(this._bridge);
  final QaBridge _bridge;
  final _sinceKey = Stopwatch();
  FocusNode? _last;

  void start() {
    HardwareKeyboard.instance.addHandler(_onKey);
    FocusManager.instance.addListener(_onFocus);
  }

  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    FocusManager.instance.removeListener(_onFocus);
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyDownEvent) {
      _sinceKey
        ..reset()
        ..start();
    }
    _bridge.beacon('KEY', {
      'type': switch (e) {
        KeyDownEvent() => 'down',
        KeyUpEvent() => 'up',
        _ => 'repeat',
      },
      'key': e.logicalKey.debugName ?? e.logicalKey.keyLabel,
      'code': e.logicalKey.keyId,
    });
    return false;
  }

  void _onFocus() {
    final node = FocusManager.instance.primaryFocus;
    if (node == null || identical(node, _last)) return;
    _last = node;
    // Tras el cuadro: la geometría ya es la definitiva.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(FocusManager.instance.primaryFocus, node)) {
        _bridge.beacon('FOCUS', describe(node, latency: _sinceKey.elapsedMilliseconds));
      }
    });
  }

  static Map<String, Object?> describe(FocusNode? node, {int? latency}) {
    final context = node?.context;
    if (node == null || context is! Element || !context.mounted) return const {};
    final r = node.rect;
    return {
      'node': node.debugLabel,
      'text': _text(context),
      'rect': [r.left, r.top, r.width, r.height].map((v) => v.round()).toList(),
      'route': ModalRoute.of(context)?.settings.name,
      'ms': latency,
    };
  }

  static String? _text(Element root) {
    final parts = <String>[];
    void visit(Element e) {
      if (parts.length >= 3) return;
      final w = e.widget;
      if (w is RichText) {
        final t = w.text.toPlainText(includePlaceholders: false).trim();
        // Los iconos son texto de una sola letra en la zona de uso privado.
        if (t.isNotEmpty && !(t.runes.length == 1 && t.runes.first >= 0xE000)) {
          parts.add(t.length > 60 ? t.substring(0, 60) : t);
        }
        return;
      }
      e.visitChildElements(visit);
    }

    root.visitChildElements(visit);
    return parts.isEmpty ? null : parts.join(' · ');
  }
}
