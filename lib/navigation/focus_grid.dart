import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

/// Rejilla que recuerda el ELEMENTO enfocado, no su posición.
///
/// Lo que se acaba de ver pasa al principio y lo que se quita desaparece: el
/// foco sigue a su tarjeta y, si ya no está, pasa a la que ocupa su sitio. Con
/// otra pantalla encima espera a que se cierre.
class FocusGrid extends StatefulWidget {
  const FocusGrid({
    super.key,
    required this.keys,
    required this.columns,
    required this.rowExtent,
    required this.itemBuilder,
    this.gap = 0,
    this.padding = EdgeInsets.zero,
    this.autofocus = true,
    this.claimsFocus,
  });

  /// Identidad de cada tarjeta, sin repetidos.
  final List<String> keys;
  final int columns;
  final double rowExtent, gap;
  final EdgeInsets padding;
  final bool autofocus;

  /// Mientras sea cierto, la primera tarjeta le quita el foco a lo que lo tenga
  /// en esta pantalla (al entrar suele ser el primer botón de arriba). Debe
  /// dejar de serlo en cuanto el usuario pulse algo.
  final bool Function()? claimsFocus;
  final Widget Function(BuildContext context, int index, FocusNode node)
      itemBuilder;

  @override
  State<FocusGrid> createState() => _FocusGridState();
}

class _FocusGridState extends State<FocusGrid> {
  final ScrollController _scroll = ScrollController();
  final Map<String, FocusNode> _nodes = {};
  String? _key;
  int _index = 0;

  /// Tarjeta a la que hay que devolver el foco.
  String? _target;
  bool _hasFocus = false, _covered = false, _restore = false;
  bool _routeCurrent = true;

  FocusScopeNode? _scope;

  /// El foco entra en la pantalla antes o después que las tarjetas.
  void _claim() {
    if (_key != null || !(widget.claimsFocus?.call() ?? false)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _key != null || !(_scope?.hasFocus ?? false)) return;
      if (widget.claimsFocus!()) _nodes[widget.keys.first]?.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didUpdateWidget(FocusGrid old) {
    super.didUpdateWidget(old);
    final key = _key;
    if (key == null || widget.keys.isEmpty) return;
    final at = widget.keys.indexOf(key);
    if (at == _index) return;
    _index = at >= 0 ? at : _index.clamp(0, widget.keys.length - 1);
    _key = widget.keys[_index];
    if (!_hasFocus && !_covered) return;
    // Aparte: al desaparecer la tarjeta, Flutter lleva el foco a la anterior y
    // eso cambia `_key` antes de que nos toque.
    _target = _key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _routeCurrent ? _refocus() : _restore = true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = FocusScope.of(context);
    if (scope != _scope) {
      _scope?.removeListener(_claim);
      _scope = scope..addListener(_claim);
      _claim();
    }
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
    final target = _target;
    final index = target == null ? -1 : widget.keys.indexOf(target);
    if (index < 0) return;
    if (_nodes[target]?.context == null && _scroll.hasClients) {
      final p = _scroll.position;
      p.jumpTo((index ~/ widget.columns * (widget.rowExtent + widget.gap))
          .clamp(p.minScrollExtent, p.maxScrollExtent));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_routeCurrent) return;
      final node = _nodes[target]?..requestFocus();
      final cell = node?.context;
      if (cell != null) const RensiReveal.minimal().apply(cell);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _scope?.removeListener(_claim);
    _scroll.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) {
          _hasFocus = f;
          _covered = !f && ModalRoute.of(context)?.isCurrent == false;
        },
        child: GridView.builder(
          controller: _scroll,
          padding: widget.padding,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: widget.columns,
            mainAxisExtent: widget.rowExtent,
            mainAxisSpacing: widget.gap,
          ),
          itemCount: widget.keys.length,
          findChildIndexCallback: (key) {
            final i = widget.keys.indexOf((key as ValueKey<String>).value);
            return i < 0 ? null : i;
          },
          itemBuilder: (context, i) =>
              _Cell(key: ValueKey(widget.keys[i]), grid: this, index: i),
        ),
      );
}

class _Cell extends StatefulWidget {
  const _Cell({super.key, required this.grid, required this.index});
  final _FocusGridState grid;
  final int index;

  @override
  State<_Cell> createState() => _CellState();
}

class _CellState extends State<_Cell> {
  late final String _id = (widget.key! as ValueKey<String>).value;
  late final FocusNode _node =
      widget.grid._nodes.putIfAbsent(_id, () => FocusNode(debugLabel: _id));

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocus);
    final grid = widget.grid;
    if (grid.widget.autofocus && grid._key == null && widget.index == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Solo si nadie tiene el foco en esta pantalla.
        if (!mounted) return;
        final scope = FocusScope.of(context);
        if (scope.focusedChild == null && !_node.hasFocus) {
          scope.autofocus(_node);
        }
      });
    }
  }

  void _onFocus() {
    if (!_node.hasFocus) return;
    widget.grid
      .._key = _id
      .._index = widget.index;
  }

  @override
  void dispose() {
    _node.removeListener(_onFocus);
    widget.grid._nodes.remove(_id);
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.grid.widget.itemBuilder(context, widget.index, _node);
}
