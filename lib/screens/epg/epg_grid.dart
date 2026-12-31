import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/guia_icons.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/epg/epg_format.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

/// Medidas de la rejilla por dispositivo (REVISION-DISENO §3.10).
@immutable
class EpgGridMetrics {
  const EpgGridMetrics({
    required this.rowHeight,
    required this.rowGap,
    required this.channelWidth,
    required this.gap,
    required this.hourWidth,
    required this.compactChannel,
  });

  static const tv = EpgGridMetrics(
      rowHeight: 40, rowGap: 4, channelWidth: 216, gap: 16, hourWidth: 288,
      compactChannel: false);
  static const tablet = EpgGridMetrics(
      rowHeight: 56, rowGap: 4, channelWidth: 200, gap: 8, hourWidth: 240,
      compactChannel: false);
  static const phone = EpgGridMetrics(
      rowHeight: 56, rowGap: 4, channelWidth: 72, gap: 6, hourWidth: 200,
      compactChannel: true);

  final double rowHeight, rowGap, channelWidth, gap, hourWidth;

  /// Solo logo y número: en un teléfono el nombre se come la rejilla.
  final bool compactChannel;

  double get extent => rowHeight + rowGap;
  double get perSecond => hourWidth / 3600;

  static EpgGridMetrics of(BuildContext context) =>
      switch (RensiFormFactor.of(context)) {
        RensiFormFactor.tv => tv,
        RensiFormFactor.tablet => tablet,
        RensiFormFactor.phone => phone,
      };
}

/// La rejilla: regla horaria y filas. Vertical perezoso (`ListView` de altura
/// fija) y horizontal pintado: cada fila es UN pintor que dibuja solo las celdas
/// que caen en la ventana, sin un widget por programa.
class EpgGrid extends StatefulWidget {
  const EpgGrid({
    super.key,
    required this.controller,
    required this.metrics,
    required this.focused,
    required this.touch,
    this.playingChannelId,
    this.onTapCell,
    this.onTapChannel,
    this.onLongPress,
    this.leading,
  });

  final EpgGuideController controller;
  final EpgGridMetrics metrics;

  /// La rejilla tiene el foco del mando: se pinta la placa.
  final bool focused;
  final bool touch;

  /// Canal que se está viendo, para marcarlo.
  final String? playingChannelId;
  final void Function(int row, EpgCell cell)? onTapCell;
  final void Function(int row)? onTapChannel;
  final void Function(int row, EpgCell? cell)? onLongPress;

  /// A la izquierda de la regla horaria.
  final Widget? leading;

  static const double rulerHeight = 24;

  @override
  State<EpgGrid> createState() => _EpgGridState();
}

class _EpgGridState extends State<EpgGrid>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  final EpgTextCache _texts = EpgTextCache();
  late final AnimationController _fling;

  EpgGuideController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _fling = AnimationController.unbounded(vsync: this)..addListener(_onFling);
    _c.focus.addListener(_sync);
    _c.addListener(_sync);
    if (widget.touch) _scroll.addListener(_onScroll);
    _sync();
  }

  @override
  void dispose() {
    _c.focus.removeListener(_sync);
    _c.removeListener(_sync);
    _scroll.dispose();
    _fling.dispose();
    _texts.clear();
    super.dispose();
  }

  /// Lleva la lista a la fila que dice el controlador.
  void _sync() {
    if (!mounted) return;
    void jump() {
      if (!mounted ||
          !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions) {
        return;
      }
      final extent = widget.metrics.extent;
      // Con el dedo, la posición la pone el dedo.
      if (widget.touch && (_scroll.offset / extent).floor() == _c.topRow) {
        return;
      }
      final to = math.min(_c.topRow * extent, _scroll.position.maxScrollExtent);
      if ((_scroll.offset - to).abs() > 0.5) _scroll.jumpTo(to);
    }

    jump();
    // La lista puede haber crecido en este mismo fotograma.
    WidgetsBinding.instance.addPostFrameCallback((_) => jump());
  }

  void _onScroll() {
    final top = (_scroll.offset / widget.metrics.extent).floor();
    if (top >= 0) _c.setTopRow(top);
  }

  // --- Arrastre horizontal ------------------------------------------------------------

  double _flingAt = 0;
  bool get _rtl => Directionality.of(context) == TextDirection.rtl;
  double get _dir => _rtl ? 1 : -1;

  void _onFling() {
    final d = _fling.value - _flingAt;
    _flingAt = _fling.value;
    _c.drag(_dir * d / widget.metrics.perSecond);
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() < kMinFlingVelocity) return;
    _flingAt = 0;
    _fling.value = 0;
    _fling.animateWith(ClampingScrollSimulation(position: 0, velocity: v));
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.metrics;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return LayoutBuilder(builder: (context, box) {
      final timeline = math.max(1.0, box.maxWidth - m.channelWidth - m.gap);
      final height = math.max(0.0, box.maxHeight - EpgGrid.rulerHeight - 4);
      final span = (timeline / m.perSecond).round();
      final rows = math.max(1, ((height + m.rowGap) / m.extent).floor());
      if (span != _c.span || rows != _c.rows) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _c.setMetrics(span: span, rows: rows);
        });
      }
      final scaler = MediaQuery.textScalerOf(context);
      final list = ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.zero,
        physics: widget.touch ? null : const NeverScrollableScrollPhysics(),
        // Con el mando se salta de fila en fila: lo de fuera no hace falta.
        cacheExtent: widget.touch ? m.extent * 3 : 0,
        itemExtent: m.extent,
        itemCount: _c.channels.length,
        itemBuilder: (context, row) => _EpgRow(
          key: ValueKey('epg:fila:$row'),
          grid: widget,
          row: row,
          texts: _texts,
          scaler: scaler,
        ),
      );
      final body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: EpgGrid.rulerHeight,
            child: Row(children: [
              SizedBox(
                  width: m.channelWidth + m.gap,
                  child: widget.leading ?? const SizedBox()),
              Expanded(
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _RulerPainter(
                      controller: _c,
                      metrics: m,
                      colors: c,
                      style: t.label,
                      texts: _texts,
                      scaler: scaler,
                      rtl: _rtl,
                    ),
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 4),
          Expanded(child: list),
        ],
      );
      if (!widget.touch) return body;
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragDown: (_) => _fling.stop(),
        onHorizontalDragUpdate: (d) =>
            _c.drag(_dir * (d.primaryDelta ?? 0) / m.perSecond),
        onHorizontalDragEnd: _onDragEnd,
        child: body,
      );
    });
  }
}

/// Textos ya medidos. Componer texto es lo caro de pintar una guía; las mismas
/// celdas se repintan en cada pulsación.
class EpgTextCache {
  static const int _max = 500;
  final LinkedHashMap<(String, int, int), TextPainter> _map = LinkedHashMap();

  TextPainter get(String text, double width, TextStyle style, TextScaler scaler,
      TextDirection direction) {
    final w = width.floor();
    final key = (
      text,
      w,
      Object.hash(style.color, style.fontSize, style.fontWeight, scaler)
    );
    final hit = _map.remove(key);
    if (hit != null) return _map[key] = hit;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      ellipsis: '…',
      textScaler: scaler,
      textDirection: direction,
    )..layout(maxWidth: w.toDouble());
    _map[key] = painter;
    if (_map.length > _max) _map.remove(_map.keys.first)!.dispose();
    return painter;
  }

  void clear() {
    for (final p in _map.values) {
      p.dispose();
    }
    _map.clear();
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.controller,
    required this.metrics,
    required this.colors,
    required this.style,
    required this.texts,
    required this.scaler,
    required this.rtl,
  }) : super(
            repaint: Listenable.merge([controller.viewStart, controller.now]));

  final EpgGuideController controller;
  final EpgGridMetrics metrics;
  final RensiColors colors;
  final TextStyle style;
  final EpgTextCache texts;
  final TextScaler scaler;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final view = controller.viewStart.value;
    final per = metrics.perSecond;
    final step = metrics.hourWidth / 2 < 90 ? 3600 : 1800;
    final first = (view / step).floor() * step;
    final now = controller.now.value;
    final nowX = (now - view) * per;
    final label = texts.get(epgClock(now), 120,
        style.weight(700).copyWith(color: colors.accentText), scaler,
        TextDirection.ltr);
    // En el sentido de lectura; la hora actual no se sale por los bordes.
    final labelX =
        (nowX - label.width / 2).clamp(0.0, size.width).toDouble();
    final showNow = nowX >= 0 && nowX <= size.width;
    for (var t = first; (t - view) * per < size.width; t += step) {
      final p = texts.get(epgClock(t), 120, style.copyWith(color: colors.text2),
          scaler, TextDirection.ltr);
      final x = (t - view) * per;
      if (x < 0 && x > -p.width) continue; // a medias no se lee
      if (showNow &&
          x < labelX + label.width + 8 &&
          x + p.width + 8 > labelX) {
        continue; // la hora actual manda sobre la marca que pisa
      }
      p.paint(
          canvas,
          Offset(rtl ? size.width - x - p.width : x,
              (size.height - 4 - p.height) / 2));
    }
    if (!showNow) return;
    final at = rtl ? size.width - nowX : nowX;
    final left = math.min(rtl ? size.width - labelX - label.width : labelX,
        size.width - label.width);
    label.paint(canvas, Offset(left, (size.height - 4 - label.height) / 2));
    canvas.drawCircle(Offset(at, size.height - 4), 4,
        Paint()..color = colors.accentText);
  }

  @override
  bool shouldRepaint(_RulerPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.colors != colors ||
      oldDelegate.scaler != scaler ||
      oldDelegate.rtl != rtl;
}

class _EpgRow extends StatefulWidget {
  const _EpgRow({
    super.key,
    required this.grid,
    required this.row,
    required this.texts,
    required this.scaler,
  });
  final EpgGrid grid;
  final int row;
  final EpgTextCache texts;
  final TextScaler scaler;

  @override
  State<_EpgRow> createState() => _EpgRowState();
}

class _EpgRowState extends State<_EpgRow> {
  EpgGuideController get _c => widget.grid.controller;

  // Solo las dos filas implicadas se rehacen al mover el foco.
  bool _active = false;
  int _cursor = 0;
  bool _onChannel = false;

  @override
  void initState() {
    super.initState();
    _c.focus.addListener(_onFocus);
    _read();
  }

  @override
  void didUpdateWidget(_EpgRow old) {
    super.didUpdateWidget(old);
    _read();
  }

  @override
  void dispose() {
    _c.focus.removeListener(_onFocus);
    super.dispose();
  }

  void _read() {
    final f = _c.focus.value;
    _active = f.row == widget.row;
    _cursor = _active ? f.cursor : 0;
    _onChannel = _active && f.onChannel;
  }

  void _onFocus() {
    final was = (_active, _cursor, _onChannel);
    _read();
    if (mounted && was != (_active, _cursor, _onChannel)) setState(() {});
  }

  EpgCell? _cellAtX(double dx, double width) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final x = rtl ? width - dx : dx;
    final t = _c.viewStart.value + x / widget.grid.metrics.perSecond;
    return _c.cellAt(_c.channels[widget.row], t.round());
  }

  @override
  Widget build(BuildContext context) {
    if (widget.row >= _c.channels.length) return const SizedBox();
    final m = widget.grid.metrics;
    final channel = _c.channels[widget.row];
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final lit = _active && widget.grid.focused;
    final painter = EpgRowPainter(
      controller: _c,
      channel: channel,
      metrics: m,
      colors: c,
      style: t.body,
      texts: widget.texts,
      scaler: widget.scaler,
      rtl: rtl,
      active: lit,
      cursor: lit && !_onChannel ? _cursor : null,
      noInfo: context.loc.epg_no_info,
      onTap: widget.grid.onTapCell == null
          ? null
          : (cell) => widget.grid.onTapCell!(widget.row, cell),
    );
    final timeline = RepaintBoundary(
      child: CustomPaint(size: Size.infinite, painter: painter),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: m.rowGap),
      child: Row(children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.grid.onTapChannel == null
              ? null
              : () => widget.grid.onTapChannel!(widget.row),
          onLongPress: widget.grid.onLongPress == null
              ? null
              : () => widget.grid.onLongPress!(widget.row, null),
          child: SizedBox(
            width: m.channelWidth,
            height: m.rowHeight,
            child: _ChannelCell(
              channel: channel,
              metrics: m,
              active: lit,
              focused: lit && _onChannel,
              playing: channel.id == widget.grid.playingChannelId,
            ),
          ),
        ),
        SizedBox(width: m.gap),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: widget.grid.onTapCell == null
                  ? null
                  : (d) {
                      final cell = _cellAtX(d.localPosition.dx, box.maxWidth);
                      if (cell != null) {
                        widget.grid.onTapCell!(widget.row, cell);
                      }
                    },
              onLongPressStart: widget.grid.onLongPress == null
                  ? null
                  : (d) => widget.grid.onLongPress!(widget.row,
                      _cellAtX(d.localPosition.dx, box.maxWidth)),
              child: timeline,
            ),
          ),
        ),
      ]),
    );
  }
}

class _ChannelCell extends StatelessWidget {
  const _ChannelCell({
    required this.channel,
    required this.metrics,
    required this.active,
    required this.focused,
    required this.playing,
  });
  final EpgChannelRef channel;
  final EpgGridMetrics metrics;
  final bool active, focused, playing;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final tone = focused ? RensiToneData.plate(c) : RensiToneData.resting(c);
    final logo = SizedBox.square(
      dimension: metrics.compactChannel ? 36 : 32,
      child: RensiArtwork(url: channel.logo, title: channel.name, logo: true),
    );
    final number = Text(
      '${channel.number}',
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: (metrics.compactChannel ? t.caption : t.label)
          .copyWith(color: focused ? tone.secondary : c.text3),
    );
    return Semantics(
      button: true,
      selected: playing,
      label: '${channel.number} ${channel.name}',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: focused
              ? c.focus
              : active
                  ? c.surface3
                  : metrics.compactChannel
                      ? c.surface
                      : null,
          borderRadius: RensiRadius.controlAll,
        ),
        child: Stack(fit: StackFit.expand, children: [
          if (playing)
            PositionedDirectional(
              start: 0,
              top: (metrics.rowHeight - RensiFocusSpec.emberVertical.height) / 2,
              child: SizedBox.fromSize(
                size: RensiFocusSpec.emberVertical,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: focused ? c.onFocusAccent : c.accent,
                    borderRadius: RensiRadius.fullAll,
                  ),
                ),
              ),
            ),
          if (metrics.compactChannel)
            Center(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(width: 28, child: number),
                logo,
              ]),
            )
          else
            Row(children: [
              const SizedBox(width: RensiSpace.s1),
              SizedBox(width: 38, child: number),
              const SizedBox(width: RensiSpace.s1),
              logo,
              const SizedBox(width: RensiSpace.s2),
              Expanded(
                // Entero en dos líneas antes que cortado en una.
                child: Text(
                  channel.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.weight(700).copyWith(
                      height: 1.15,
                      color: focused || active ? tone.primary : c.text2),
                ),
              ),
              if (channel.hasArchive)
                Icon(GuiaIcons.archive,
                    size: 14, color: focused ? tone.secondary : c.text3),
              const SizedBox(width: RensiSpace.s2),
            ]),
        ]),
      ),
    );
  }
}

/// Pinta los programas visibles de un canal.
class EpgRowPainter extends CustomPainter {
  EpgRowPainter({
    required this.controller,
    required this.channel,
    required this.metrics,
    required this.colors,
    required this.style,
    required this.texts,
    required this.scaler,
    required this.rtl,
    required this.active,
    required this.cursor,
    required this.noInfo,
    this.onTap,
  }) : super(
            repaint: Listenable.merge(
                [controller.viewStart, controller.now, controller.data]));

  final EpgGuideController controller;
  final EpgChannelRef channel;
  final EpgGridMetrics metrics;
  final RensiColors colors;
  final TextStyle style;
  final EpgTextCache texts;
  final TextScaler scaler;
  final bool rtl, active;

  /// Instante enfocado en esta fila, o null.
  final int? cursor;
  final String noInfo;
  final void Function(EpgCell cell)? onTap;

  /// Celdas dibujadas en el último fotograma de cada fila (tests).
  @visibleForTesting
  static final Map<String, int> painted = {};

  static const double _cellGap = 3;

  List<EpgCell> _visible(double width) {
    final view = controller.viewStart.value;
    return controller.cells(channel, view.floor(),
        (view + width / metrics.perSecond).ceil());
  }

  Rect _rect(EpgCell cell, Size size) {
    final view = controller.viewStart.value;
    final per = metrics.perSecond;
    // Lo que sale por los bordes se recorta aquí: el título de un programa
    // empezado hace rato se lee desde el borde.
    final a = math.max(0.0, (cell.start - view) * per);
    final b = math.min(size.width, (cell.end - view) * per);
    final right = math.max(a + 1, b - (b < size.width ? _cellGap : 0));
    return rtl
        ? Rect.fromLTRB(size.width - right, 0, size.width - a, size.height)
        : Rect.fromLTRB(a, 0, right, size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final now = controller.now.value;
    final cells = _visible(size.width);
    if (kDebugMode) painted[channel.key] = cells.length;
    final fill = Paint();
    const radius = Radius.circular(RensiRadius.image);
    for (final cell in cells) {
      final rect = _rect(cell, size);
      final shape = RRect.fromRectAndRadius(rect, radius);
      final focused = cursor != null && cell.contains(cursor!);
      final p = cell.programme;
      canvas.drawRRect(
          shape,
          fill
            ..color = focused
                ? colors.focus
                : active
                    ? colors.surface3
                    : colors.surfaceLow);
      if (p != null && p.isLiveAt(now)) {
        // Lo ya emitido, con una veladura: el progreso se lee en la celda.
        final view = controller.viewStart.value;
        final x = ((now - view) * metrics.perSecond).clamp(0.0, size.width);
        final done = rtl
            ? Rect.fromLTRB(size.width - x, 0, rect.right, size.height)
            : Rect.fromLTRB(rect.left, 0, x, size.height);
        if (done.width > 0) {
          canvas
            ..save()
            ..clipRRect(shape)
            ..drawRect(
                done,
                fill
                  ..color = focused
                      ? colors.onFocus.withValues(alpha: 0.10)
                      : colors.text.withValues(alpha: 0.06))
            ..restore();
        }
      }
    }
    final x = (now - controller.viewStart.value) * metrics.perSecond;
    Rect? crossed; // el título que hay donde cae «ahora»
    for (final cell in cells) {
      final rect = _rect(cell, size);
      final focused = cursor != null && cell.contains(cursor!);
      final p = cell.programme;
      if (cell.loading || rect.width < 48) continue;
      final past = p != null && p.end <= now && !channel.hasArchive;
      final color = focused
          ? colors.onFocus
          : active
              ? (p == null ? colors.text2 : colors.text)
              : (p == null || past ? colors.text3 : colors.text2);
      var room = rect.width - 20;
      final bell = p != null && controller.hasReminder(channel, p);
      if (bell && room > 60) {
        room -= 18;
        final icon = texts.get(
          String.fromCharCode(GuiaIcons.reminderOn.codePoint),
          24,
          TextStyle(
            fontFamily: GuiaIcons.reminderOn.fontFamily,
            package: GuiaIcons.reminderOn.fontPackage,
            fontSize: style.fontSize,
            color: focused ? colors.onFocusAccent : colors.accentText,
          ),
          TextScaler.noScaling,
          TextDirection.ltr,
        );
        icon.paint(
            canvas,
            Offset(rtl ? rect.left + 8 : rect.right - 8 - icon.width,
                (size.height - icon.height) / 2));
      }
      final text = texts.get(p?.title ?? noInfo, room,
          (focused ? style.weight(700) : style).copyWith(color: color), scaler,
          rtl ? TextDirection.rtl : TextDirection.ltr);
      final at = Offset(rtl ? rect.right - 10 - text.width : rect.left + 10,
          (size.height - text.height) / 2);
      text.paint(canvas, at);
      final box = at & text.size;
      final nowX = rtl ? size.width - x : x;
      if (box.left - 2 <= nowX && nowX <= box.right + 2) crossed = box;
    }
    // Línea de «ahora», partida entre filas a propósito: cada una pinta la suya.
    // Donde hay un título se interrumpe: ni lo tacha ni pasa por detrás.
    if (x >= 0 && x <= size.width) {
      fill.color = colors.accentText;
      final left = rtl ? size.width - x - 1 : x - 1;
      final gap = crossed;
      if (gap == null) {
        canvas.drawRect(Rect.fromLTWH(left, 0, 2, size.height), fill);
      } else {
        canvas
          ..drawRect(Rect.fromLTRB(left, 0, left + 2, gap.top), fill)
          ..drawRect(
              Rect.fromLTRB(left, gap.bottom, left + 2, size.height), fill);
      }
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) => [
        for (final cell in _visible(size.width))
          if (!cell.loading)
            CustomPainterSemantics(
              key: ValueKey('${channel.key}:${cell.start}'),
              rect: _rect(cell, size),
              properties: SemanticsProperties(
                button: true,
                label: cell.programme == null
                    ? '${channel.name}, $noInfo'
                    : '${cell.programme!.title}, ${channel.name}, '
                        '${epgRange(cell.start, cell.end)}',
                selected: cursor != null && cell.contains(cursor!),
                textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                onTap: onTap == null ? null : () => onTap!(cell),
              ),
            ),
      ];

  @override
  bool shouldRepaint(EpgRowPainter oldDelegate) =>
      oldDelegate.channel != channel ||
      oldDelegate.active != active ||
      oldDelegate.cursor != cursor ||
      oldDelegate.colors != colors ||
      oldDelegate.style != style ||
      oldDelegate.scaler != scaler ||
      oldDelegate.rtl != rtl ||
      oldDelegate.metrics != metrics ||
      oldDelegate.noInfo != noInfo;

  @override
  bool shouldRebuildSemantics(EpgRowPainter oldDelegate) =>
      shouldRepaint(oldDelegate);
}
