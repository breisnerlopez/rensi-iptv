import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_fast_layer.dart';
import 'package:rensi_iptv/screens/catalog/catalog_focus_pool.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';
import 'package:rensi_iptv/screens/catalog/catalog_letters.dart';

/// Hacia dónde sale el foco cuando la rejilla se acaba.
enum CatalogGridEdge { start, end, up }

typedef CatalogEntryCallback =
    void Function(BuildContext tile, CatalogEntry entry);

/// Rejilla de pósteres sobre [CatalogController]: pide los títulos por posición
/// y solo existen los que se ven.
///
/// La posición enfocada es un índice (`controller.selected`), no el widget con
/// foco: así saltar 20 000 títulos, mantener ABAJO o volver de una ficha no
/// puede perder el foco porque el elemento de destino aún no exista. Mientras
/// tanto las teclas las recibe [holder].
class CatalogGrid extends StatefulWidget {
  const CatalogGrid({
    super.key,
    required this.controller,
    required this.holder,
    required this.series,
    required this.columns,
    required this.startMargin,
    required this.endMargin,
    required this.onOpen,
    required this.onMenu,
    required this.onEdge,
  });

  final CatalogController controller;

  /// Foco que envuelve la rejilla y lo que la sustituye mientras carga: recibe
  /// las teclas y retiene el foco cuando el póster de destino aún no existe.
  final FocusNode holder;
  final bool series;
  final int columns;

  /// Del borde del hueco a la IMAGEN (la reserva del anillo va aparte).
  final double startMargin, endMargin;
  final CatalogEntryCallback onOpen, onMenu;

  final void Function(CatalogGridEdge edge) onEdge;

  @override
  State<CatalogGrid> createState() => CatalogGridState();
}

class CatalogGridState extends State<CatalogGrid> {
  /// Repeticiones aceptadas antes de avanzar de 3 en 3 filas (≈ 1 s).
  static const int _fastAfter = 12;
  static const int _fastRows = 3;

  final CatalogFocusPool _pool = CatalogFocusPool('catálogo');
  ScrollController? _scroll;

  double _pitch = 1; // paso de fila
  double _viewport = 0;
  bool _tv = false;
  int _revision = -1;
  int _repeats = 0;

  /// Cruceta mantenida: la rejilla de widgets se queda quieta y oculta y
  /// [CatalogFastLayer] pinta lo que se recorre. El foco espera en el hueco
  /// ([CatalogGrid.holder]): en el póster de origen, un OK sin soltar la cruceta
  /// abriría ese y no el que se ve. Al soltar, la rejilla se coloca en el
  /// destino y su póster recibe el foco.
  bool _held = false;
  final ValueNotifier<double> _heldOffset = ValueNotifier(0);
  Widget? _shown;

  /// Por si la tecla se suelta sin avisar: sin repeticiones, se acabó.
  static const Duration _heldLimit = Duration(milliseconds: 700);
  Timer? _heldTimeout;

  static final Set<LogicalKeyboardKey> _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.space,
  };

  CatalogController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _revision = _c.revision;
    _c.addListener(_onController);
  }

  @override
  void didUpdateWidget(CatalogGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.columns != widget.columns) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollTo(_c.selected.value, animate: false);
      });
    }
  }

  @override
  void dispose() {
    _heldTimeout?.cancel();
    if (_held) {
      // La rejilla se va con la tecla mantenida (categoría protegida, error…).
      // Avisar ahora reharía widgets en pleno desmontaje: justo después.
      final c = _c;
      scheduleMicrotask(() => c.moving = false);
    }
    _heldOffset.dispose();
    _c.removeListener(_onController);
    _scroll?.dispose();
    _pool.dispose();
    super.dispose();
  }

  void _onController() {
    if (!mounted) return;
    setState(() {});
    if (_revision == _c.revision) return;
    settle();
    _revision = _c.revision;
    final focused = _holds;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollTo(_c.selected.value, animate: false);
      if (focused) focusSelected();
    });
  }

  bool get _holds => widget.holder.hasFocus;

  // ------------------------------------------------------------------ Foco

  /// Pone el foco en el título seleccionado, exista ya su póster o no.
  void focusSelected() {
    if (_held) return;
    final i = _c.selected.value;
    if (_pool.request(i)) return;
    widget.holder.requestFocus();
    _scrollTo(i, animate: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _holds && _c.selected.value == i) _pool.request(i);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _moveTo(int index, {required bool animate}) {
    _c.select(index);
    _scrollTo(index, animate: animate);
    focusSelected();
    _pool.trim();
  }

  void _onTileFocus(int index, bool focused) {
    // El foco entra desde fuera por geometría (raíl, barra): se lleva al
    // título recordado, no al más cercano.
    if (focused && index != _c.selected.value) focusSelected();
  }

  /// Desplazamiento que enseña [index] viniendo de [now].
  double _offsetFor(int index, double now) {
    final top = index ~/ widget.columns * _pitch;
    final to = _tv
        ? top // la fila enfocada, siempre la primera
        : top < now
        ? top
        : math.max(now, top + _pitch - _viewport);
    return to.clamp(0, _scroll!.position.maxScrollExtent).toDouble();
  }

  /// Un paso con la tecla mantenida: solo cambian dos números que escucha un
  /// pintor. Ni se construye ni se mide ningún widget.
  void _holdAt(int index) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    if (!_held) {
      _c.moving = true;
      s.jumpTo(s.offset); // corta la animación de la primera pulsación
      _heldOffset.value = s.offset;
      setState(() => _held = true);
      widget.holder.requestFocus();
    }
    _armTimeout();
    _heldOffset.value = _offsetFor(index, _heldOffset.value);
    _c.select(index);
    final row = index - index % widget.columns;
    _c.showRange(row, math.min(row + widget.columns, _c.total) - 1);
  }

  void _armTimeout() {
    _heldTimeout?.cancel();
    _heldTimeout = Timer(_heldLimit, settle);
  }

  /// OK o MENU sin haber soltado la cruceta: valen para el título que se ve.
  void _actOnSelected(CatalogEntryCallback action) {
    settle();
    // Su póster existe a partir del próximo cuadro; el menú se ancla a él.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final i = _c.selected.value;
      final entry = _c.entryAt(i);
      if (entry != null) action(_pool.nodeAt(i).context ?? context, entry);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Fin de la tecla mantenida: la rejilla se pone donde se ha llegado.
  void settle() {
    _heldTimeout?.cancel();
    if (!_held || !mounted) return;
    setState(() => _held = false);
    _c.moving = false;
    _scrollTo(_c.selected.value, animate: false);
    _reportRange();
    if (_holds) focusSelected();
    _pool.trim();
  }

  void _scrollTo(int index, {required bool animate}) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final to = _offsetFor(index, s.offset);
    if ((to - s.offset).abs() < 0.5) return;
    final d = animate
        ? RensiMotion.resolve(context, RensiMotion.scroll)
        : Duration.zero;
    if (d == Duration.zero) {
      s.jumpTo(to);
    } else {
      s.animateTo(to, duration: d, curve: RensiMotion.enter);
    }
  }

  // ---------------------------------------------------------------- Teclas

  KeyEventResult onKey(KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent) {
      _repeats = 0;
      settle();
      return KeyEventResult.ignored;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final startKey = rtl
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    final endKey = rtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    final page = _rowsPerPage;
    final (int rows, int cols) = switch (key) {
      LogicalKeyboardKey.arrowUp => (-1, 0),
      LogicalKeyboardKey.arrowDown => (1, 0),
      LogicalKeyboardKey.channelUp || LogicalKeyboardKey.pageUp => (-page, 0),
      LogicalKeyboardKey.channelDown ||
      LogicalKeyboardKey.pageDown => (page, 0),
      _ when key == startKey => (0, -1),
      _ when key == endKey => (0, 1),
      _ => (0, 0),
    };
    if (rows == 0 && cols == 0) {
      if (!_held || event is! KeyDownEvent) return KeyEventResult.ignored;
      if (_okKeys.contains(key)) {
        _actOnSelected(widget.onOpen);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.contextMenu) {
        _actOnSelected(widget.onMenu);
        return KeyEventResult.handled;
      }
      settle();
      return KeyEventResult.ignored;
    }
    final total = _c.total;
    if (total == 0) return KeyEventResult.ignored;

    final repeat = event is KeyRepeatEvent;
    if (_held) _armTimeout();
    if (RensiKeyPace.tooSoon(event)) return KeyEventResult.handled;
    if (!repeat || cols != 0) settle();
    _repeats = repeat ? _repeats + 1 : 0;

    final i = _c.selected.value;
    final n = widget.columns;
    if (cols != 0) {
      // Salir de la rejilla pide una pulsación nueva, no una mantenida.
      if (cols < 0 && i % n == 0) {
        if (!repeat) widget.onEdge(CatalogGridEdge.start);
      } else if (cols > 0 && (i % n == n - 1 || i == total - 1)) {
        if (!repeat) widget.onEdge(CatalogGridEdge.end);
      } else {
        _moveTo(i + cols, animate: false);
      }
      return KeyEventResult.handled;
    }

    final lastRow = (total - 1) ~/ n;
    final row = i ~/ n;
    if (rows < 0 && row == 0) {
      if (!repeat) widget.onEdge(CatalogGridEdge.up);
      return KeyEventResult.handled;
    }
    var step = rows;
    if (_repeats >= _fastAfter && rows.abs() == 1) {
      step = rows * _fastRows;
    }
    final target = (row + step).clamp(0, lastRow);
    if (target != row) {
      final to = math.min(target * n + i % n, total - 1);
      if (repeat) {
        _holdAt(to);
      } else {
        _moveTo(to, animate: step.abs() == 1);
      }
    }
    return KeyEventResult.handled;
  }

  int get _rowsPerPage => math.max(1, _viewport ~/ _pitch);

  // ---------------------------------------------------------------- Dibujo

  void _reportRange() {
    final s = _scroll;
    if (s == null || !s.hasClients || _c.total == 0) return;
    final first = (s.offset / _pitch).floor() * widget.columns;
    final last = ((s.offset + _viewport) / _pitch).ceil() * widget.columns - 1;
    _c.showRange(first.clamp(0, _c.total - 1), last.clamp(0, _c.total - 1));
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      _reportRange();
    }
    // En táctil no hay foco: la posición que se recuerda es la fila de arriba.
    // El hueco tiene foco aunque nadie lo use (`autofocus`): solo cuenta el de
    // un teclado, que mueve la selección por su cuenta.
    final byKeyboard =
        _holds &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    if (n is ScrollEndNotification && !_tv && !byKeyboard) {
      _c.select((n.metrics.pixels / _pitch).round() * widget.columns);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    _tv = m.isTv;
    final reserve = RensiFocusSpec.reserveOf(context);
    final labels = CatalogLabels(context, series: widget.series);
    return LayoutBuilder(
      builder: (context, box) {
        final n = widget.columns;
        final inner = box.maxWidth - widget.startMargin - widget.endMargin;
        final width = (inner - (n - 1) * m.cardGap) / n;
        final cell = RensiPosterCard.sizeOf(context, width: width);
        final rowGap = m.isTv ? RensiSpace.s4 - reserve : RensiSpace.s3;
        _pitch = cell.height + rowGap;
        _viewport = box.maxHeight;
        if (_scroll == null) {
          _scroll = ScrollController(
            initialScrollOffset: (_c.selected.value ~/ n) * _pitch,
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _reportRange();
          });
        }
        // Al empezar a mantener se conserva el mismo widget: ocultar la rejilla
        // no debe rehacer sus pósteres.
        final grid = _held && _shown != null
            ? _shown!
            : _shown = GridView.builder(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                addAutomaticKeepAlives: false,
                cacheExtent: _pitch,
                padding: EdgeInsetsDirectional.only(
                  start: widget.startMargin - reserve,
                  end: widget.endMargin - reserve,
                  // En TV hasta la última fila puede ser la primera.
                  bottom: m.isTv
                      ? math.max(RensiSpace.s5, box.maxHeight - cell.height)
                      : RensiSpace.s5,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: n,
                  crossAxisSpacing: m.cardGap - 2 * reserve,
                  mainAxisSpacing: rowGap,
                  mainAxisExtent: cell.height,
                ),
                itemCount: _c.total,
                itemBuilder: (context, i) => _CatalogTile(
                  key: ValueKey(i),
                  grid: this,
                  index: i,
                  width: width,
                  labels: labels,
                ),
              );
        return NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: Stack(
            children: [
              Offstage(offstage: _held, child: grid),
              if (_held)
                Positioned.fill(
                  child: CatalogFastLayer(
                    geometry: CatalogGridGeometry(
                      columns: n,
                      width: width,
                      gap: m.cardGap,
                      start: widget.startMargin,
                      pitch: _pitch,
                      reserve: reserve,
                    ),
                    offset: _heldOffset,
                    selected: _c.selected,
                    pages: _c.pages,
                    total: _c.total,
                    entryAt: _c.entryAt,
                  ),
                ),
              if (_held)
                Center(
                  child: ValueListenableBuilder(
                    valueListenable: _c.selected,
                    builder: (context, i, _) => CatalogLetterBubble(
                      letter: _c.letterAt(i) ?? '',
                      detail:
                          '${labels.number(i + 1)} / ${labels.number(_c.total)}',
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Un póster. Escucha por su cuenta la llegada de títulos: cuando entra una
/// página solo se rehacen los que la esperaban.
class _CatalogTile extends StatefulWidget {
  const _CatalogTile({
    super.key,
    required this.grid,
    required this.index,
    required this.width,
    required this.labels,
  });

  final CatalogGridState grid;
  final int index;
  final double width;
  final CatalogLabels labels;

  @override
  State<_CatalogTile> createState() => _CatalogTileState();
}

class _CatalogTileState extends State<_CatalogTile> {
  late final CatalogController _c = widget.grid._c;
  CatalogEntry? _entry;

  @override
  void initState() {
    super.initState();
    _c.pages.addListener(_onPages);
  }

  @override
  void dispose() {
    _c.pages.removeListener(_onPages);
    super.dispose();
  }

  void _onPages() {
    // Con la cruceta mantenida nadie lo ve; al soltar se rehace todo.
    if (widget.grid._held) return;
    if (!identical(_c.entryAt(widget.index), _entry)) setState(() {});
  }

  void _act(CatalogEntryCallback action) {
    final now = _c.entryAt(widget.index);
    if (now == null) return;
    _c.select(widget.index);
    action(context, now);
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.index;
    final e = _entry = _c.entryAt(i);
    final labels = widget.labels;
    return RensiPosterCard(
      key: ValueKey('f:catalogo:$i'),
      focusNode: widget.grid._pool.nodeAt(i),
      width: widget.width,
      title: e?.title ?? '',
      imageUrl: e?.image,
      // Sobre la carátula tipográfica taparía el título.
      rating: e == null || e.rating == null || e.image.isEmpty
          ? null
          : labels.rating(e.rating!),
      badge: labels.badge(e, unified: _c.isUnified),
      favorite: e?.favorite ?? false,
      watched: e?.watched ?? false,
      progress: e?.progress,
      reveal: const RensiReveal.none(),
      onFocusChange: (f) => widget.grid._onTileFocus(i, f),
      onPressed: () => _act(widget.grid.widget.onOpen),
      onLongPress: () => _act(widget.grid.widget.onMenu),
    );
  }
}

/// Esqueleto con la misma geometría que la rejilla.
class CatalogGridSkeleton extends StatelessWidget {
  const CatalogGridSkeleton({
    super.key,
    required this.columns,
    required this.startMargin,
    required this.endMargin,
  });

  final int columns;
  final double startMargin, endMargin;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final width =
            (box.maxWidth -
                startMargin -
                endMargin -
                (columns - 1) * m.cardGap) /
            columns;
        return RensiSkeleton(
          child: GridView.builder(
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsetsDirectional.only(
              start: startMargin,
              end: endMargin,
              top: RensiFocusSpec.reserveOf(context),
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: m.cardGap,
              mainAxisSpacing: RensiSpace.s4,
              mainAxisExtent: width * 1.5 + 24,
            ),
            itemCount: columns * 4,
            itemBuilder: (_, __) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RensiSkeletonBox(width: width, height: width * 1.5),
                const SizedBox(height: RensiSpace.s2),
                RensiSkeletonBox.line(width: width * 0.7),
              ],
            ),
          ),
        );
      },
    );
  }
}
