import 'package:flutter/material.dart';

/// Recuerda, por IDENTIFICADOR, qué elemento de un grupo (carril, columna,
/// rejilla) tuvo el foco por última vez. Al volver a entrar en el grupo con la
/// cruceta, el foco cae ahí en vez de en el más cercano.
///
/// Cada elemento va dentro de un [RensiFocusMemorySlot]. Funciona con
/// `RensiTraversalPolicy` (incluida en `RensiScreen`). `RensiCarousel` ya lo
/// trae puesto.
class RensiFocusMemory extends StatefulWidget {
  const RensiFocusMemory({super.key, required this.id, required this.child});

  /// Identificador estable del grupo, p. ej. `'inicio:continuar'`.
  final Object id;
  final Widget child;

  static final Map<Object, Object> _last = {};

  /// Último elemento enfocado del grupo [id] (para guardarlo o restaurarlo).
  static Object? lastOf(Object id) => _last[id];
  static void remember(Object id, Object itemId) => _last[id] = itemId;
  static void forget(Object id) => _last.remove(id);

  @override
  State<RensiFocusMemory> createState() => _RensiFocusMemoryState();

  /// A dónde debe ir el foco que se dirigía a [node]: si entra desde fuera del
  /// grupo, al elemento recordado; si no, al propio [node].
  static FocusNode redirect(FocusNode node) {
    final target =
        node.context?.findAncestorStateOfType<_RensiFocusMemoryState>();
    if (target == null) return node;
    final from = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<_RensiFocusMemoryState>();
    if (identical(from, target)) return node;
    final slot = target._slots[_last[target.widget.id]];
    if (slot == null || slot.context == null) return node;
    for (final d in slot.traversalDescendants) {
      if (d.canRequestFocus) return d;
    }
    return node;
  }
}

class _RensiFocusMemoryState extends State<RensiFocusMemory> {
  final Map<Object, FocusNode> _slots = {};

  @override
  Widget build(BuildContext context) => widget.child;
}

class RensiFocusMemorySlot extends StatefulWidget {
  const RensiFocusMemorySlot({
    super.key,
    required this.itemId,
    required this.child,
    this.onFocusChange,
  });

  final Object itemId;
  final Widget child;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<RensiFocusMemorySlot> createState() => _RensiFocusMemorySlotState();
}

class _RensiFocusMemorySlotState extends State<RensiFocusMemorySlot> {
  final FocusNode _node = FocusNode(
      debugLabel: 'memoria', canRequestFocus: false, skipTraversal: true);
  _RensiFocusMemoryState? _group;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _group = context.findAncestorStateOfType<_RensiFocusMemoryState>();
    _group?._slots[widget.itemId] = _node;
  }

  @override
  void didUpdateWidget(RensiFocusMemorySlot old) {
    super.didUpdateWidget(old);
    if (old.itemId != widget.itemId) {
      _unregister(old.itemId);
      _group?._slots[widget.itemId] = _node;
    }
  }

  void _unregister(Object id) {
    if (identical(_group?._slots[id], _node)) _group!._slots.remove(id);
  }

  @override
  void dispose() {
    _unregister(widget.itemId);
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _node,
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          final group = _group;
          if (focused && group != null) {
            RensiFocusMemory._last[group.widget.id] = widget.itemId;
          }
          widget.onFocusChange?.call(focused);
        },
        child: widget.child,
      );
}
