import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';

/// Mando de una [RemoteList] desde fuera (otra columna, ATRÁS…).
class RemoteListController {
  _RemoteListState? _state;

  /// Lleva el foco a la fila recordada.
  void focus() => _state?._focus(_state!._current);

  void focusIndex(int index) => _state?._focus(index);

  /// Mueve la fila recordada sin llevarse el foco (botones de página o de ir a
  /// un número, que están en otra columna).
  void moveTo(int index) => _state?._moveTo(index);

  /// Filas enteras que caben a la vez.
  int get pageRows => _state?._pageRows ?? 1;

  int? get current => _state?._current;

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
    this.itemKey,
    this.initialKey,
    this.initialIndex = 0,
    this.autofocus = false,
    this.onFocusIndex,
    this.onMoved,
    this.onStart,
    this.onEnd,
    this.onTop,
    this.onCross,
    this.axis = Axis.vertical,
    this.padding = EdgeInsets.zero,
    this.ahead,
  });

  final int itemCount;
  final double itemExtent;

  /// Construye la fila; [node] es el nodo que debe usar su enfocable.
  final Widget Function(BuildContext context, int index, FocusNode node)
      itemBuilder;
  final RemoteListController? controller;

  /// Identidad de cada elemento. Con ella, si la lista se reordena (lo último
  /// visto pasa al principio), el foco sigue al ELEMENTO y no a la posición.
  /// Sin ella manda la posición: para listas que no se reordenan.
  final Object Function(int index)? itemKey;

  /// Dónde empezar, por identidad; si ya no está, [initialIndex].
  final Object? initialKey;
  final int initialIndex;
  final bool autofocus;
  final ValueChanged<int>? onFocusIndex;

  /// La fila recordada cambió de sitio (o de elemento) sin que nadie moviera el
  /// foco. Se avisa en plena reconstrucción: no hacer `setState` aquí.
  final ValueChanged<int>? onMoved;

  /// Tecla hacia el lado de inicio (izquierda) y de fin. Null = no se consume.
  final VoidCallback? onStart, onEnd;

  /// ARRIBA en la primera fila.
  final VoidCallback? onTop;

  /// Solo horizontal: -1 = ARRIBA, 1 = ABAJO.
  final ValueChanged<int>? onCross;
  final Axis axis;
  final EdgeInsets padding;

  /// Elementos construidos de más por cada lado; null = una pantalla y uno.
  /// Con muchos carriles a la vez, una pantalla de más duplica lo que cuesta
  /// que entre cada uno.
  final int? ahead;

  @override
  State<RemoteList> createState() => _RemoteListState();
}

class _RemoteListState extends State<RemoteList> {
  final Map<Object, FocusNode> _nodes = {};
  ScrollController? _scroll;
  late int _current = _firstIndex();
  late Object? _currentKey = _keyAt(_current);
  bool _hasFocus = false;

  /// Una pantalla de encima (ficha, reproductor) se llevó el foco de aquí: a su
  /// vuelta sigue siendo de esta lista.
  bool _covered = false;

  /// La lista cambió estando tapada: hay que recolocar el foco al volver.
  bool _restore = false;
  bool _routeCurrent = true;

  /// Elemento sin construir al que va el foco en el próximo cuadro. Entretanto
  /// la ruta que vuelve puede dárselo a un vecino: no cuenta.
  Object? _awaited;
  int _repeats = 0;

  bool get _horizontal => widget.axis == Axis.horizontal;
  double _viewport = 0;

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
    if (widget.itemCount == 0) return;
    if (old.itemExtent != widget.itemExtent) {
      // Girar o plegar: otra altura de fila, pero la misma fila arriba.
      final row = (_scroll?.hasClients ?? false)
          ? _scroll!.offset / old.itemExtent
          : null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || row == null || !_scroll!.hasClients) return;
        final p = _scroll!.position;
        p.jumpTo((row * widget.itemExtent)
            .clamp(p.minScrollExtent, p.maxScrollExtent));
      });
    }
    final key = _currentKey;
    var at = _current.clamp(0, widget.itemCount - 1);
    if (widget.itemKey != null && _keyAt(at) != key) {
      final found = _indexOf(key);
      if (found >= 0) at = found;
    }
    final now = _keyAt(at);
    if (at == _current && now == key) return;
    _current = at;
    _currentKey = now;
    widget.onMoved?.call(at);
    // Se decide ANTES de reconstruir: si la fila sale de lo construido, su nodo
    // muere y ya no se sabría que el foco estaba aquí.
    final held = _hasFocus || _covered;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!held) return _reveal(_current, jump: true);
      if (!_routeCurrent) {
        _restore = true;
        return;
      }
      _refocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && !_routeCurrent && _restore) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _restore && _routeCurrent) _refocus();
      });
    }
    _routeCurrent = current;
  }

  void _refocus() {
    _restore = false;
    _reveal(_current, jump: true);
    _focus(_current);
    // El nodo puede ser el mismo de antes, y entonces no hay aviso de foco.
    widget.onFocusIndex?.call(_current);
  }

  void _onFocusChange(bool focused) {
    _hasFocus = focused;
    _covered = !focused && ModalRoute.of(context)?.isCurrent == false;
  }

  Object? _keyAt(int i) => i < 0 || i >= widget.itemCount
      ? null
      : widget.itemKey?.call(i) ?? i;

  int _indexOf(Object? key) {
    if (widget.itemKey == null) return key is int ? key : -1;
    for (var i = 0; i < widget.itemCount; i++) {
      if (widget.itemKey!(i) == key) return i;
    }
    return -1;
  }

  int _firstIndex() {
    if (widget.itemCount == 0) return 0;
    final at = widget.initialKey == null ? -1 : _indexOf(widget.initialKey);
    return at >= 0 ? at : widget.initialIndex.clamp(0, widget.itemCount - 1);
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

  FocusNode _node(int i) => _nodeOf(_keyAt(i) ?? i);

  FocusNode _nodeOf(Object key) =>
      _nodes.putIfAbsent(key, () => FocusNode(debugLabel: 'row:$key'));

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

  void _reveal(int index, {bool jump = false}) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final p = s.position;
    final to = _offsetFor(index, p.pixels)
        .clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 0.5) return;
    final d = jump || RensiKeyRepeat.active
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
    _currentKey = _keyAt(i);
    final key = _currentKey;
    _awaited = null;
    if (_nodes[key]?.context != null) {
      _node(i).requestFocus();
      return;
    }
    // La fila aún no existe: se salta hasta ella y se enfoca al construirse.
    final s = _scroll;
    if (s != null && s.hasClients) {
      s.jumpTo(_offsetFor(i, s.offset)
          .clamp(s.position.minScrollExtent, s.position.maxScrollExtent));
    }
    _awaited = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _awaited != key) return;
      _awaited = null;
      if (_current == i) _node(i).requestFocus();
    });
  }

  void _moveTo(int index) {
    if (widget.itemCount == 0) return;
    _current = index.clamp(0, widget.itemCount - 1);
    _currentKey = _keyAt(_current);
    _reveal(_current);
    widget.onFocusIndex?.call(_current);
  }

  void _onRowFocus(int index) {
    if (_restore || _awaited != null && _keyAt(index) != _awaited) return;
    _current = index;
    _currentKey = _keyAt(index);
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
    if (RensiKeyPace.tooSoon(event)) return KeyEventResult.handled;
    _repeats = event is KeyRepeatEvent ? _repeats + 1 : 0;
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
      onFocusChange: _onFocusChange,
      onKeyEvent: _onKey,
      child: LayoutBuilder(builder: (context, box) {
        _viewport = _horizontal ? box.maxWidth : box.maxHeight;
        // Al volver a un grupo se abre donde se dejó, sin animación.
        _scroll ??= ScrollController(
          // La posición la da la fila recordada. Guardada en PageStorage, un
          // carril del Inicio heredaba la de otro.
          keepScrollOffset: false,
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
          cacheExtent: switch (widget.ahead) {
            final n? => n * widget.itemExtent,
            null => _viewport + widget.itemExtent,
          },
          findChildIndexCallback: widget.itemKey == null
              ? null
              : (key) {
                  final i = _indexOf((key as ValueKey<Object>).value);
                  return i < 0 ? null : i;
                },
          itemBuilder: (context, i) => _RemoteRow(
            key: ValueKey<Object>(_keyAt(i) ?? i),
            list: this,
            index: i,
            id: _keyAt(i) ?? i,
          ),
        );
      }),
    );
  }
}

class _RemoteRow extends StatefulWidget {
  const _RemoteRow(
      {super.key, required this.list, required this.index, required this.id});
  final _RemoteListState list;
  final int index;
  final Object id;

  @override
  State<_RemoteRow> createState() => _RemoteRowState();
}

class _RemoteRowState extends State<_RemoteRow> {
  /// Le toca el foco inicial de la lista y aún no lo ha pedido.
  bool _wantsFocus = false;

  bool get _isInitial {
    final l = widget.list;
    return l.widget.autofocus && widget.index == l._current && !l._hasFocus;
  }

  @override
  void initState() {
    super.initState();
    _wantsFocus = _isInitial;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Con un aviso o un menú encima el foco es suyo: pedirlo ahora se lo
    // quitaría (sus botones dejarían de alcanzarse con la cruceta). Se pide
    // cuando esta pantalla vuelve a estar arriba.
    if (!_wantsFocus || !(ModalRoute.isCurrentOf(context) ?? true)) return;
    _wantsFocus = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isInitial) return;
      final node = widget.list._nodeOf(widget.id);
      // Como `autofocus`: solo si su ámbito aún no tenía a nadie.
      if (node.enclosingScope?.focusedChild == null) node.requestFocus();
    });
  }

  @override
  void dispose() {
    // El nodo muere con su fila: con 3.000 canales no se guardan 3.000 nodos.
    widget.list._nodes.remove(widget.id)?.dispose();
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
            .itemBuilder(context, widget.index, widget.list._nodeOf(widget.id)),
      );
}
