import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Lista que se ordena con el mando: OK coge la fila, ARRIBA y ABAJO la mueven,
/// OK la suelta y ATRÁS la devuelve a donde estaba. Al tacto, arrastrando.
class ReorderList<T> extends StatefulWidget {
  const ReorderList({
    super.key,
    required this.items,
    required this.idOf,
    required this.titleOf,
    required this.onChanged,
    this.subtitleOf,
    this.trailing,
    this.footer = const [],
    this.padding = EdgeInsets.zero,
  });

  final List<T> items;
  final String Function(T) idOf;
  final String Function(BuildContext, T) titleOf;
  final String? Function(T)? subtitleOf;

  /// Un control más en la fila, a su derecha.
  final Widget Function(BuildContext, T)? trailing;

  /// Al soltar, con el orden nuevo.
  final ValueChanged<List<T>> onChanged;

  /// Lo que va debajo, sin ordenar.
  final List<Widget> footer;
  final EdgeInsets padding;

  @override
  State<ReorderList<T>> createState() => _ReorderListState<T>();
}

class _ReorderListState<T> extends State<ReorderList<T>> {
  late List<T> _items = List.of(widget.items);
  final Map<String, FocusNode> _nodes = {};
  String? _held;
  List<T> _before = const [];

  @override
  void didUpdateWidget(ReorderList<T> old) {
    super.didUpdateWidget(old);
    if (_held == null) _items = List.of(widget.items);
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _node(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'reorder:$id'));

  void _toggle(T item) {
    final id = widget.idOf(item);
    setState(() {
      if (_held == null) {
        _held = id;
        _before = List.of(_items);
      } else {
        _held = null;
        widget.onChanged(List.of(_items));
      }
    });
    _announce(item);
  }

  void _cancel() => setState(() {
        _held = null;
        _items = List.of(_before);
        _reveal();
      });

  void _announce(T item) => SemanticsService.announce(
        context.loc.nav_reorder_held(widget.titleOf(context, item),
            _items.indexOf(item) + 1, _items.length),
        Directionality.of(context),
      );

  KeyEventResult _onKey(T item, KeyEvent event) {
    if (_held != widget.idOf(item)) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowRight => 0,
      _ => null,
    };
    if (step == null) return KeyEventResult.ignored;
    final from = _items.indexOf(item), to = from + step;
    if (event is! KeyUpEvent &&
        step != 0 &&
        to >= 0 &&
        to < _items.length) {
      setState(() => _items.insert(to, _items.removeAt(from)));
      _reveal();
      _announce(item);
    }
    return KeyEventResult.handled;
  }

  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (mounted && focused != null) {
          const RensiReveal.minimal().apply(focused);
        }
      });

  @override
  Widget build(BuildContext context) {
    final tv = ResponsiveHelper.isTenFoot(context);
    if (!tv) {
      return ReorderableListView.builder(
        padding: widget.padding,
        buildDefaultDragHandles: false,
        itemCount: _items.length,
        onReorder: (from, to) {
          setState(() => _items.insert(
              to > from ? to - 1 : to, _items.removeAt(from)));
          widget.onChanged(List.of(_items));
        },
        footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: widget.footer),
        itemBuilder: (context, i) => ReorderableDragStartListener(
          key: ValueKey(widget.idOf(_items[i])),
          index: i,
          child: _row(context, i),
        ),
      );
    }
    return PopScope<Object?>(
      canPop: _held == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _held != null) _cancel();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
        },
        child: ListView.builder(
          padding: widget.padding,
          itemCount: _items.length + widget.footer.length,
          findChildIndexCallback: (key) {
            if (key is! ValueKey<String>) return null;
            final i = _items.indexWhere((e) => widget.idOf(e) == key.value);
            return i < 0 ? null : i;
          },
          itemBuilder: (context, i) => i < _items.length
              ? KeyedSubtree(
                  key: ValueKey(widget.idOf(_items[i])),
                  child: _row(context, i),
                )
              : widget.footer[i - _items.length],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int i) {
    final item = _items[i];
    final id = widget.idOf(item);
    final held = _held == id;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final subtitle = widget.subtitleOf?.call(item);
    final body = Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
      child: Builder(builder: (context) {
        final tone = RensiTone.of(context);
        return Row(children: [
          SizedBox(
            width: 36,
            child: Text('${i + 1}',
                style: t.label.copyWith(color: tone.secondary)),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.titleOf(context, item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: tone.primary)),
                if (subtitle != null)
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.label.copyWith(color: tone.secondary)),
              ],
            ),
          ),
          Icon(held ? RensiIcons.check : RensiIcons.sort,
              size: m.iconSize, color: tone.secondary),
        ]);
      }),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: RensiSpace.s1),
      child: Row(children: [
        Expanded(
          child: RensiFocusable(
            key: ValueKey('f:reorder:$id'),
            focusNode: _node(id),
            autofocus: i == 0,
            selected: held,
            fill: held ? c.accentSoft : c.surface2,
            onPressed: () => _toggle(item),
            onKeyEvent: (_, event) => _onKey(item, event),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: m.rowHeight),
              child: body,
            ),
          ),
        ),
        if (widget.trailing != null) ...[
          const SizedBox(width: RensiSpace.s2),
          widget.trailing!(context, item),
        ],
      ]),
    );
  }
}

/// Pantalla con título, instrucción y una lista ordenable.
class ReorderPage extends StatelessWidget {
  const ReorderPage({super.key, required this.title, required this.list});

  final String title;
  final Widget Function(BuildContext context, EdgeInsets padding) list;

  @override
  Widget build(BuildContext context) => RensiScreen(
        child: SafeArea(
          bottom: false,
          child: Builder(builder: (context) {
            final t = RensiType.of(context);
            final c = RensiColors.of(context);
            final m = RensiMetrics.of(context);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                          m.marginH, m.isTv ? m.marginV : 4, m.marginH, 12),
                      child: Row(children: [
                        if (!m.isTv) ...[
                          const BackButton(),
                          const SizedBox(width: RensiSpace.s1),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.title.copyWith(color: c.text)),
                              if (m.isTv)
                                Text(context.loc.nav_reorder_hint,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.label.copyWith(color: c.text2)),
                            ],
                          ),
                        ),
                      ]),
                    ),
                    Expanded(
                      child: list(
                        context,
                        EdgeInsets.fromLTRB(
                            m.marginH, 6, m.marginH, m.marginV + 6),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      );
}
