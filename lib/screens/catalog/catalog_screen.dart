import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmark.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/mobile/section_categories.dart';
import 'package:rensi_iptv/navigation/mobile/share_title.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/screens/catalog/catalog_card.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_filter_panel.dart';
import 'package:rensi_iptv/screens/catalog/catalog_grid.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';
import 'package:rensi_iptv/screens/catalog/catalog_letters.dart';
import 'package:rensi_iptv/screens/catalog/catalog_panel.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Qué catálogo muestra una [CatalogScreen].
enum CatalogKind { movies, series }

enum _TileAction { list, letter, watched, share }

/// Catálogo de primer nivel («Películas» o «Series»).
///
/// Contrato para quien lo monta: es CONTENIDO de sección, sin `Scaffold` ni
/// barra propia, y ocupa el espacio que le den a la derecha del raíl. Con
/// IZQUIERDA en el panel de categorías (y con ATRÁS en él) no consume la tecla:
/// la deja subir para que la sección vuelva al raíl.
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key, required this.kind, this.initialScope});

  final CatalogKind kind;

  /// Solo al abrirlo como ruta («Ver todo» de una categoría): empieza ahí y
  /// ATRÁS cierra en vez de abrir el panel.
  final CatalogScope? initialScope;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  static const double _barHeight = 36;
  static const double _tabletPanel = 240;

  /// Vista con ficha: y 24–216, barra 222–254 y primera imagen en 260.
  static const double _cardHeight = 192;

  late final CatalogController _c = CatalogController(
    series: _series,
    initialScope: widget.initialScope,
  );
  final GlobalKey<CatalogGridState> _grid = GlobalKey();
  final GlobalKey<CatalogPanelState> _panel = GlobalKey();

  /// Envuelve la rejilla y lo que la sustituya (esqueleto, vacío, error).
  final FocusNode _holder = FocusNode(debugLabel: 'catálogo');
  final FocusNode _strip = FocusNode(debugLabel: 'catálogo:tira');
  final Map<String, FocusNode> _bar = {
    for (final b in const [
      'buscar', 'ordenar', 'filtrar', 'letra', 'vista', 'vaciar', //
    ])
      b: FocusNode(debugLabel: 'catálogo:$b'),
  };

  bool _panelOpen = false;
  bool _stripOpen = false;
  int _stripOrigin = 0;
  CatalogStatus? _lastStatus;
  Timer? _preview;
  bool _busy = false;

  bool get _series => widget.kind == CatalogKind.series;

  @override
  void initState() {
    super.initState();
    _holder.addListener(_onHolder);
    _c.addListener(_onController);
    unawaited(_c.init());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c.language = Localizations.localeOf(context).languageCode;
  }

  @override
  void dispose() {
    _preview?.cancel();
    _c.removeListener(_onController);
    _c.dispose();
    _holder.dispose();
    _strip.dispose();
    for (final n in _bar.values) {
      n.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------------ Foco

  void _onController() {
    if (_stripOpen && _c.letters.isEmpty) {
      // Una recarga ha vaciado la rejilla con la tira abierta.
      setState(() => _stripOpen = false);
      _holder.requestFocus();
    }
    if (_lastStatus == _c.status) return;
    _lastStatus = _c.status;
    // Al cambiar lo que ocupa el hueco, el foco pasa a lo nuevo, pero solo si
    // ya estaba aquí: nunca se le quita al raíl ni al panel.
    if (_holder.hasFocus) _afterFrame(_focusBody);
  }

  void _onHolder() {
    if (_holder.hasPrimaryFocus) {
      _afterFrame(() {
        if (_holder.hasPrimaryFocus) _focusBody();
      });
    }
  }

  void _afterFrame(VoidCallback f) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) f();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _focusBody() {
    final grid = _grid.currentState;
    if (grid != null) return grid.focusSelected();
    (_holder.traversalDescendants.where((n) => n.canRequestFocus).firstOrNull ??
            _holder)
        .requestFocus();
  }

  void _openPanel() {
    if (!RensiFormFactor.of(context).isTv && _panel.currentState == null) {
      // Tableta estrecha con teclado: no hay panel, a la izquierda está el raíl.
      HomeShell.maybeOf(context)?.focusRail();
      return;
    }
    setState(() => _panelOpen = true);
    _afterFrame(() => _panel.currentState?.focusCurrent());
  }

  void _focusBar() {
    for (final b in const ['ordenar', 'filtrar', 'buscar']) {
      if (_bar[b]!.canRequestFocus && _bar[b]!.context != null) {
        return _bar[b]!.requestFocus();
      }
    }
  }

  void _onEdge(CatalogGridEdge edge) {
    switch (edge) {
      case CatalogGridEdge.start:
        _openPanel();
      case CatalogGridEdge.up:
        _focusBar();
      case CatalogGridEdge.end:
        if (!RensiFormFactor.of(context).isTv || _c.letters.isEmpty) return;
        setState(() {
          _stripOrigin = _c.selected.value;
          _stripOpen = true;
        });
        _afterFrame(_strip.requestFocus);
    }
  }

  void _closeStrip({required bool cancel}) {
    if (!_stripOpen) return;
    if (cancel) unawaited(_c.jumpTo(_stripOrigin));
    _focusBody();
    setState(() => _stripOpen = false);
  }

  /// Teclas de lo que ocupa el hueco de la rejilla.
  KeyEventResult _onBodyKey(FocusNode _, KeyEvent event) {
    final grid = _grid.currentState;
    if (grid != null) {
      return _onDigit(event) ? KeyEventResult.handled : grid.onKey(event);
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final key = event.logicalKey;
    if (key ==
        (rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft)) {
      _openPanel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _focusBar();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // Teclado del mando («123»): como en un teléfono, repetir la cifra pasa a la
  // letra siguiente.
  static const Map<int, String> _keypad = {
    0: '#', 1: '#', 2: 'ABC', 3: 'DEF', 4: 'GHI', 5: 'JKL', //
    6: 'MNO', 7: 'PQRS', 8: 'TUV', 9: 'WXYZ',
  };
  static final Map<LogicalKeyboardKey, int> _digits = {
    for (final (i, k) in const [
      LogicalKeyboardKey.digit0, LogicalKeyboardKey.digit1, //
      LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6, LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit9,
    ].indexed)
      k: i,
    for (final (i, k) in const [
      LogicalKeyboardKey.numpad0, LogicalKeyboardKey.numpad1, //
      LogicalKeyboardKey.numpad2, LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4, LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6, LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8, LogicalKeyboardKey.numpad9,
    ].indexed)
      k: i,
  };
  int? _digit;
  int _digitPresses = 0;
  DateTime _digitAt = DateTime(0);

  bool _onDigit(KeyEvent event) {
    final d = _digits[event.logicalKey];
    if (d == null || !_c.canJumpToLetter) return false;
    if (event is! KeyDownEvent) return true;
    final again = d == _digit &&
        // Hora propia: `timeStamp` viene en otra unidad en Android.
        clock.now().difference(_digitAt) < const Duration(milliseconds: 1500);
    _digitPresses = again ? _digitPresses + 1 : 0;
    _digit = d;
    _digitAt = clock.now();
    final keys = _keypad[d]!;
    unawaited(_goToLetter(keys[_digitPresses % keys.length]));
    return true;
  }

  KeyEventResult _onBarKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusBody();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    if (key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final step = (key == LogicalKeyboardKey.arrowRight) != rtl ? 1 : -1;
    final live = [
      for (final n in _bar.values)
        if (n.context != null && n.canRequestFocus) n,
    ];
    final next = live.indexWhere((n) => n.hasFocus) + step;
    if (next >= 0 && next < live.length) {
      live[next].requestFocus();
    } else if (next < 0 && event is KeyDownEvent) {
      _openPanel();
    }
    return KeyEventResult.handled;
  }

  bool _onBack() {
    _grid.currentState?.settle();
    if (_stripOpen) {
      _closeStrip(cancel: true);
      return true;
    }
    if (!RensiFormFactor.of(context).isTv ||
        _panelOpen ||
        widget.initialScope != null) {
      return false;
    }
    _openPanel();
    return true;
  }

  // --------------------------------------------------------------- Acciones

  void _toast(String message, {bool error = false}) {
    if (mounted) RensiToast.show(context, message, isError: error);
  }

  Future<void> _once(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    try {
      await action();
    } finally {
      _busy = false;
    }
  }

  Future<void> _open(BuildContext _, CatalogEntry entry) => _once(() async {
    final item = await _c.resolve(entry);
    if (!mounted) return;
    if (item == null) {
      return _toast(
        CatalogLabels(context, series: _series).loc.cat_toast_gone,
        error: true,
      );
    }
    final active = AppState.currentPlaylist;
    if (active == null || active.id == entry.playlist.id) {
      return navigateByContentType(context, item);
    }
    // De otra lista: la ficha y el reproductor leen la lista activa. Se le
    // presta la suya mientras estén abiertos.
    final service = GlobalSearchService()..repointTo(entry.playlist);
    try {
      await navigateByContentType(context, item);
    } finally {
      if (AppState.currentPlaylist?.id == entry.playlist.id) {
        service.repointTo(active);
      }
    }
  });

  Future<void> _menu(BuildContext tile, CatalogEntry entry) => _once(() async {
    final loc = CatalogLabels(context, series: _series).loc;
    final picked = await remoteNavigable(tile, () => showRensiMenu<_TileAction>(
      tile,
      title: entry.title,
      items: [
        RensiMenuItem(
          label: entry.favorite ? loc.cat_remove_list : loc.cat_add_list,
          icon: entry.favorite ? RensiIcons.myListOn : RensiIcons.myList,
          value: _TileAction.list,
        ),
        if (_c.canJumpToLetter)
          RensiMenuItem(
            label: loc.cat_go_to_letter,
            icon: RensiIcons.letter,
            value: _TileAction.letter,
          ),
        RensiMenuItem(
          label: entry.watched ? loc.cat_mark_unwatched : loc.cat_mark_watched,
          icon: entry.watched ? RensiIcons.watchedOn : RensiIcons.watched,
          value: _TileAction.watched,
        ),
        if (!RensiFormFactor.of(context).isTv)
          RensiMenuItem(
            label: loc.mov_share,
            icon: RensiIcons.share,
            value: _TileAction.share,
          ),
      ],
    ));
    if (!mounted) return;
    switch (picked) {
      case null:
        return;
      case _TileAction.list:
        await _toggleList(entry);
      case _TileAction.watched:
        await _toggleWatched(entry);
      case _TileAction.letter:
        await _pickLetter();
      case _TileAction.share:
        await shareTitle(context,
            title: entry.title, year: entry.year, series: _series);
    }
  });

  Future<void> _toggleWatched(CatalogEntry entry) async {
    final loc = CatalogLabels(context, series: _series).loc;
    var inTrakt = false;
    if (entry.watched) {
      final answer =
          await askTraktUnmark(context, () => _c.watchedRows(entry));
      if (answer == null || !mounted) return;
      inTrakt = answer.inTrakt;
    }
    _report(await _c.setWatched(entry, !entry.watched, inTrakt: inTrakt),
        loc.cat_toast_watched, loc.cat_toast_unwatched);
  }

  Future<void> _toggleList(CatalogEntry entry) async {
    final loc = CatalogLabels(context, series: _series).loc;
    _report(await _c.toggleFavorite(entry), loc.cat_toast_added,
        loc.cat_toast_removed);
  }

  void _report(CatalogActionResult r, String on, String off) {
    if (!mounted) return;
    switch (r) {
      case CatalogActionResult.on:
        _toast(on);
      case CatalogActionResult.off:
        _toast(off);
      case CatalogActionResult.failed:
        _toast(
          CatalogLabels(context, series: _series).loc.cat_toast_failed,
          error: true,
        );
    }
  }

  Future<void> _pickLetter() async {
    final letters = await _c.pickerLetters();
    if (!mounted || !letters.any((l) => l.count > 0)) return;
    final picked = await showCatalogLetterPicker(
      context,
      letters: letters,
      current: _c.letterAt(_c.selected.value),
    );
    if (picked == null || !mounted) return;
    await _goToLetter(picked);
    if (!mounted) return;
    if (RensiFormFactor.of(context).isTv) _afterFrame(_focusBody);
  }

  Future<void> _goToLetter(String letter) async {
    if (await _c.goToLetter(letter) && mounted) {
      _toast(CatalogLabels(context, series: _series).loc.cat_toast_sorted);
    }
  }

  Future<void> _pickSource() async {
    final labels = CatalogLabels(context, series: _series);
    final active = _c.playlist!.id;
    final picked = await remoteNavigable(context, () => showRensiChoice<String>(
      context,
      title: labels.loc.cat_source,
      current: _c.source ?? active,
      options: [
        (CatalogSettings.allSources, labels.loc.cat_all_sources),
        for (final p in _c.playlists) (p.id, p.name),
      ],
    ));
    if (picked == null || !mounted) return;
    await _c.setSource(picked == active ? null : picked);
  }

  Future<void> _clearHistory() async {
    final loc = CatalogLabels(context, series: _series).loc;
    final sure = await showRensiDialog<bool>(
      context,
      title: loc.cat_clear_history,
      message: _c.isUnified
          ? loc.cat_clear_history_body_all
          : loc.cat_clear_history_body,
      actions: [
        RensiDialogAction(label: loc.dis_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: loc.cat_clear_history,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (sure != true) return;
    final ok = await _c.clearHistory();
    _toast(ok ? loc.cat_toast_history_cleared : loc.cat_toast_failed,
        error: !ok);
    // El botón se va con el historial: el foco, a lo que queda.
    if (mounted && RensiFormFactor.of(context).isTv) _afterFrame(_focusBody);
  }

  bool get _canClearHistory =>
      _c.scope.type == CatalogScopeType.history && _c.total > 0;

  Future<void> _pickSort() async {
    final labels = CatalogLabels(context, series: _series);
    final picked = await remoteNavigable(context, () => showRensiChoice<CatalogSort>(
      context,
      title: labels.loc.cat_sort,
      current: _c.query.effectiveSort,
      options: [for (final s in _c.availableSorts) (s, labels.sort(s))],
    ));
    if (picked != null && picked != _c.sort && mounted) {
      await _c.setSort(picked);
    }
  }

  void _search() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => SearchRedesign(
        onOpen: (item) => navigateByContentType(context, item),
      ),
    ),
  );

  void _previewScope(CatalogPanelItem item) {
    _preview?.cancel();
    final scope = item.scope;
    if (scope == null || scope == _c.scope) return;
    _preview = Timer(
      const Duration(milliseconds: 150),
      () => unawaited(_c.setScope(scope)),
    );
  }

  Future<void> _enterScope(CatalogPanelItem item) async {
    _preview?.cancel();
    final scope = item.scope;
    if (scope == null) return _pickSource();
    if (item.locked && !await _unlock()) return;
    await _c.setScope(scope);
    if (!mounted) return;
    setState(() => _panelOpen = false);
    if (RensiFormFactor.of(context).isTv) _afterFrame(_focusBody);
  }

  Future<bool> _unlock() async {
    if (!await showParentalPinDialog(context) || !mounted) return false;
    await _c.reload();
    return mounted;
  }

  Future<void> _refresh() async {
    final ok = await _c.refreshFromProvider();
    if (!ok && mounted) {
      _toast(
        CatalogLabels(context, series: _series).loc.cat_toast_failed,
        error: true,
      );
    }
  }

  // ------------------------------------------------------ Botones del mando

  late final Map<RensiAction, RemoteActionHandler> _remoteActions = {
    RensiAction.listStart: (_) => _remoteJump(0),
    RensiAction.listEnd: (_) => _remoteJump(_c.total - 1),
    RensiAction.jumpToLetter: (_) =>
        _remoteRun(_c.canJumpToLetter, () => _once(_pickLetter)),
    RensiAction.sortFilter: (_) => _remoteRun(_c.canFilter, _filter),
    RensiAction.toggleView: (_) =>
        _remoteRun(true, () => _c.setWithCard(!_c.withCard)),
    RensiAction.markWatched: (_) => _remoteOnTile(_toggleWatched),
    RensiAction.toggleMyList: (_) => _remoteOnTile(_toggleList),
  };

  bool _remoteRun(bool possible, VoidCallback action) {
    if (possible) action();
    return possible;
  }

  bool _remoteJump(int index) {
    if (_c.total == 0) return false;
    _grid.currentState?.settle();
    if (_stripOpen) setState(() => _stripOpen = false);
    unawaited(_c.jumpTo(index).then((_) {
      if (mounted) _afterFrame(_focusBody);
    }));
    return true;
  }

  bool _remoteOnTile(Future<void> Function(CatalogEntry entry) action) {
    final entry = _holder.hasFocus && _grid.currentState != null
        ? _c.entryAt(_c.selected.value)
        : null;
    if (entry == null) return false;
    unawaited(_once(() => action(entry)));
    return true;
  }

  // ---------------------------------------------------------------- Dibujo

  @override
  Widget build(BuildContext context) => RemoteActionScope(
    actions: _remoteActions,
    onlyWithFocus: true,
    child: _section(context),
  );

  Widget _section(BuildContext context) => SectionBack(
    onBack: _onBack,
    child: SectionCategories(
      onOpen: () {
        // En la tableta ancha el panel ya está a la vista.
        if (_panel.currentState == null) unawaited(_pickCategory());
      },
      child: RensiTextScale(
      child: FocusTraversalGroup(
        policy: RensiTraversalPolicy(),
        child: Material(
          type: MaterialType.transparency,
          child: ListenableBuilder(
            listenable: _c,
            builder: (context, _) => LayoutBuilder(
              builder: (context, box) => RensiFormFactor.of(context).isTv
                  ? _tv(context, box.maxWidth)
                  : _touch(context, box.maxWidth),
            ),
          ),
        ),
      ),
    ),
    ),
  );

  Widget _body(
    BuildContext context, {
    required int columns,
    required double start,
    required double end,
  }) {
    final Widget child = switch (_c.status) {
      CatalogStatus.loading => CatalogGridSkeleton(
        columns: columns,
        startMargin: start,
        endMargin: end,
      ),
      CatalogStatus.ready => CatalogGrid(
        key: _grid,
        controller: _c,
        holder: _holder,
        series: _series,
        columns: columns,
        startMargin: start,
        endMargin: end,
        onOpen: _open,
        onMenu: _menu,
        onEdge: _onEdge,
      ),
      _ => _stateView(context),
    };
    return Focus(
      focusNode: _holder,
      autofocus: true,
      // Con pósteres o botones dentro, la cruceta debe ir a ellos.
      skipTraversal: _c.status != CatalogStatus.loading,
      onKeyEvent: _onBodyKey,
      child: child,
    );
  }

  Widget _stateView(BuildContext context) {
    final labels = CatalogLabels(context, series: _series);
    final loc = labels.loc;
    final scope = _c.scope;
    final here = labels.scope(scope, _c.categories);
    void showAll() => _c.setScope(const CatalogScope(CatalogScopeType.all));
    switch (_c.status) {
      case CatalogStatus.error:
        return RensiStateView.error(
          title: loc.cat_error,
          message: here,
          actionLabel: loc.cat_retry,
          onAction: _c.retry,
        );
      case CatalogStatus.locked:
        return RensiStateView.empty(
          icon: RensiIcons.lock,
          title: loc.cat_locked,
          message: here,
          actionLabel: loc.cat_unlock,
          onAction: _unlock,
        );
      case CatalogStatus.syncing:
        return RensiStateView.empty(
          icon: RensiIcons.refresh,
          title: loc.cat_syncing,
          message: loc.cat_syncing_hint,
          actionLabel: loc.cat_retry,
          onAction: _c.retry,
        );
      default:
    }
    if (_c.filter.isActive && !scope.isPersonal) {
      return RensiStateView.empty(
        icon: RensiIcons.filter,
        title: loc.cat_empty_filter,
        message: '$here\n${labels.filters(_c)}',
        actionLabel: loc.cat_clear_filters,
        onAction: () => _c.setFilter(CatalogFilter.none),
      );
    }
    if (_c.allCount == 0) {
      return RensiStateView.empty(
        title: loc.cat_empty_source,
        message: _series ? loc.cat_series : loc.cat_movies,
        actionLabel: loc.cat_retry,
        onAction: () async {
          await _refresh();
        },
      );
    }
    final (icon, title, message) = switch (scope.type) {
      CatalogScopeType.myList => (
        RensiIcons.myList,
        loc.cat_empty_list,
        loc.cat_empty_list_hint,
      ),
      CatalogScopeType.continueWatching => (
        RensiIcons.play,
        loc.cat_empty_continue,
        here,
      ),
      CatalogScopeType.history => (
        RensiIcons.history,
        loc.cat_empty_history,
        here,
      ),
      _ => (RensiIcons.empty, loc.cat_empty_category, here),
    };
    return RensiStateView.empty(
      icon: icon,
      title: title,
      message: message,
      actionLabel: loc.cat_view_all,
      onAction: showAll,
    );
  }

  // -------------------------------------------------------------------- TV

  static const double _stripWidth = 36;

  Widget _tv(BuildContext context, double width) {
    final m = RensiMetrics.of(context);
    // Junto al raíl basta con 16; a pantalla completa, la zona segura.
    final start = width > 930 ? m.marginH : RensiSpace.s4;
    final end = m.marginH;
    final slide = RensiMotion.resolve(context, RensiMotion.panelIn);
    final reserve = RensiFocusSpec.reserveOf(context);
    final card = _c.withCard;
    final strip = _stripOpen && _c.letters.isNotEmpty;
    return Stack(
      children: [
        // La rejilla se aparta sin cambiar de tamaño: nada se redistribuye.
        AnimatedPositionedDirectional(
          duration: slide,
          curve: RensiMotion.enter,
          start: _panelOpen ? RensiPanelWidth.categories : 0,
          top: 0,
          bottom: 0,
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: m.marginV),
              // Los mismos huecos en las dos vistas: solo cambia su alto, así
              // que la barra y la rejilla conservan el foco al alternar.
              Padding(
                padding: EdgeInsetsDirectional.only(start: start, end: end),
                child: SizedBox(
                  height: card ? _cardHeight : 0,
                  child: card
                      ? CatalogCard(controller: _c, series: _series)
                      : null,
                ),
              ),
              SizedBox(height: card ? 6 : 0),
              Padding(
                padding: EdgeInsetsDirectional.only(start: start, end: end),
                child: SizedBox(
                    height: card ? 32 : _barHeight,
                    child: RepaintBoundary(child: _tvBar(context))),
              ),
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: start,
                  end: end,
                  top: card ? 0 : RensiSpace.s2,
                ),
                child: SizedBox(
                    height: card ? 0 : 20,
                    child: card ? null : _focusedLine(context)),
              ),
              SizedBox(height: card ? 6 - reserve : RensiSpace.s3 - reserve),
              Expanded(
                // Con la tira A–Z abierta la rejilla se encoge lo justo para no
                // quedar debajo. Solo se pinta más pequeña: rehacerla a otro
                // ancho volvería a decodificar todas las carátulas.
                child: Transform.scale(
                  key: const ValueKey('catalogo:rejilla'),
                  alignment: AlignmentDirectional.topStart
                      .resolve(Directionality.of(context)),
                  scale: strip
                      ? 1 - (_stripWidth + RensiSpace.s3) / (width - end)
                      : 1,
                  child: _body(context, columns: 7, start: start, end: end),
                ),
              ),
            ],
          ),
        ),
        AnimatedPositionedDirectional(
          duration: slide,
          curve: RensiMotion.enter,
          start: _panelOpen ? 0 : -RensiPanelWidth.categories,
          top: 0,
          bottom: 0,
          width: RensiPanelWidth.categories,
          child: ExcludeFocus(
            excluding: !_panelOpen,
            child: ExcludeSemantics(
              excluding: !_panelOpen,
              child: CatalogPanel(
                key: _panel,
                controller: _c,
                series: _series,
                current: _c.scope,
                onFocused: _previewScope,
                onEnter: _enterScope,
              ),
            ),
          ),
        ),
        if (strip)
          PositionedDirectional(
            end: end,
            top: m.marginV,
            bottom: m.marginV,
            width: _stripWidth,
            child: ValueListenableBuilder(
              valueListenable: _c.settled,
              builder: (context, i, _) => CatalogLetterStrip(
                letters: _c.letters,
                current: _c.letterAt(i),
                focusNode: _strip,
                onLetter: (l) => unawaited(_c.goToLetter(l)),
                onAccept: () => _closeStrip(cancel: false),
                onCancel: () => _closeStrip(cancel: true),
              ),
            ),
          ),
      ],
    );
  }

  Widget _tvBar(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final labels = CatalogLabels(context, series: _series);
    final loc = labels.loc;
    final active = _c.scope.isPersonal ? 0 : _c.filter.activeCount;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onBarKey,
      child: Row(
        children: [
          // Las categorías están a la izquierda.
          if (!_panelOpen && widget.initialScope == null)
            Icon(RensiIcons.chevronStart, size: 20, color: c.text3),
          Expanded(
            child: Text(
              labels.scope(_c.scope, _c.categories),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.title.copyWith(color: c.text),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
            child: _counter(context, labels),
          ),
          RensiIconButton(
            key: const ValueKey('f:catalogo:buscar'),
            focusNode: _bar['buscar'],
            icon: RensiIcons.search,
            label: loc.cat_search,
            size: 32,
            onPressed: _search,
          ),
          const SizedBox(width: RensiSpace.s2),
          RensiButton(
            key: const ValueKey('f:catalogo:ordenar'),
            focusNode: _bar['ordenar'],
            compact: true,
            icon: RensiIcons.sort,
            label: _c.scope.isSortable
                ? labels.sort(_c.query.effectiveSort)
                : loc.cat_sort,
            onPressed: _c.canSort ? _pickSort : null,
          ),
          const SizedBox(width: RensiSpace.s2),
          RensiButton(
            key: const ValueKey('f:catalogo:filtrar'),
            focusNode: _bar['filtrar'],
            compact: true,
            icon: RensiIcons.filter,
            selected: active > 0,
            label: active > 0 ? '${loc.cat_filter} · $active' : loc.cat_filter,
            onPressed: _c.canFilter ? _filter : null,
          ),
          const SizedBox(width: RensiSpace.s2),
          RensiButton(
            key: const ValueKey('f:catalogo:letra'),
            focusNode: _bar['letra'],
            compact: true,
            label: 'A–Z',
            onPressed: _c.canJumpToLetter ? () => _once(_pickLetter) : null,
          ),
          const SizedBox(width: RensiSpace.s2),
          RensiIconButton(
            key: const ValueKey('f:catalogo:vista'),
            focusNode: _bar['vista'],
            icon: _c.withCard ? RensiIcons.viewGrid : RensiIcons.viewDetail,
            label: _c.withCard ? loc.cat_view_grid : loc.cat_view_card,
            size: 32,
            onPressed: () => _c.setWithCard(!_c.withCard),
          ),
          if (_canClearHistory) ...[
            const SizedBox(width: RensiSpace.s2),
            RensiIconButton(
              key: const ValueKey('f:catalogo:vaciar'),
              focusNode: _bar['vaciar'],
              icon: RensiIcons.delete,
              label: loc.cat_clear_history,
              size: 32,
              onPressed: () => _once(_clearHistory),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _filter() =>
      _once(() => showCatalogFilterPanel(context, _c, series: _series));

  /// «312 / 40 000», o el avance mientras se ordena un catálogo antiguo.
  Widget _counter(BuildContext context, CatalogLabels labels) {
    final style = RensiType.of(
      context,
    ).label.copyWith(color: RensiColors.of(context).text2);
    final p = _c.indexing;
    if (p != null) {
      return Text(labels.loc.cat_indexing((p * 100).round()), style: style);
    }
    if (_c.total == 0) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([_c.settled, _c.held]),
      builder: (_, __) => Opacity(
        opacity: _c.held.value ? 0 : 1,
        child: Text(
          '${labels.number(_c.settled.value + 1)} / ${labels.number(_c.total)}',
          style: style,
        ),
      ),
    );
  }

  /// Título completo y datos del póster enfocado.
  Widget _focusedLine(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final labels = CatalogLabels(context, series: _series);
    return ListenableBuilder(
      listenable: _c.settledEntry,
      builder: (_, __) {
        final e = _c.entryAt(_c.settled.value);
        // Con la cruceta mantenida, la posición la da la burbuja.
        if (e == null || _c.held.value) return const SizedBox.shrink();
        final details = labels.details(e);
        return Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: e.title,
                style: t.bodyStrong.copyWith(color: c.text),
              ),
              if (details.isNotEmpty)
                TextSpan(
                  text: '   $details',
                  style: t.label.copyWith(color: c.text2),
                ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      },
    );
  }

  // ----------------------------------------------------- Teléfono y tableta

  Widget _touch(BuildContext context, double width) {
    // La VENTANA, no el hueco: el raíl no le quita el segundo panel a una
    // tableta de 840.
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final gridWidth = wide ? width - _tabletPanel : width;
    final columns = gridWidth < 600 ? 3 : (gridWidth < 1000 ? 5 : 7);
    const margin = RensiSpace.s4;
    // Con la tira a la vista, los pósteres no se meten debajo.
    final strip = _c.letters.isNotEmpty && _c.total > columns * 6;
    final body = Stack(
      children: [
        Positioned.fill(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: _body(
              context,
              columns: columns,
              start: margin,
              end: strip ? 28 : margin,
            ),
          ),
        ),
        if (strip)
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: RensiSpace.s4,
            width: 28,
            child: ValueListenableBuilder(
              valueListenable: _c.settled,
              builder: (_, i, __) => CatalogLetterStrip(
                letters: _c.letters,
                current: _c.letterAt(i),
                onLetter: (l) => unawaited(_c.goToLetter(l)),
              ),
            ),
          ),
      ],
    );
    final content = Column(
      children: [
        _touchBar(context, wide: wide),
        if (!wide) _chips(context),
        Expanded(child: body),
      ],
    );
    return SafeArea(
      bottom: false,
      child: wide
          ? Row(
              children: [
                SizedBox(
                  width: _tabletPanel,
                  child: CatalogPanel(
                    key: _panel,
                    controller: _c,
                    series: _series,
                    current: _c.scope,
                    touch: true,
                    onFocused: _previewScope,
                    onEnter: _enterScope,
                  ),
                ),
                Expanded(child: content),
              ],
            )
          : content,
    );
  }

  Widget _touchBar(BuildContext context, {required bool wide}) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final labels = CatalogLabels(context, series: _series);
    final loc = labels.loc;
    final p = _c.indexing;
    Widget button(
      String id,
      IconData icon,
      String label,
      VoidCallback? onTap, {
      bool selected = false,
    }) => RensiIconButton(
      key: ValueKey('f:catalogo:$id'),
      icon: icon,
      label: label,
      filled: false,
      selected: selected,
      onPressed: onTap,
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: widget.initialScope == null ? RensiSpace.s4 : 0,
        end: RensiSpace.s1,
      ),
      child: Row(
        children: [
          if (widget.initialScope != null) const BackButton(),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  wide
                      ? labels.scope(_c.scope, _c.categories)
                      : (_series ? loc.cat_series : loc.cat_movies),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.title.copyWith(color: c.text),
                ),
                if (p != null)
                  Text(
                    loc.cat_indexing((p * 100).round()),
                    style: t.caption.copyWith(color: c.text2),
                  ),
              ],
            ),
          ),
          button('buscar', RensiIcons.search, loc.cat_search, _search),
          button(
            'ordenar',
            RensiIcons.sort,
            loc.cat_sort,
            _c.canSort ? _pickSort : null,
          ),
          button(
            'filtrar',
            RensiIcons.filter,
            loc.cat_filter,
            _c.canFilter ? _filter : null,
            selected: _c.filter.isActive && !_c.scope.isPersonal,
          ),
          if (_canClearHistory)
            button('vaciar', RensiIcons.delete, loc.cat_clear_history,
                () => _once(_clearHistory)),
        ],
      ),
    );
  }

  Widget _chips(BuildContext context) {
    final labels = CatalogLabels(context, series: _series);
    final items = catalogPanelItems(_c, labels);
    // La activa va la primera, a la vista aunque sea la categoría 80.
    final at = items.indexWhere((i) => i.scope == _c.scope);
    final ordered = at <= 0
        ? items
        : [items[at], ...items.take(at), ...items.skip(at + 1)];
    return SizedBox(
      height: 48,
      child: ListView.separated(
        // Al cambiar de categoría, la fila vuelve al principio.
        key: ValueKey(_c.scope),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s4),
        itemCount: ordered.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: RensiSpace.s2),
        itemBuilder: (context, i) {
          if (i == 0) {
            return RensiPill(
              key: const ValueKey('f:catalogo:categorias'),
              label: labels.loc.cat_categories,
              icon: RensiIcons.chevronDown,
              onPressed: _pickCategory,
            );
          }
          final item = ordered[i - 1];
          return RensiPill(
            key: ValueKey('f:chip:${item.id}'),
            label: item.label,
            icon: item.locked ? RensiIcons.lock : null,
            selected: item.scope == _c.scope,
            onPressed: () => _enterScope(item),
          );
        },
      ),
    );
  }

  Future<void> _pickCategory() async {
    final labels = CatalogLabels(context, series: _series);
    final picked = await remoteNavigable(context, () => showRensiPanel<CatalogPanelItem>(
      context,
      title: labels.loc.cat_categories,
      builder: (_) => _CategorySheet(
        items: catalogPanelItems(_c, labels),
        current: _c.scope,
        labels: labels,
      ),
    ));
    if (picked != null && mounted) await _enterScope(picked);
  }
}

/// Todas las categorías, con buscador (teléfono).
class _CategorySheet extends StatefulWidget {
  const _CategorySheet({
    required this.items,
    required this.current,
    required this.labels,
  });
  final List<CatalogPanelItem> items;
  final CatalogScope current;
  final CatalogLabels labels;

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final q = foldText(_filter);
    final shown = [
      for (final i in widget.items)
        if (q.isEmpty || foldText(i.label).contains(q)) i,
    ];
    return Column(
      children: [
        TextField(
          key: const ValueKey('f:categorias:buscar'),
          decoration: InputDecoration(
            hintText: widget.labels.loc.cat_search_category,
            prefixIcon: const Icon(RensiIcons.search),
          ),
          onChanged: (v) => setState(() => _filter = v),
        ),
        const SizedBox(height: RensiSpace.s2),
        Expanded(
          child: ListView.builder(
            itemCount: shown.length,
            itemBuilder: (context, i) => RensiListRow(
              title: shown[i].label,
              icon: shown[i].locked ? RensiIcons.lock : shown[i].icon,
              value: shown[i].locked || shown[i].count == null
                  ? null
                  : widget.labels.number(shown[i].count!),
              selected: shown[i].scope == widget.current,
              onPressed: () => Navigator.of(context).pop(shown[i]),
            ),
          ),
        ),
      ],
    );
  }
}
