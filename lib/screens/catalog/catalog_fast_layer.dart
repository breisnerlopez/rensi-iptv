import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';

/// Geometría de la rejilla, compartida por los pósteres de verdad y por
/// [CatalogFastLayer].
@immutable
class CatalogGridGeometry {
  const CatalogGridGeometry({
    required this.columns,
    required this.width,
    required this.gap,
    required this.start,
    required this.pitch,
    required this.reserve,
  });

  final int columns;

  /// Ancho de la IMAGEN, hueco entre imágenes y margen hasta la primera.
  final double width, gap, start;

  /// De una fila a la siguiente.
  final double pitch;

  /// Lo que el anillo ocupa por encima de la imagen.
  final double reserve;

  @override
  bool operator ==(Object other) =>
      other is CatalogGridGeometry &&
      other.columns == columns &&
      other.width == width &&
      other.gap == gap &&
      other.start == start &&
      other.pitch == pitch &&
      other.reserve == reserve;

  @override
  int get hashCode => Object.hash(columns, width, gap, start, pitch, reserve);
}

/// Lo que se ve de la rejilla con la cruceta mantenida.
///
/// Cada paso cambia la pantalla entera de títulos. Hacerlo con widgets eran unos
/// 25 pósteres nuevos por paso (60–70 ms en la TV); aquí es UN pintado: tinte,
/// inicial, la carátula si ya está decodificada, los títulos de la fila
/// enfocada y el anillo. No se construye, mide ni descarga nada.
class CatalogFastLayer extends StatefulWidget {
  const CatalogFastLayer({
    super.key,
    required this.geometry,
    required this.offset,
    required this.selected,
    required this.pages,
    required this.total,
    required this.entryAt,
  });

  final CatalogGridGeometry geometry;

  /// Desplazamiento de la rejilla.
  final ValueNotifier<double> offset;
  final ValueNotifier<int> selected;

  /// Avisa de que han llegado títulos.
  final Listenable pages;
  final int total;
  final CatalogEntry? Function(int index) entryAt;

  @override
  State<CatalogFastLayer> createState() => _CatalogFastLayerState();
}

class _CatalogFastLayerState extends State<CatalogFastLayer> {
  static const int _maxCovers = 80, _maxTitles = 64;

  final Map<String, ImageInfo> _covers = {};
  final Map<String, TextPainter> _titles = {};
  final Map<String, TextPainter> _initials = {};
  double _pixelRatio = 1;

  late Listenable _repaint = _listen();
  Listenable _listen() =>
      Listenable.merge([widget.offset, widget.selected, widget.pages]);

  @override
  void didUpdateWidget(CatalogFastLayer old) {
    super.didUpdateWidget(old);
    if (old.offset != widget.offset ||
        old.selected != widget.selected ||
        old.pages != widget.pages) {
      _repaint = _listen();
    }
    if (old.geometry != widget.geometry) _forget();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pixelRatio = MediaQuery.devicePixelRatioOf(context);
    _forget();
  }

  void _forget() {
    for (final c in _covers.values) {
      c.dispose();
    }
    for (final t in [..._titles.values, ..._initials.values]) {
      t.dispose();
    }
    _covers.clear();
    _titles.clear();
    _initials.clear();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  /// La carátula, solo si ya está decodificada al tamaño del póster. La clave es
  /// la misma que usa [RensiArtwork]; no arranca ninguna descarga.
  ImageInfo? _cover(String url) {
    final known = _covers[url];
    if (known != null || url.isEmpty) return known;
    final provider = ResizeImage.resizeIfNeeded(
      (widget.geometry.width * _pixelRatio).round().clamp(1, 960),
      null,
      CachedNetworkImageProvider(url),
    );
    provider.obtainKey(ImageConfiguration.empty).then((key) {
      final status = PaintingBinding.instance.imageCache.statusForKey(key);
      if (!status.keepAlive && !status.live || status.pending) return;
      final stream = provider.resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener((info, sync) {
        // Solo interesa la que ya estaba.
        if (sync && !_covers.containsKey(url)) {
          _covers[url] = info;
        } else {
          info.dispose();
        }
      }, onError: (_, __) {});
      stream
        ..addListener(listener)
        ..removeListener(listener);
    });
    if (_covers.length > _maxCovers) {
      _covers.remove(_covers.keys.first)!.dispose();
    }
    return _covers[url];
  }

  TextPainter _text(
    Map<String, TextPainter> cache,
    String text,
    TextStyle style,
    TextDirection direction,
    TextScaler scaler, [
    int max = _maxTitles,
  ]) {
    final known = cache[text];
    if (known != null) return known;
    if (cache.length >= max) cache.remove(cache.keys.first)!.dispose();
    return cache[text] = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: widget.geometry.width);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _FastPainter(
            this,
            repaint: _repaint,
            colors: RensiColors.of(context),
            type: RensiType.of(context),
            tv: RensiFormFactor.of(context).isTv,
            direction: Directionality.of(context),
            scaler: MediaQuery.textScalerOf(context),
          ),
          size: Size.infinite,
          willChange: true,
        ),
      ),
    ),
  );
}

class _FastPainter extends CustomPainter {
  _FastPainter(
    this.state, {
    required Listenable repaint,
    required this.colors,
    required this.type,
    required this.tv,
    required this.direction,
    required this.scaler,
  }) : geometry = state.widget.geometry,
       total = state.widget.total,
       super(repaint: repaint);

  final _CatalogFastLayerState state;
  final CatalogGridGeometry geometry;
  final int total;
  final RensiColors colors;
  final RensiType type;
  final bool tv;
  final TextDirection direction;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry;
    final offset = state.widget.offset.value;
    final selected = state.widget.selected.value;
    canvas.clipRect(Offset.zero & size);
    final fill = Paint();
    final hairline = Paint()
      ..style = PaintingStyle.stroke
      ..color = colors.hairline;
    final initialStyle = type.display.copyWith(
      fontSize: g.width * 0.93,
      height: 1,
      color: colors.text.withValues(alpha: 0.12),
    );
    final titleStyle = (tv ? type.label : type.caption)
        .weight(600)
        .copyWith(color: colors.text2);

    final firstRow = (offset / g.pitch).floor().clamp(0, total);
    final lastRow = ((offset + size.height) / g.pitch).floor();
    for (var row = firstRow; row <= lastRow; row++) {
      final top = row * g.pitch - offset + g.reserve;
      for (var col = 0; col < g.columns; col++) {
        final i = row * g.columns + col;
        if (i >= total) return;
        var left = g.start + col * (g.width + g.gap);
        if (direction == TextDirection.rtl) left = size.width - left - g.width;
        final box = Rect.fromLTWH(left, top, g.width, g.width * 1.5);
        final shape = RRect.fromRectAndRadius(
          box,
          const Radius.circular(RensiRadius.image),
        );
        final e = state.widget.entryAt(i);
        final title = e?.title.trim() ?? '';
        final cover = e == null ? null : state._cover(e.image.trim());
        fill.color = title.isEmpty
            ? colors.surface2
            : RensiTitleArt.tintOf(title);
        canvas.drawRRect(shape, fill);
        if (cover != null) {
          canvas
            ..save()
            ..clipRRect(shape);
          paintImage(
            canvas: canvas,
            rect: box,
            image: cover.image,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.low,
          );
          canvas.restore();
        } else if (title.isNotEmpty) {
          final initial = state._text(
            state._initials,
            title.characters.first.toUpperCase(),
            initialStyle,
            direction,
            TextScaler.noScaling,
          );
          canvas
            ..save()
            ..clipRect(box);
          initial.paint(
            canvas,
            Offset(
              direction == TextDirection.rtl
                  ? box.left
                  : box.right - initial.width,
              box.top,
            ),
          );
          canvas.restore();
        }
        canvas.drawRRect(shape.deflate(0.5), hairline);
        // Solo la fila enfocada: a esta velocidad no se leen las demás.
        if (title.isNotEmpty && row == selected ~/ g.columns) {
          final text = state._text(
            state._titles,
            title,
            titleStyle,
            direction,
            scaler,
          );
          text.paint(
            canvas,
            Offset(
              direction == TextDirection.rtl
                  ? box.right - text.width
                  : box.left,
              box.bottom + 6,
            ),
          );
        }
        if (i == selected) _ring(canvas, box);
      }
    }
  }

  void _ring(Canvas canvas, Rect box) {
    if (tv) {
      const r = RensiFocusSpec.ringReserve;
      RensiFocusSpec.paintRing(
        canvas,
        RRect.fromRectAndRadius(
          box.inflate(r),
          const Radius.circular(RensiRadius.image + r),
        ),
        ring: colors.focus,
        dark: colors.bg,
      );
    } else {
      const w = RensiFocusSpec.touchRingWidth;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          box.deflate(w / 2),
          const Radius.circular(RensiRadius.image - w / 2),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w
          ..color = colors.accentText,
      );
    }
  }

  @override
  bool shouldRepaint(_FastPainter old) => true;
}
