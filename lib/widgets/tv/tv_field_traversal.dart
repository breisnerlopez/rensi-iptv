import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';

/// What a [TvFieldTraversal.editOnOk] builder must hand to its text field.
class TvFieldHandle {
  const TvFieldHandle({
    required this.focusNode,
    required this.readOnly,
    required this.onTap,
    required this.onEditingComplete,
  });

  final FocusNode focusNode;

  /// True on a television until the viewer presses OK. A read-only field takes
  /// focus (and shows the ring) without opening the system keyboard.
  final bool readOnly;

  /// Lets an air-mouse / touch tap start editing like OK does. Null off TV.
  final VoidCallback? onTap;

  /// Closes the keyboard but keeps the focus, instead of the stock behaviour
  /// (unfocus on "done", blind `nextFocus()` on "next"). Null off TV.
  final VoidCallback? onEditingComplete;
}

/// Makes a text field usable with a D-pad on a 10-foot screen.
///
/// Three things break a stock text field with an Android TV remote:
///  1. Taking focus opens the system keyboard, which covers half the panel and
///     swallows every following key: merely scrolling past a field traps you.
///  2. Inside an `EditableText` the arrows edit text. Up/down never leave it:
///     even an explicit `DirectionalFocusIntent` is discarded there, because
///     its `ignoreTextFields` defaults to true.
///  3. When the keyboard closes the field is unfocused, so the next key press
///     lands wherever the traversal policy recomputes from the scope.
///
/// [TvFieldTraversal.editOnOk] solves all three with an explicit edit mode: the
/// field is a plain focusable row until OK, and closing the keyboard — by BACK,
/// by the keyboard's own action key, or by the system — always returns to that
/// same row.
///
/// The default constructor gives a stock `TextField` the same behaviour without
/// any wiring: on a television the field itself is kept out of the focus tree
/// and a row around it takes the focus (and draws the ring) until OK. Prefer
/// [TvFieldTraversal.editOnOk] in forms, where the screen drives the nodes.
class TvFieldTraversal extends StatefulWidget {
  const TvFieldTraversal({super.key, required Widget this.child})
      : builder = null,
        focusNode = null,
        upNode = null,
        downNode = null,
        trailingNodes = const [];

  const TvFieldTraversal.editOnOk({
    super.key,
    required Widget Function(BuildContext context, TvFieldHandle field)
        this.builder,
    this.focusNode,
    this.upNode,
    this.downNode,
    this.trailingNodes = const [],
  }) : child = null;

  /// A text field, used as is. Its own `autofocus` is honoured by the row.
  final Widget? child;
  final Widget Function(BuildContext context, TvFieldHandle field)? builder;

  /// The field's node when the screen needs to drive it; otherwise one is
  /// created internally.
  final FocusNode? focusNode;

  /// Where up/down go when geometry would pick the wrong neighbour (e.g. a row
  /// with several options next to the field). Null = the nearest one.
  final FocusNode? upNode;
  final FocusNode? downNode;

  /// Buttons inside the field (paste, reveal password), in reading order. On a
  /// television they leave the up/down path and are reached only by moving
  /// sideways from the field.
  final List<FocusNode> trailingNodes;

  static final Set<_TvFieldTraversalState> _mounted = {};
  static bool _backJustHandled = false;

  /// True when the BACK being dispatched belongs to a text field.
  ///
  /// Flutter reports a vetoed pop to EVERY `PopScope` of the route, so a scope
  /// that acts on BACK (the exit confirmation) must ask before reacting. Safe
  /// in either notification order.
  static bool get ownsBack =>
      _backJustHandled || _mounted.any((s) => s._interceptsBack);

  @override
  State<TvFieldTraversal> createState() => _TvFieldTraversalState();
}

class _TvFieldTraversalState extends State<TvFieldTraversal>
    with WidgetsBindingObserver {
  FocusNode? _ownNode;

  /// What the remote focuses: the field itself with [TvFieldTraversal.editOnOk],
  /// the row around it with the default constructor on a television.
  FocusNode get _node =>
      widget.focusNode ??
      (_ownNode ??= FocusNode(debugLabel: 'tv-field'));

  bool get _editOnOk => widget.builder != null;

  bool _tv = false;
  bool _remote = false;

  /// Focus is somewhere inside this widget (field or trailing button).
  bool _hasFocus = false;

  /// The keyboard was opened with OK and has not been closed.
  bool _editing = false;

  /// BACK was consumed here and has not been released. A held key must not
  /// close the keyboard AND leave the screen with its auto-repeat.
  bool _backHeld = false;

  /// The keyboard reported a height during this edit.
  bool _sawKeyboard = false;

  /// The system just hid the keyboard. Some devices also forward that same
  /// BACK to the app; it must not leave the screen.
  bool _justClosed = false;
  Timer? _justClosedTimer;

  bool get _interceptsBack =>
      _tv &&
      (_justClosed || (_remote ? _editing : _hasFocus));

  @override
  void initState() {
    super.initState();
    TvFieldTraversal._mounted.add(this);
    WidgetsBinding.instance.addObserver(this);
    _node.addListener(_onNodeChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tv = ResponsiveHelper.isDesktopOrTV(context);
    // Tablets and desktop windows also get the wide layout, but they have
    // touch or a physical keyboard: there a field must edit straight away.
    _remote = ResponsiveHelper.isTenFoot(context);
    _syncTrailing();
  }

  @override
  void didUpdateWidget(TvFieldTraversal old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownNode)?.removeListener(_onNodeChange);
      _node.addListener(_onNodeChange);
    }
    _syncTrailing();
  }

  void _syncTrailing() {
    for (final n in widget.trailingNodes) {
      n.skipTraversal = _remote;
    }
  }

  @override
  void dispose() {
    TvFieldTraversal._mounted.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    _justClosedTimer?.cancel();
    _node.removeListener(_onNodeChange);
    _ownNode?.dispose();
    super.dispose();
  }

  // --- Edit mode -----------------------------------------------------------

  /// The text input being driven, wherever it sits below this widget.
  EditableTextState? _findEditable() {
    if (_editOnOk) {
      return _node.context?.findAncestorStateOfType<EditableTextState>();
    }
    EditableTextState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is EditableTextState) {
        found = e.state as EditableTextState;
      } else {
        e.visitChildren(visit);
      }
    }

    context.visitChildElements(visit);
    return found;
  }

  void _startEditing() {
    if (!_node.hasFocus) _node.requestFocus();
    if (!_editing) {
      setState(() {
        _editing = true;
        _sawKeyboard = false;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_editing) return;
      // Also re-shows a keyboard the system hid without telling us.
      _findEditable()?.requestKeyboard();
      _reveal();
    });
  }

  void _stopEditing({bool closedBySystem = false}) {
    if (!_editing) return;
    // The field is about to leave the focus tree; claim the focus for its row
    // first or it would fall back to whatever was focused before.
    if (!_editOnOk && _node.hasFocus) _node.requestFocus();
    setState(() {
      _editing = false;
      if (closedBySystem) _justClosed = true;
    });
    if (closedBySystem) {
      _justClosedTimer?.cancel();
      _justClosedTimer = Timer(const Duration(milliseconds: 400), () {
        if (mounted) setState(() => _justClosed = false);
      });
    }
  }

  void _onNodeChange() {
    if (!mounted) return;
    if (_node.hasFocus) {
      if (_remote) {
        // Focus can also arrive by requestFocus() (keyboard "next"), which
        // scrolls nothing by itself.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _node.hasFocus && !_editing) {
            FocusReveal.reveal(context,
                margin: const EdgeInsets.fromLTRB(0, 40, 0, 27));
          }
        });
      }
      return;
    }
    if (!_editing) return;
    _stopEditing();
    // Closing the input connection makes EditableText unfocus itself. If
    // nothing else claimed the focus, it belongs here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null || primary is FocusScopeNode) _node.requestFocus();
    });
  }

  @override
  void didChangeMetrics() {
    if (!_editing || !mounted) return;
    final open = View.of(context).viewInsets.bottom > 0;
    if (!open && _sawKeyboard) {
      _stopEditing(closedBySystem: true);
      return;
    }
    if (open) {
      _sawKeyboard = true;
      // The viewport shrinks in the coming frame; place the field after it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _editing) _reveal();
      });
    }
  }

  /// Puts the field in the upper part of the viewport: not every TV keyboard
  /// reports its height, so "just inside the visible area" may be under it.
  void _reveal() {
    if (Scrollable.maybeOf(context) == null) return;
    Scrollable.ensureVisible(context, alignment: 0.2);
  }

  // --- D-pad ---------------------------------------------------------------

  void _move(TraversalDirection direction) {
    final explicit = switch (direction) {
      TraversalDirection.up => widget.upNode,
      TraversalDirection.down => widget.downNode,
      _ => null,
    };
    if (explicit != null && explicit.canRequestFocus) {
      explicit.requestFocus();
      return;
    }
    final from = _editOnOk ? _node : FocusManager.instance.primaryFocus;
    if (from == null) return;
    // From a trailing button, travel as if from its field; otherwise the
    // nearest thing "below" the button is the very field that contains it.
    // Always from here: the focus often reaches a field by code (keyboard
    // "next", a rejected value), and a stale arrow history would send it back.
    focusAfresh(from);
    from.focusInDirection(direction);
  }

  /// Sideways travel between the field and its trailing buttons.
  KeyEventResult _moveSideways(TraversalDirection direction) {
    final forward = (direction == TraversalDirection.right) ==
        (Directionality.of(context) == TextDirection.ltr);
    final stops = <FocusNode>[_node, ...widget.trailingNodes];
    final at = stops.indexWhere((n) => n.hasPrimaryFocus);
    if (at == -1) return KeyEventResult.ignored;
    if (at == 0 && _editing) {
      // The arrows move the caret; only leave the field past the end of it.
      final value = _findEditable()?.textEditingValue;
      final atEnd = value != null &&
          value.selection.isCollapsed &&
          value.selection.end >= value.text.length;
      if (!forward || !atEnd || stops.length == 1) {
        return KeyEventResult.ignored;
      }
    }
    final to = at + (forward ? 1 : -1);
    if (to >= 0 && to < stops.length) {
      stops[to].requestFocus();
    } else {
      _move(direction);
    }
    return KeyEventResult.handled;
  }

  static final _backKeys = {
    LogicalKeyboardKey.escape,
    LogicalKeyboardKey.goBack,
    LogicalKeyboardKey.browserBack,
  };
  static final _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (_backHeld && _backKeys.contains(key) && event is! KeyDownEvent) {
      if (event is KeyUpEvent) _backHeld = false;
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent || !_hasFocus) return KeyEventResult.ignored;

    if (_backKeys.contains(key)) {
      if (event is! KeyDownEvent || !_interceptsBack) {
        return KeyEventResult.ignored;
      }
      _backHeld = true;
      _handleBack();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _move(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _move(TraversalDirection.up);
      return KeyEventResult.handled;
    }
    if (!_remote) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.arrowRight) {
      return _moveSideways(TraversalDirection.right);
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      return _moveSideways(TraversalDirection.left);
    }
    if (_okKeys.contains(key) &&
        (_node.hasPrimaryFocus || (!_editOnOk && _editing))) {
      // While editing, Enter belongs to the keyboard ("next" / "done").
      if (_editing && key != LogicalKeyboardKey.select) {
        return KeyEventResult.ignored;
      }
      // Ignore auto-repeat: the OK that opened this screen may still be held.
      if (event is KeyDownEvent) _startEditing();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleBack() {
    TvFieldTraversal._backJustHandled = true;
    scheduleMicrotask(() => TvFieldTraversal._backJustHandled = false);
    if (_justClosed) return; // same press that closed the keyboard
    if (_remote) {
      _stopEditing();
      return;
    }
    // Move from the field itself. Unfocusing first made the policy start over
    // from the scope, so the focus could land on any field of the form.
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return;
    if (!node.focusInDirection(TraversalDirection.down) &&
        !node.focusInDirection(TraversalDirection.up)) {
      node.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = _remote && !_editing;
    final field = _editOnOk
        ? widget.builder!(
            context,
            TvFieldHandle(
              focusNode: _node,
              readOnly: locked,
              onTap: _remote ? _startEditing : null,
              onEditingComplete: _remote ? _stopEditing : null,
            ),
          )
        : (_remote ? _buildRow(context, widget.child!) : widget.child!);

    // Phones keep stock behaviour: there the caret keys matter and there is no
    // D-pad to rescue.
    if (!_tv) return field;

    // Only intercept the route pop while there is a keyboard to close (or a
    // field to escape), so BACK behaves normally everywhere else.
    return PopScope(
      canPop: !_interceptsBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _interceptsBack) _handleBack();
      },
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (!focused) _backHeld = false;
          if (focused != _hasFocus) setState(() => _hasFocus = focused);
        },
        onKeyEvent: _onKey,
        child: field,
      ),
    );
  }

  /// A stock field that waits for OK: the row holds the focus, the field is
  /// unfocusable (and deaf to taps) until editing starts.
  Widget _buildRow(BuildContext context, Widget child) {
    final theme = Theme.of(context);
    final ring =
        AppThemes.focusRing(theme.brightness, theme.colorScheme.primary);
    return Focus(
      focusNode: _node,
      autofocus: child is TextField && child.autofocus,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _editing ? null : _startEditing,
        child: ListenableBuilder(
          listenable: _node,
          builder: (context, inner) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  width: 3,
                  color: _node.hasPrimaryFocus ? ring : Colors.transparent,
                ),
              ),
            ),
            child: inner,
          ),
          child: ExcludeFocus(
            excluding: !_editing,
            child: AbsorbPointer(
              absorbing: !_editing,
              // El anillo va por dentro del borde: que no pise el texto ni el
              // contador.
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: RensiSpace.s2, vertical: RensiSpace.s1),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
