import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';

/// Vista «con ficha»: título, datos y sinopsis del póster enfocado, con su
/// imagen a la derecha.
class CatalogCard extends StatefulWidget {
  const CatalogCard({super.key, required this.controller, required this.series});

  final CatalogController controller;
  final bool series;

  @override
  State<CatalogCard> createState() => _CatalogCardState();
}

class _CatalogCardState extends State<CatalogCard> {
  /// El título cambia con el foco; la sinopsis y la imagen esperan a que se
  /// pare, para no pedir nada de lo que solo se cruza.
  static const Duration _rest = Duration(milliseconds: 400);

  Timer? _timer;
  CatalogEntry? _entry;
  String? _plot, _backdrop;
  bool _settled = false;

  CatalogController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.settledEntry.addListener(_follow);
    _c.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.settledEntry.removeListener(_follow);
    _c.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    if (_c.held.value) return;
    final e = _c.entryAt(_c.settled.value);
    if (e == null || e.key == _entry?.key) return;
    void apply() {
      _entry = e;
      _plot = _backdrop = null;
      _settled = false;
    }

    if (_entry == null) {
      apply();
    } else {
      setState(apply);
    }
    _timer?.cancel();
    _timer = Timer(_rest, () async {
      final (plot, backdrop) = await _c.cardOf(e);
      if (!mounted || _entry?.key != e.key) return;
      setState(() {
        _plot = plot;
        _backdrop = backdrop;
        _settled = true;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = _entry;
    if (e == null) return const SizedBox.shrink();
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final labels = CatalogLabels(context, series: widget.series);
    final image = _backdrop ?? e.image;
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(e.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.display.copyWith(color: c.text)),
              const SizedBox(height: RensiSpace.s2),
              Text(labels.details(e),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s3),
              if (_plot != null)
                Flexible(
                  child: Text(_plot!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyLarge.copyWith(color: c.text2)),
                ),
            ],
          ),
        ),
        const SizedBox(width: RensiSpace.s5),
        Expanded(
          flex: 2,
          child: !_settled || image.isEmpty
              ? const SizedBox.shrink()
              : ShaderMask(
                  // Se funde con el fondo por el lado del texto.
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (box) => LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [c.bg.withValues(alpha: 0), c.bg],
                    stops: const [0, 0.5],
                  ).createShader(box, textDirection: Directionality.of(context)),
                  child: SizedBox.expand(
                    child: RensiArtwork(
                        key: ValueKey(image),
                        url: image,
                        title: e.title,
                        alignment: Alignment.topCenter),
                  ),
                ),
        ),
      ],
    );
  }
}
