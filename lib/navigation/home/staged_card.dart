import 'dart:collection';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Tarjeta que espera su turno para montarse.
///
/// Una fila del Inicio que entra trae ocho tarjetas; montadas en un solo cuadro,
/// en la TV son 35–50 ms. Las que nacen aquí se reparten: [perFrame] por cuadro,
/// en orden de llegada. La fila suele montarse antes de verse; si no da tiempo,
/// se ve [waiting].
class StagedCard extends StatefulWidget {
  const StagedCard({super.key, required this.now, required this.waiting, required this.builder});

  /// Sin esperar: la que tiene o va a recibir el foco, y la primera pantalla.
  final bool now;
  final WidgetBuilder builder;

  /// Lo que se ve mientras espera: un bloque de color, nunca un hueco.
  final Widget waiting;

  /// Con la tecla mantenida entran 12 filas por segundo: 96 tarjetas, que a dos
  /// por cuadro caben si se dibujan 60 cuadros. Si no, la cola crece más que una
  /// fila y se va al doble.
  static const int perFrame = 2;
  static const int _row = 9;

  @override
  State<StagedCard> createState() => _StagedCardState();
}

class _StagedCardState extends State<StagedCard> {
  static final Queue<_StagedCardState> _waiting = Queue();
  static bool _scheduled = false;

  late bool _ready = widget.now;

  @override
  void initState() {
    super.initState();
    if (_ready) return;
    _waiting.add(this);
    _schedule();
  }

  @override
  void didUpdateWidget(StagedCard old) {
    super.didUpdateWidget(old);
    if (widget.now && !_ready) {
      _waiting.remove(this);
      _ready = true;
    }
  }

  @override
  void dispose() {
    if (!_ready) _waiting.remove(this);
    super.dispose();
  }

  static void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        final turn = _waiting.length > StagedCard._row
            ? 2 * StagedCard.perFrame
            : StagedCard.perFrame;
        for (var i = 0; i < turn && _waiting.isNotEmpty; i++) {
          _waiting.removeFirst()._show();
        }
        if (_waiting.isNotEmpty) _schedule();
      })
      ..ensureVisualUpdate();
  }

  void _show() => setState(() => _ready = true);

  @override
  Widget build(BuildContext context) =>
      _ready ? widget.builder(context) : widget.waiting;
}
