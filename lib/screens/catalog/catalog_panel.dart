import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_focus_pool.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';

/// Una entrada del panel de categorías.
class CatalogPanelItem {
  const CatalogPanelItem(
    this.scope,
    this.label, {
    this.count,
    this.icon,
    this.locked = false,
  });

  /// Null: la fila que elige la fuente.
  final CatalogScope? scope;
  String get id => scope?.key ?? 'fuente';
  final String label;
  final int? count;
  final IconData? icon;
  final bool locked;
}

List<CatalogPanelItem> catalogPanelItems(
  CatalogController c,
  CatalogLabels labels,
) {
  CatalogPanelItem fixed(CatalogScopeType t, IconData icon, int? count) {
    final s = CatalogScope(t);
    return CatalogPanelItem(
      s,
      labels.scope(s, const []),
      icon: icon,
      count: count,
    );
  }

  return [
    if (c.playlists.length > 1)
      CatalogPanelItem(null, labels.source(c), icon: RensiIcons.source),
    fixed(
      CatalogScopeType.continueWatching,
      RensiIcons.play,
      c.personalCounts[CatalogScopeType.continueWatching],
    ),
    fixed(
      CatalogScopeType.myList,
      RensiIcons.myList,
      c.personalCounts[CatalogScopeType.myList],
    ),
    fixed(
      CatalogScopeType.recent,
      RensiIcons.add,
      math.min(c.allCount, CatalogController.recentLimit),
    ),
    fixed(CatalogScopeType.all, RensiIcons.viewGrid, c.allCount),
    fixed(
      CatalogScopeType.history,
      RensiIcons.history,
      c.personalCounts[CatalogScopeType.history],
    ),
    for (final x in c.categories)
      CatalogPanelItem(
        CatalogScope.category(x.id),
        x.name,
        count: x.count,
        locked: c.isLocked(x.id),
      ),
  ];
}

/// Panel de categorías de TV y tableta. Enfocar una categoría la previsualiza
/// ([onFocused]); OK o el lado de la rejilla entran en ella ([onEnter]).
class CatalogPanel extends StatefulWidget {
  const CatalogPanel({
    super.key,
    required this.controller,
    required this.series,
    required this.current,
    required this.onFocused,
    required this.onEnter,
    this.touch = false,
  });

  final CatalogController controller;
  final bool series;
  final CatalogScope current;
  final ValueChanged<CatalogPanelItem> onFocused, onEnter;

  /// Panel fijo de tableta: se toca, no se navega.
  final bool touch;

  @override
  State<CatalogPanel> createState() => CatalogPanelState();
}

class CatalogPanelState extends State<CatalogPanel> {
  final CatalogFocusPool _pool = CatalogFocusPool('categorías');
  ScrollController? _scroll;
  int _index = 0;
  double _extent = 44;
  double _viewport = 0;
  List<CatalogPanelItem> _items = const [];

  @override
  void dispose() {
    _scroll?.dispose();
    _pool.dispose();
    super.dispose();
  }

  int _indexOf(CatalogScope s) =>
      math.max(0, _items.indexWhere((i) => i.scope == s));

  /// Pone el foco en la categoría que se está viendo.
  void focusCurrent() => _focus(_indexOf(widget.current));

  void _focus(int index) {
    _index = index.clamp(0, _items.length - 1);
    final s = _scroll;
    if (s != null && s.hasClients) {
      // Con una fila de margen, para que se vea que la lista sigue.
      final top = (_index - 1) * _extent;
      final bottom = (_index + 2) * _extent - _viewport;
      final to =
          (s.offset > top
                  ? top
                  : s.offset < bottom
                  ? bottom
                  : s.offset)
              .clamp(0.0, s.position.maxScrollExtent);
      if (to != s.offset) s.jumpTo(to);
    }
    if (_pool.request(_index)) return;
    final i = _index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _index == i) _pool.request(i);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final page = math.max(1, _viewport ~/ _extent - 1);
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.channelUp || LogicalKeyboardKey.pageUp => -page,
      LogicalKeyboardKey.channelDown || LogicalKeyboardKey.pageDown => page,
      _ => 0,
    };
    if (step != 0) {
      final next = (_index + step).clamp(0, _items.length - 1);
      if (next != _index) _focus(next);
      return KeyEventResult.handled;
    }
    final toGrid = rtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    if (event.logicalKey == toGrid) {
      if (event is KeyDownEvent) {
        // Hacia la rejilla desde la fuente: a lo que ya se está viendo.
        final item = _items[_index];
        widget.onEnter(
            item.scope == null ? _items[_indexOf(widget.current)] : item);
      }
      return KeyEventResult.handled;
    }
    // El lado del raíl NO se consume: lo resuelve el armazón.
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final labels = CatalogLabels(context, series: widget.series);
    _items = catalogPanelItems(widget.controller, labels);
    _extent = m.isTv ? m.rowHeight : 48;
    return Material(
      color: c.surface,
      child: LayoutBuilder(
        builder: (context, box) {
          _viewport = box.maxHeight - 2 * m.marginV;
          final at = _indexOf(widget.current);
          _scroll ??= ScrollController(
            initialScrollOffset: math.max(
              0,
              math.min((at - 3) * _extent, _items.length * _extent - _viewport),
            ),
          );
          return Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onKey,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: m.marginV),
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.zero,
                itemExtent: _extent,
                itemCount: _items.length,
                itemBuilder: (context, i) {
                  final item = _items[i];
                  return RensiListRow(
                    key: ValueKey('f:categorias:${item.id}'),
                    focusNode: _pool.nodeAt(i),
                    title: item.label,
                    touchTitleLines: 1,
                    icon: item.locked ? RensiIcons.lock : item.icon,
                    value: item.locked || item.count == null
                        ? null
                        : labels.number(item.count!),
                    selected: item.scope == widget.current,
                    reveal: const RensiReveal.none(),
                    onFocusChange: (f) {
                      if (!f || widget.touch) return;
                      _index = i;
                      widget.onFocused(item);
                    },
                    onPressed: () => widget.onEnter(item),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
