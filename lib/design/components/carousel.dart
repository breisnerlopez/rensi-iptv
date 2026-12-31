import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/components/buttons.dart';
import 'package:rensi_iptv/design/components/cards.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_focus_memory.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Cabecera de sección: título y, si hay [onAction], «Ver todo ›».
class RensiSectionTitle extends StatelessWidget {
  const RensiSectionTitle({
    super.key,
    required this.title,
    this.onAction,
    this.actionLabel,
    this.leading,
    this.trailing,
  });

  final String title;
  final VoidCallback? onAction;

  /// Por defecto, «Ver todo».
  final String? actionLabel;

  /// Margen izquierdo; por defecto el de pantalla.
  final double? leading;

  /// Texto secundario junto al título (p. ej. «n / total»).
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Padding(
      padding: EdgeInsetsDirectional.only(
          start: leading ?? m.marginH, end: m.marginH),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Semantics(
                      header: true,
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.heading.copyWith(color: c.text)),
                    ),
                  ),
                  if (trailing != null)
                    Padding(
                      padding:
                          const EdgeInsetsDirectional.only(start: RensiSpace.s3),
                      child: Text(trailing!,
                          maxLines: 1,
                          style: t.label.copyWith(color: c.text3)),
                    ),
                ],
              ),
            ),
            if (onAction != null)
              RensiButton.text(
                label: actionLabel ??
                    AppLocalizations.of(context)?.dis_see_all ??
                    '',
                trailingIcon: RensiIcons.chevronEnd,
                compact: true,
                onPressed: onAction,
              ),
          ],
        ),
      ),
    );
  }
}

/// Carril horizontal perezoso que recuerda el elemento enfocado y su
/// desplazamiento.
///
/// ```dart
/// RensiCarousel.posters(
///   id: 'inicio:populares',
///   title: 'Populares', onSeeAll: _open,
///   itemCount: items.length,
///   itemId: (i) => items[i].id,
///   itemBuilder: (context, i) => RensiPosterCard(...),
/// )
/// ```
/// Con [title] pinta la cabecera y se comporta como una unidad al enfocar.
class RensiCarousel extends StatelessWidget {
  /// Medidas a mano: [itemSize] es el tamaño TOTAL de cada elemento.
  const RensiCarousel({
    super.key,
    required this.id,
    required this.itemCount,
    required this.itemBuilder,
    required Size this.itemSize,
    this.itemId,
    this.title,
    this.titleTrailing,
    this.onSeeAll,
    this.leading,
    this.gap,
    this.reveal = const RensiReveal.minimal(),
    this.onItemFocused,
    this.controller,
  })  : _landscape = false,
        itemWidth = null;

  /// De [RensiPosterCard].
  const RensiCarousel.posters({
    super.key,
    required this.id,
    required this.itemCount,
    required this.itemBuilder,
    this.itemId,
    this.title,
    this.titleTrailing,
    this.onSeeAll,
    this.leading,
    this.gap,
    this.itemWidth,
    this.reveal = const RensiReveal.minimal(),
    this.onItemFocused,
    this.controller,
  })  : _landscape = false,
        itemSize = null;

  /// De [RensiLandscapeCard].
  const RensiCarousel.landscape({
    super.key,
    required this.id,
    required this.itemCount,
    required this.itemBuilder,
    this.itemId,
    this.title,
    this.titleTrailing,
    this.onSeeAll,
    this.leading,
    this.gap,
    this.itemWidth,
    this.reveal = const RensiReveal.minimal(),
    this.onItemFocused,
    this.controller,
  })  : _landscape = true,
        itemSize = null;

  /// Identificador estable del carril (memoria de foco y desplazamiento).
  final String id;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  /// Identificador del elemento; por defecto, su índice.
  final Object Function(int index)? itemId;
  final String? title, titleTrailing;
  final VoidCallback? onSeeAll;

  /// x donde empieza la primera imagen; por defecto el margen de pantalla.
  final double? leading;
  final double? gap;
  final double? itemWidth;
  final Size? itemSize;
  final RensiReveal reveal;
  final ValueChanged<int>? onItemFocused;
  final ScrollController? controller;
  final bool _landscape;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final reserve = itemSize == null ? RensiFocusSpec.reserveOf(context) : 0.0;
    final size = itemSize ??
        (_landscape
            ? RensiLandscapeCard.sizeOf(context, width: itemWidth)
            : RensiPosterCard.sizeOf(context, width: itemWidth));
    final extent = size.width + (gap ?? m.cardGap) - 2 * reserve;
    final start = leading ?? m.marginH;

    final list = SizedBox(
      height: size.height,
      child: RensiRevealInset(
        start: start - reserve,
        child: RensiFocusMemory(
        id: id,
        child: ListView.builder(
          key: PageStorageKey<String>('carril:$id'),
          controller: controller,
          scrollDirection: Axis.horizontal,
          cacheExtent: 480,
          itemExtent: extent,
          padding: EdgeInsetsDirectional.only(
              start: start - reserve, end: m.marginH - reserve),
          itemCount: itemCount,
          itemBuilder: (context, i) => RensiFocusMemorySlot(
            itemId: itemId?.call(i) ?? i,
            onFocusChange: onItemFocused == null
                ? null
                : (focused) {
                    if (focused) onItemFocused!(i);
                  },
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: itemBuilder(context, i),
            ),
          ),
        ),
      )),
    );

    return RensiFocusSection(
      reveal: reveal,
      child: title == null
          ? list
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RensiSectionTitle(
                  title: title!,
                  trailing: titleTrailing,
                  onAction: onSeeAll,
                  leading: start,
                ),
                SizedBox(height: RensiSpace.s2 - reserve.clamp(0, 5)),
                list,
              ],
            ),
    );
  }
}
