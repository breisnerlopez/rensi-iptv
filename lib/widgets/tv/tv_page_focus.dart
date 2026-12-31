import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

/// Moves the focus by code, not by arrow.
///
/// The directional policy remembers the arrow presses that led to the current
/// control and undoes them when the direction is reversed. A plain
/// `requestFocus()` leaves that memory in place, so the next UP or DOWN returned
/// to where the arrows had been instead of moving from here.
void focusAfresh(FocusNode node) {
  final context = node.context;
  final scope = node.nearestScope;
  if (context != null && scope != null) {
    FocusTraversalGroup.maybeOf(context)?.invalidateScopeData(scope);
  }
  node.requestFocus();
}

/// Focus behaviour of a long page of controls (settings and its sub-pages)
/// driven with a remote. A pass-through everywhere but on a television.
///
///  * **Entry.** Focus arriving from outside (the rail) lands on the control
///    that was last used here, or on the first one. Geometry alone dropped it
///    halfway down the page, level with the rail item, and nothing hinted that
///    there were controls above.
///  * **Visibility.** Whatever takes the focus is scrolled clear of the overscan
///    margin; the first and last controls also bring the headings around them.
///  * **Edges.** UP on the first control and DOWN on the last one stay put,
///    unless there is something straight above or below (an app bar action).
///    The traversal policy would otherwise look anywhere on screen and throw the
///    focus into the rail.
///  * **Recovery.** When the focused control disappears (its action removed it)
///    the nearest one takes over. Left alone, the focus falls to the root and
///    the remote goes dead.
///
/// Nested inside another [TvPageFocus] it does nothing: the outer one rules.
class TvPageFocus extends StatefulWidget {
  const TvPageFocus({super.key, required this.child, this.autofocus = false});

  final Widget child;

  /// Focus the first control as soon as the page appears, unless something else
  /// on screen (the rail beside it) already has the focus.
  final bool autofocus;

  @override
  State<TvPageFocus> createState() => _TvPageFocusState();
}

class _TvPageFocusState extends State<TvPageFocus> {
  final _observer = FocusNode(
    debugLabel: 'tv-page',
    canRequestFocus: false,
    skipTraversal: true,
  );

  bool _enabled = false;
  _TvPageFocusState? _outer;
  bool _inside = false;
  FocusNode? _last;
  double _lastY = 0;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onPrimaryChange);
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_outer != null) {
          // This part finished loading after the page itself was entered.
          _outer!._claim();
          return;
        }
        if (!_enabled || !_routeIsCurrent) return;
        // Asks the scope, not the manager: while a route is being pushed the
        // manager still reports the button that opened it.
        if (_observer.nearestScope?.focusedChild != null) return;
        final first = _stops().firstOrNull;
        if (first != null) focusAfresh(first);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _outer = context.findAncestorStateOfType<_TvPageFocusState>();
    _enabled = ResponsiveHelper.isTenFoot(context) && _outer == null;
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onPrimaryChange);
    _observer.dispose();
    super.dispose();
  }

  bool get _routeIsCurrent => ModalRoute.of(context)?.isCurrent ?? true;

  /// Every reachable control, top to bottom.
  List<FocusNode> _stops() {
    final nodes = _observer.traversalDescendants
        .where((n) => n is! FocusScopeNode && n.context != null)
        .toList();
    final rects = {for (final n in nodes) n: n.rect};
    nodes.sort((a, b) {
      final dy = rects[a]!.top.compareTo(rects[b]!.top);
      return dy != 0 ? dy : rects[a]!.left.compareTo(rects[b]!.left);
    });
    return nodes;
  }

  bool _isStop(FocusNode? node) =>
      node != null &&
      node.context != null &&
      node.canRequestFocus &&
      node.ancestors.contains(_observer);

  /// Takes the focus when it was handed to the scope around this page as a whole
  /// (a shell that gives each section its own scope) and nothing in it holds it.
  void _claim() {
    final scope = _observer.nearestScope;
    if (!mounted ||
        !_enabled ||
        scope == null ||
        !scope.hasPrimaryFocus ||
        !_routeIsCurrent) {
      return;
    }
    final target = _isStop(_last) ? _last : _stops().firstOrNull;
    if (target != null) focusAfresh(target);
  }

  void _onPrimaryChange() {
    if (!mounted || !_enabled) return;
    final primary = FocusManager.instance.primaryFocus;

    if (primary != null &&
        primary is! FocusScopeNode &&
        primary.ancestors.contains(_observer)) {
      if (!_inside) {
        _inside = true;
        final target = _isStop(_last) ? _last! : _stops().firstOrNull;
        if (target != null && target != primary) {
          focusAfresh(target); // notifies again, with the right control
          return;
        }
      }
      _last = primary;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(primary));
      return;
    }

    if (!_inside) {
      if (primary is FocusScopeNode && primary == _observer.nearestScope) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _claim());
        WidgetsBinding.instance.scheduleFrame();
      }
      return;
    }
    if (primary == null || primary is FocusScopeNode) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _recover());
      WidgetsBinding.instance.scheduleFrame();
    } else {
      _inside = false;
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!_enabled || event is KeyUpEvent) return KeyEventResult.ignored;
    final down = event.logicalKey == LogicalKeyboardKey.arrowDown;
    if (!down && event.logicalKey != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final current = FocusManager.instance.primaryFocus;
    if (current == null || current.context == null) {
      return KeyEventResult.ignored;
    }
    final from = current.rect;
    bool beyond(Rect r) => down
        ? r.center.dy >= from.bottom
        : r.center.dy <= from.top;
    if (_stops().any((n) => beyond(n.rect))) return KeyEventResult.ignored;

    final page = _observer.rect;
    final outside = current.nearestScope?.traversalDescendants.any((n) =>
            n.context != null &&
            !n.ancestors.contains(_observer) &&
            beyond(n.rect) &&
            n.rect.right > page.left &&
            n.rect.left < page.right) ??
        false;
    if (outside) return KeyEventResult.ignored;

    // Nothing further to focus; show whatever page is left.
    final position =
        Scrollable.maybeOf(current.context!, axis: Axis.vertical)?.position;
    if (position != null) {
      final edge = down ? position.maxScrollExtent : position.minScrollExtent;
      if ((position.pixels - edge).abs() > 1 &&
          (position.pixels - edge).abs() < position.viewportDimension) {
        position.animateTo(edge,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut);
      }
    }
    return KeyEventResult.handled;
  }

  /// Position within the page, whatever the current scroll offset.
  double _contentY(FocusNode node) =>
      node.rect.center.dy +
      (Scrollable.maybeOf(node.context!, axis: Axis.vertical)
              ?.position
              .pixels ??
          0);

  void _recover() {
    if (!mounted || !_inside) return;
    if (!_routeIsCurrent) {
      _inside = false; // a dialog or a page opened on top
      return;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary is! FocusScopeNode) return;
    if (_isStop(_last)) {
      focusAfresh(_last!);
      return;
    }
    FocusNode? nearest;
    var best = double.infinity;
    for (final n in _stops()) {
      final distance = (_contentY(n) - _lastY).abs();
      if (distance < best) {
        best = distance;
        nearest = n;
      }
    }
    if (nearest != null) focusAfresh(nearest);
  }

  void _reveal(FocusNode node) {
    if (!mounted || !node.hasFocus || node.context == null) return;
    _lastY = _contentY(node);
    final target = node.context!;
    final scrollable = Scrollable.maybeOf(target, axis: Axis.vertical);
    if (scrollable != null) {
      final position = scrollable.position;
      final stops = _stops();
      final edge = node == stops.firstOrNull
          ? position.minScrollExtent
          : node == stops.lastOrNull
              ? position.maxScrollExtent
              : null;
      // Less than a panel away: otherwise the heading would scroll into view
      // and the control itself out of it.
      if (edge != null &&
          (position.pixels - edge).abs() < position.viewportDimension * 0.5) {
        if (position.pixels != edge) {
          position.animateTo(edge,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut);
        }
        return;
      }
    }
    final margin = math.max(27.0,
            MediaQuery.sizeOf(context).height *
                ResponsiveHelper.overscanFraction) +
        16;
    FocusReveal.reveal(target, margin: EdgeInsets.symmetric(vertical: margin));
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _observer,
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: widget.child,
      );
}

/// Makes a block of plain information a focus stop on a television.
///
/// A remote scrolls by moving the focus, so text below the last control of a
/// page could never be brought into view.
class TvReadable extends StatelessWidget {
  const TvReadable({
    super.key,
    required this.child,
    this.focusNode,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
  }) : _tinted = false;

  /// For a row inside a list or card: tints it like the actionable rows around
  /// it instead of drawing a ring, which would also inset it from them.
  const TvReadable.row({super.key, required this.child, this.focusNode})
      : borderRadius = BorderRadius.zero,
        _tinted = true;

  final Widget child;
  final FocusNode? focusNode;
  final BorderRadius borderRadius;
  final bool _tinted;

  @override
  Widget build(BuildContext context) {
    if (!ResponsiveHelper.isTenFoot(context)) return child;
    if (_tinted) {
      return Focus(
        focusNode: focusNode,
        child: Builder(
          builder: (context) => ColoredBox(
            color: Focus.of(context).hasPrimaryFocus
                ? Theme.of(context).focusColor
                : Colors.transparent,
            child: child,
          ),
        ),
      );
    }
    return FocusHighlight(
      scale: 1,
      borderRadius: borderRadius,
      child: Focus(focusNode: focusNode, child: child),
    );
  }
}
