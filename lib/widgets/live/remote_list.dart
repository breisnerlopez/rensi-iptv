import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';

/// Mando de una [RemoteList] desde fuera (otra columna, ATRÁS…).
class RemoteListController {
  _RemoteListState? _state;

  /// Lleva el foco a la fila recordada.
  void focus() => _state?._focus(_state!._current);

  void focusIndex(int index) => _state?._focus(index);

  bool get hasFocus => _state?._hasFocus ?? false;

  bool get isAttached => _state != null;
}

/// Lista de elementos de tamaño fijo pensada para MILES de ellos y un mando:
/// solo construye lo cercano, y el foco se mueve por índice.
///
/// Vertical (columna de canales):
///  - ARRIBA/ABAJO de una en una; al mantener, acelera (3 y luego 8 filas);
///  - CANAL ± y AV/RE PÁG saltan una pantalla;
///  - no da la vuelta ni se sale por los extremos ([onTop] decide arriba).
/// Horizontal (carril de carátulas): IZQUIERDA/DERECHA de una en una;
/// ARRIBA/ABAJO van a [onCross]; IZQUIERDA en la primera sube al armazón.
class RemoteList extends StatefulWidget {
  const RemoteList({
    super.key,
    required this.itemCount,
    required this.itemExtent,
    required this.itemBuilder,
    this.controller,
    this.initialIndex = 0,
    this.autofocus = false,
    this.onFocusIndex,
    this.onStart,
    this.onEnd,
    this.onTop,
    this.onCross,
    this.axis = Axis.vertical,
    this.padding = EdgeInsets.zero,
  });

  final int itemCount;
  final double itemExtent;

  /// Construye la fila; [node] es el nodo que debe usar su enfocable.
  final Widget Function(BuildContext context, int index, FocusNode node)
      itemBuilder;
  final RemoteListController? controller;
  final int initialIndex;
  final bool autofocus;
  final ValueChanged<int>? onFocusIndex;

  /// Tecla hacia el lado de inicio (izquierda) y de fin. Null = no se consume.
  final VoidCallback? onStart, onEnd;

  /// ARRIBA en la primera fila.
  final VoidCallback? onTop;

  /// Solo horizontal: -1 = ARRIBA, 1 = ABAJO.
  final ValueChanged<int>? onCross;
  final Axis axis;
  final EdgeInsets padding;

  @override
  State<RemoteList> createState() => _RemoteListState();
}

class _RemoteListState extends State<RemoteList> {
  final Map<int, FocusNode> _nodes = {};
  ScrollController? _scroll;
  late int _current = widget.initialIndex;
  bool _hasFocus = false;
  int _repeats = 0;

  /// Compartido: al saltar de carril en carril manda la misma tecla mantenida.
  static Duration _lastMove = Duration.zero;

  bool get _horizontal => widget.axis == Axis.horizontal;
  double _viewport = 0;

  /// Como mucho 12 movimientos por segundo con la tecla mantenida.
  static const Duration _minStep = Duration(milliseconds: 83);

  static final Set<LogicalKeyboardKey> _pageDown = {
    LogicalKeyboardKey.channelDown,
    LogicalKeyboardKey.pageDown,
  };
  static final Set<LogicalKeyboardKey> _pageUp = {
    LogicalKeyboardKey.channelUp,
    LogicalKeyboardKey.pageUp,
  };

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
  }

  @override
  void didUpdateWidget(RemoteList old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._state == this) old.controller?._state = null;
      widget.controller?._state = this;
    }
    if (widget.itemCount > 0 && _current >= widget.itemCount) {
      final hadFocus = _hasFocus;
      _current = widget.itemCount - 1;
      if (hadFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus(_current);
        });
      }
    }
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    _scroll?.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _node(int i) =>
      _nodes.putIfAbsent(i, () => FocusNode(debugLabel: 'row:$i'));

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;
  double get _lead => !_horizontal
      ? widget.padding.top
      : _rtl
          ? widget.padding.right
          : widget.padding.left;
  double get _trail => !_horizontal
      ? widget.padding.bottom
      : _rtl
          ? widget.padding.left
          : widget.padding.right;

  int get _pageRows =>
      ((_viewport - _lead - _trail) / widget.itemExtent)
          .floor()
          .clamp(1, 50);

  double _offsetFor(int index, double from) {
    final top = _lead + index * widget.itemExtent;
    // Se deja asomar una fila de contexto por el lado hacia el que se avanza,
    // además del margen de seguridad de la pantalla.
    final margin = _pageRows >= 4 ? widget.itemExtent : 0.0;
    var to = from;
    if (top - margin - _lead < from) {
      to = top - margin - _lead;
    } else if (top + widget.itemExtent + margin + _trail > from + _viewport) {
      to = top + widget.itemExtent + margin + _trail - _viewport;
    }
    return to;
  }

  void _reveal(int index) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final p = s.position;
    final to = _offsetFor(index, p.pixels)
        .clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 0.5) return;
    final d = RensiKeyRepeat.active
        ? Duration.zero
        : RensiMotion.resolve(context, RensiMotion.scroll);
    if (d == Duration.zero) {
      p.jumpTo(to);
    } else {
      p.animateTo(to, duration: d, curve: RensiMotion.enter);
    }
  }

  void _focus(int index) {
    if (widget.itemCount == 0) return;
    final i = index.clamp(0, widget.itemCount - 1);
    _current = i;
    if (_nodes[i]?.context != null) {
      _node(i).requestFocus();
      return;
    }
    // La fila aún no existe: se salta hasta ella y se enfoca al construirse.
    final s = _scroll;
    if (s != null && s.hasClients) {
      s.jumpTo(_offsetFor(i, s.offset)
          .clamp(s.position.minScrollExtent, s.position.maxScrollExtent));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _current == i) _node(i).requestFocus();
    });
  }

  void _onRowFocus(int index) {
    _current = index;
    _reveal(index);
    widget.onFocusIndex?.call(index);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) {
      _repeats = 0;
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final start =
        rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
    final end =
        rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
    final previous = _horizontal ? start : LogicalKeyboardKey.arrowUp;
    final next = _horizontal ? end : LogicalKeyboardKey.arrowDown;
    if (!_horizontal && (key == start || key == end)) {
      final go = key == start ? widget.onStart : widget.onEnd;
      // Hacia fuera sin destino: al armazón (raíl) por la izquierda; por la
      // derecha no hay nada más y no debe buscarlo nadie.
      if (go == null) {
        return key == start ? KeyEventResult.ignored : KeyEventResult.handled;
      }
      if (event is KeyDownEvent) go();
      return KeyEventResult.handled;
    }
    if (_horizontal && key == start && _current == 0) {
      return KeyEventResult.ignored;
    }
    final int direction;
    var page = false;
    var cross = false;
    if (key == next) {
      direction = 1;
    } else if (key == previous) {
      direction = -1;
    } else if (_horizontal &&
        widget.onCross != null &&
        (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown)) {
      direction = key == LogicalKeyboardKey.arrowUp ? -1 : 1;
      cross = true;
    } else if (!_horizontal && _pageDown.contains(key)) {
      direction = 1;
      page = true;
    } else if (!_horizontal && _pageUp.contains(key)) {
      direction = -1;
      page = true;
    } else {
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent) {
      if (event.timeStamp > _lastMove &&
          event.timeStamp - _lastMove < _minStep) {
        return KeyEventResult.handled;
      }
      _repeats++;
    } else {
      _repeats = 0;
    }
    _lastMove = event.timeStamp;
    if (cross) {
      widget.onCross!(direction);
      return KeyEventResult.handled;
    }
    final step = page
        ? _pageRows
        : _horizontal
        ? 1
        : _repeats > 45
            ? 8
            : _repeats > 15
                ? 3
                : 1;
    final to = (_current + direction * step).clamp(0, widget.itemCount - 1);
    if (to != _current) {
      _focus(to);
    } else if (direction < 0 && event is KeyDownEvent) {
      widget.onTop?.call();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (f) => _hasFocus = f,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, box) {
        _viewport = _horizontal ? box.maxWidth : box.maxHeight;
        // Al volver a un grupo se abre donde se dejó, sin animación.
        _scroll ??= ScrollController(
          initialScrollOffset: _current == 0
              ? 0
              : _offsetFor(_current, 0).clamp(
                  0,
                  (widget.itemCount * widget.itemExtent +
                          _lead +
                          _trail -
                          _viewport)
                      .clamp(0, double.infinity)),
        );
        return ListView.builder(
          controller: _scroll,
          scrollDirection: widget.axis,
          padding: widget.padding,
          itemExtent: widget.itemExtent,
          itemCount: widget.itemCount,
          // Una pantalla por cada lado: el destino de un salto ya existe.
          cacheExtent: _viewport + widget.itemExtent,
          itemBuilder: (context, i) => _RemoteRow(
            key: ValueKey(i),
            list: this,
            index: i,
          ),
        );
      }),
    );
  }
}

class _RemoteRow extends StatefulWidget {
  const _RemoteRow({super.key, required this.list, required this.index});
  final _RemoteListState list;
  final int index;

  @override
  State<_RemoteRow> createState() => _RemoteRowState();
}

class _RemoteRowState extends State<_RemoteRow> {
  @override
  void initState() {
    super.initState();
    final l = widget.list;
    if (l.widget.autofocus && widget.index == l._current && !l._hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final node = l._node(widget.index);
        // Como `autofocus`: solo si su ámbito aún no tenía a nadie.
        if (node.enclosingScope?.focusedChild == null) node.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    // El nodo muere con su fila: con 3.000 canales no se guardan 3.000 nodos.
    widget.list._nodes.remove(widget.index)?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) {
          if (f) widget.list._onRowFocus(widget.index);
        },
        child: widget.list.widget
            .itemBuilder(context, widget.index, widget.list._node(widget.index)),
      );
}
