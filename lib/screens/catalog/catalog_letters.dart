import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';

/// Selector de letra: teclas de la A a la Z en dos filas (TV), con retorno
/// circular. Devuelve la inicial elegida.
Future<String?> showCatalogLetterPicker(
  BuildContext context, {
  required List<CatalogLetter> letters,
  String? current,
}) {
  final tv = RensiFormFactor.of(context).isTv;
  return remoteNavigable(context, () => showRensiPanel<String>(
    context,
    title: context.loc.cat_go_to_letter,
    width: 14 * 40 + 13 * RensiSpace.s1 + 2 * RensiSpace.s3 + 2,
    builder: (context) =>
        _LetterKeys(letters: letters, current: current, columns: tv ? 14 : 7),
  ));
}

class _LetterKeys extends StatefulWidget {
  const _LetterKeys({
    required this.letters,
    required this.current,
    required this.columns,
  });
  final List<CatalogLetter> letters;
  final String? current;
  final int columns;

  @override
  State<_LetterKeys> createState() => _LetterKeysState();
}

class _LetterKeysState extends State<_LetterKeys> {
  late final List<FocusNode> _nodes = [
    for (final l in widget.letters) FocusNode(debugLabel: 'letra:${l.label}'),
  ];

  @override
  void dispose() {
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  bool _on(int i) => widget.letters[i].count > 0;

  /// La siguiente con títulos en horizontal, dando la vuelta a la fila.
  void _horizontal(int from, int step) {
    final n = widget.columns;
    final start = from - from % n;
    final len = math.min(n, widget.letters.length - start);
    for (var k = 1; k <= len; k++) {
      final i = start + (from - start + step * k) % len;
      if (_on(i)) return _nodes[i].requestFocus();
    }
  }

  /// La más cercana de la fila siguiente (o la primera fila, al pasarse).
  void _vertical(int from, int step) {
    final n = widget.columns;
    final rows = (widget.letters.length / n).ceil();
    for (var r = 1; r < rows; r++) {
      final row = (from ~/ n + step * r) % rows;
      final start = row * n;
      final len = math.min(n, widget.letters.length - start);
      int? best;
      for (var i = start; i < start + len; i++) {
        if (_on(i) &&
            (best == null ||
                (i % n - from % n).abs() < (best % n - from % n).abs())) {
          best = i;
        }
      }
      if (best != null) return _nodes[best].requestFocus();
    }
  }

  KeyEventResult _onKey(int i, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        _horizontal(i, forward);
      case LogicalKeyboardKey.arrowLeft:
        _horizontal(i, -forward);
      case LogicalKeyboardKey.arrowDown:
        _vertical(i, 1);
      case LogicalKeyboardKey.arrowUp:
        _vertical(i, -1);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    var first = widget.letters.indexWhere(
      (l) => l.label == widget.current && l.count > 0,
    );
    if (first < 0) first = widget.letters.indexWhere((l) => l.count > 0);
    return LayoutBuilder(
      builder: (context, box) {
        final n = widget.columns;
        final size = math.min(
          48.0,
          (box.maxWidth - (n - 1) * RensiSpace.s1) / n,
        );
        return SingleChildScrollView(
          child: Wrap(
            spacing: RensiSpace.s1,
            runSpacing: RensiSpace.s1,
            children: [
              for (final (i, l) in widget.letters.indexed)
                RensiFocusable(
                  key: ValueKey('f:letra:${l.label}'),
                  focusNode: _nodes[i],
                  autofocus: i == first,
                  enabled: l.count > 0,
                  selected: l.label == widget.current,
                  showEmber: false,
                  fill: c.surface2,
                  semanticLabel: l.label,
                  onKeyEvent: (_, e) => _onKey(i, e),
                  onPressed: () => Navigator.of(context).pop(l.label),
                  child: SizedBox.square(
                    // Una centésima menos: el redondeo no debe tirar la última
                    // tecla a otra fila.
                    dimension: size - 0.01,
                    child: Center(
                      child: Builder(
                        builder: (context) {
                          final tone = RensiTone.of(context);
                          final here = l.label == widget.current;
                          return ExcludeSemantics(
                            child: Text(
                              l.label,
                              textScaler: TextScaler.noScaling,
                              style: t.heading.copyWith(
                                color: here ? tone.accent : tone.primary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Tira vertical A–Z del borde de la rejilla. En TV aparece al llegar a ella
/// con la cruceta y mueve la rejilla según se recorre; en táctil está siempre y
/// se arrastra.
class CatalogLetterStrip extends StatefulWidget {
  const CatalogLetterStrip({
    super.key,
    required this.letters,
    required this.current,
    required this.onLetter,
    this.focusNode,
    this.onAccept,
    this.onCancel,
  });

  final List<CatalogLetter> letters;
  final String? current;
  final ValueChanged<String> onLetter;

  /// Solo TV.
  final FocusNode? focusNode;
  final VoidCallback? onAccept, onCancel;

  @override
  State<CatalogLetterStrip> createState() => _CatalogLetterStripState();
}

class _CatalogLetterStripState extends State<CatalogLetterStrip> {
  late int _index = _start();
  Timer? _settle;
  String? _dragging;

  int _start() {
    final i = widget.letters.indexWhere((l) => l.label == widget.current);
    return i < 0 ? widget.letters.indexWhere((l) => l.count > 0) : i;
  }

  @override
  void didUpdateWidget(CatalogLetterStrip old) {
    super.didUpdateWidget(old);
    if (_dragging == null && _settle == null) _index = _start();
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  void _step(int by) {
    final n = widget.letters.length;
    var i = _index;
    for (var k = 0; k < n; k++) {
      i = (i + by) % n;
      if (widget.letters[i].count > 0) break;
    }
    setState(() => _index = i);
    // La rejilla salta al parar, no en cada letra que se cruza.
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 120), _apply);
  }

  void _apply() {
    _settle?.cancel();
    _settle = null;
    widget.onLetter(widget.letters[_index].label);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.arrowUp) {
      _step(-1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _step(1);
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) {
        final toGrid = Directionality.of(context) == TextDirection.rtl
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowLeft;
        final away =
            (key == LogicalKeyboardKey.arrowLeft ||
                key == LogicalKeyboardKey.arrowRight) &&
            key != toGrid;
        if (!away) {
          if (_settle != null) _apply();
          widget.onAccept?.call();
        }
      }
    } else if (key == LogicalKeyboardKey.escape) {
      // El ATRÁS del mando NO se atiende aquí: en Android la pulsación cerraba la
      // tira y, al soltarla con el foco ya en la rejilla, el sistema la repartía
      // otra vez y abría las categorías. Llega solo como ATRÁS de sección.
      if (event is KeyDownEvent) {
        _settle?.cancel();
        _settle = null;
        widget.onCancel?.call();
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _drag(double y, double extent) {
    final i = (y / extent).floor().clamp(0, widget.letters.length - 1);
    final l = widget.letters[i];
    if (l.label == _dragging || l.count == 0) return;
    HapticFeedback.selectionClick();
    setState(() {
      _index = i;
      _dragging = l.label;
    });
    widget.onLetter(l.label);
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final tv = widget.focusNode != null;
    final strip = LayoutBuilder(
      builder: (context, box) {
        final extent = box.maxHeight / widget.letters.length;
        final column = Column(
          children: [
            for (final (i, l) in widget.letters.indexed)
              SizedBox(
                height: extent,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tv && i == _index ? c.focus : null,
                    borderRadius: RensiRadius.badgeAll,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        l.label,
                        textScaler: TextScaler.noScaling,
                        style: (tv ? t.body : t.badge)
                            .weight(700)
                            .copyWith(
                              // En TV, nunca por debajo de los 14 de `body`.
                              fontSize: tv
                                  ? (extent * 0.88).clamp(
                                      t.body.fontSize!,
                                      t.bodyLarge.fontSize!,
                                    )
                                  : math.min(11, extent * 0.8),
                              height: 1,
                              color: tv && i == _index
                                  ? c.onFocus
                                  : l.count == 0
                                  ? c.textDisabled
                                  : l.label == widget.current
                                  ? c.accentText
                                  : c.text2,
                            ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
        if (tv) {
          return Stack(
            clipBehavior: Clip.none,
            children: [
              column,
              // La letra elegida, a tamaño de sofá.
              PositionedDirectional(
                end: box.maxWidth + RensiSpace.s3,
                top: ((_index + 0.5) * extent - 28).clamp(
                  0.0,
                  math.max(0.0, box.maxHeight - 56),
                ),
                child: CatalogLetterBubble(
                  letter: widget.letters[_index].label,
                ),
              ),
            ],
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (d) => _drag(d.localPosition.dy, extent),
          onVerticalDragUpdate: (d) => _drag(d.localPosition.dy, extent),
          onVerticalDragEnd: (_) => setState(() => _dragging = null),
          onVerticalDragCancel: () => setState(() => _dragging = null),
          onTapDown: (d) => _drag(d.localPosition.dy, extent),
          onTapUp: (_) => setState(() => _dragging = null),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Objetivo táctil de 48, tira visible de 24.
              PositionedDirectional(
                end: 0,
                top: 0,
                bottom: 0,
                width: 24,
                child: column,
              ),
              if (_dragging != null)
                PositionedDirectional(
                  end: 56,
                  top: math.max(0, _index * extent - 28),
                  child: CatalogLetterBubble(letter: _dragging!),
                ),
            ],
          ),
        );
      },
    );
    if (!tv) {
      return ExcludeSemantics(child: strip);
    }
    return Semantics(
      label: context.loc.cat_go_to_letter,
      value: widget.letters[_index].label,
      child: Focus(
        key: const ValueKey('f:catalogo:tira'),
        focusNode: widget.focusNode,
        onKeyEvent: _onKey,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: RensiRadius.controlAll,
            border: Border.all(color: c.hairline),
          ),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: ExcludeSemantics(child: strip),
          ),
        ),
      ),
    );
  }
}

/// Burbuja con la letra (táctil) o la posición (tecla mantenida en TV).
class CatalogLetterBubble extends StatelessWidget {
  const CatalogLetterBubble({super.key, required this.letter, this.detail});
  final String letter;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface3,
          borderRadius: RensiRadius.containerAll,
          border: Border.all(color: c.hairline2),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s4,
            vertical: RensiSpace.s2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (letter.isNotEmpty)
                Text(letter, style: t.display.copyWith(color: c.text)),
              if (letter.isNotEmpty && detail != null)
                const SizedBox(width: RensiSpace.s3),
              if (detail != null)
                Text(detail!, style: t.heading.copyWith(color: c.text2)),
            ],
          ),
        ),
      ),
    );
  }
}
