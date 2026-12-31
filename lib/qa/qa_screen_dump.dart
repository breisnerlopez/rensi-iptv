import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/services/app_navigator.dart';

import 'qa_input_probe.dart';

/// Lo que hay pintado ahora mismo, para los validadores: textos y enfocables.
/// Los rectángulos van en dp, como los de `FOCUS`.
class QaScreenDump {
  /// Elementos en escena: sin rutas tapadas ni pestañas ocultas.
  static List<Element> _onstage() {
    final out = <Element>[];
    final root = appNavigatorKey.currentContext;
    if (root is! Element) return out;
    void visit(Element e) {
      out.add(e);
      // Solo «debug» de nombre: recorre lo mismo que se pinta, también en release.
      e.debugVisitOnstageChildren(visit);
    }

    visit(root);
    return out;
  }

  static List<int>? _rect(RenderObject? box) {
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final r = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    final screen = Offset.zero & view.physicalSize / view.devicePixelRatio;
    if (r.isEmpty || !r.overlaps(screen)) return null;
    return [r.left, r.top, r.width, r.height].map((v) => v.round()).toList();
  }

  static List<Map<String, Object?>> texts() => [
        for (final e in _onstage())
          if (e.widget case final RichText w)
            if (_rect(e.renderObject) case final rect?)
              if (w.text.toPlainText(includePlaceholders: false).trim()
                  case final text when text.isNotEmpty)
                {
                  'text': text.length > 120 ? text.substring(0, 120) : text,
                  'rect': rect,
                  ..._style(w),
                },
      ];

  static Map<String, Object?> _style(RichText w) {
    // El estilo propio del texto manda sobre el heredado que lo envuelve.
    TextStyle? style;
    w.text.visitChildren((span) {
      if (span is TextSpan && (span.text ?? '').isNotEmpty) {
        style = span.style;
        return false;
      }
      return true;
    });
    final root = w.text.style ?? const TextStyle();
    final s = root.merge(style);
    final size = s.fontSize ?? 14;
    return {
      'dp': (w.textScaler.scale(size) * 10).round() / 10,
      'font': s.fontFamily,
      'weight': s.fontWeight?.value,
      'color': s.color == null
          ? null
          : '#${s.color!.toARGB32().toRadixString(16).padLeft(8, '0')}',
      'cut': switch (w.overflow) {
        TextOverflow.clip => null,
        _ => w.overflow.name,
      },
    };
  }

  static List<Map<String, Object?>> focusables() {
    final onstage = _onstage().toSet();
    final focused = FocusManager.instance.primaryFocus;
    return [
      for (final node in FocusManager.instance.rootScope.descendants)
        if (node is! FocusScopeNode && node.canRequestFocus && !node.skipTraversal)
          if (node.context case final Element e when onstage.contains(e))
            if (_rect(e.renderObject) case final rect?)
              {
                'text': QaInputProbe.textOf(e),
                'node': node.debugLabel,
                'rect': rect,
                if (identical(node, focused)) 'focused': true,
              },
    ];
  }
}
