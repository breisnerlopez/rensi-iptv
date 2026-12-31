import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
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
  static const Duration _minStep = Duration(milliseconds: 83);

  final CatalogFocusPool _pool = CatalogFocusPool('catálogo');
  ScrollController? _scroll;

  double _pitch = 1; // paso de fila
  double _viewport = 0;
  bool _tv = false;
  int _revision = -1;
  int _repeats = 0;
  Duration _lastMove = Duration.zero;

  /// Tecla mantenida: sin pedir carátulas y con la burbuja de posición.
  bool _fast = false;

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
    _c.removeListener(_onController);
    _scroll?.dispose();
    _pool.dispose();
    super.dispose();
  }

  void _onController() {
    if (!mounted) return;
    setState(() {});
    if (_revision == _c.revision) return;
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

  void _scrollTo(int index, {required bool animate}) {
    final s = _scroll;
    if (s == null || !s.hasClients) return;
    final row = index ~/ widget.columns;
    final top = row * _pitch;
    double to;
    if (_tv) {
      to = top; // la fila enfocada, siempre la primera
    } else {
      final now = s.offset;
      to = top < now
          ? top
          : (top + _pitch > now + _viewport ? top + _pitch - _viewport : now);
    }
    to = to.clamp(0, s.position.maxScrollExtent);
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
      if (_fast) setState(() => _fast = false);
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
    if (rows == 0 && cols == 0) return KeyEventResult.ignored;
    final total = _c.total;
    if (total == 0) return KeyEventResult.ignored;

    final repeat = event is KeyRepeatEvent;
    if (repeat) {
      final now = event.timeStamp;
      if (now > _lastMove && now - _lastMove < _minStep) {
        return KeyEventResult.handled;
      }
      _lastMove = now;
      _repeats++;
    } else {
      _repeats = 0;
      _lastMove = event.timeStamp;
    }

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
      if (!_fast) setState(() => _fast = true);
    }
    final target = (row + step).clamp(0, lastRow);
    if (target != row) {
      _moveTo(
        math.min(target * n + i % n, total - 1),
        animate: !repeat && step.abs() == 1,
      );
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
    final byKeyboard = _holds &&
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
        return NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: Stack(
            children: [
              GridView.builder(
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
                itemBuilder: (context, i) => _tile(context, i, width, labels),
              ),
              if (_fast)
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

  Widget _tile(
    BuildContext context,
    int i,
    double width,
    CatalogLabels labels,
  ) {
    final e = _c.entryAt(i);
    // El menú se ancla al póster: hace falta SU contexto.
    return Builder(
      builder: (tile) => RensiPosterCard(
        key: ValueKey('f:catalogo:$i'),
        focusNode: _pool.nodeAt(i),
        width: width,
        title: e?.title ?? '',
        imageUrl: _fast ? null : e?.image,
        // Sobre la carátula tipográfica taparía el título.
        rating: e == null || e.rating == null || e.image.isEmpty
            ? null
            : labels.rating(e.rating!),
        badge: labels.badge(e, unified: _c.isUnified),
        favorite: e?.favorite ?? false,
        watched: e?.watched ?? false,
        progress: e?.progress,
        reveal: const RensiReveal.none(),
        onFocusChange: (f) => _onTileFocus(i, f),
        onPressed: () {
          final now = _c.entryAt(i);
          if (now == null) return;
          _c.select(i);
          widget.onOpen(tile, now);
        },
        onLongPress: () {
          final now = _c.entryAt(i);
          if (now == null) return;
          _c.select(i);
          widget.onMenu(tile, now);
        },
      ),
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
