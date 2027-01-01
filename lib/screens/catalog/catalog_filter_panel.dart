import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_labels.dart';

/// Panel de filtros: una fila por criterio con su valor; cada cambio se aplica
/// al momento, con la rejilla de fondo.
Future<void> showCatalogFilterPanel(
  BuildContext context,
  CatalogController controller, {
  required bool series,
}) async {
  final facets = await controller.facets();
  if (!context.mounted) return;
  final labels = CatalogLabels(context, series: series);
  await remoteNavigable(context, () => showRensiPanel<void>(
    context,
    title: labels.loc.cat_filter,
    builder: (_) =>
        _FilterRows(controller: controller, facets: facets, labels: labels),
  ));
}

class _FilterRows extends StatelessWidget {
  const _FilterRows({
    required this.controller,
    required this.facets,
    required this.labels,
  });

  final CatalogController controller;
  final CatalogFacets facets;
  final CatalogLabels labels;

  /// El valor `null` («Cualquiera») necesita distinguirse de cerrar sin elegir.
  Future<void> _pick<T extends Object>(
    BuildContext context, {
    required String title,
    required List<(T, String)> options,
    required T? current,
    required CatalogFilter Function(T? value) apply,
  }) async {
    final picked = await showRensiChoice<(T?,)>(
      context,
      title: title,
      current: (current,),
      options: [
        ((null,), labels.loc.cat_any),
        for (final o in options) ((o.$1,), o.$2),
      ],
    );
    if (picked != null) await controller.setFilter(apply(picked.$1));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final f = controller.filter;
      final loc = labels.loc;
      return ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          if (facets.genres.isNotEmpty)
            RensiListRow(
              key: const ValueKey('f:filtro:genero'),
              autofocus: true,
              title: loc.cat_genre,
              value: f.genre == null
                  ? loc.cat_any
                  : facets.genres[f.genre] ?? f.genre,
              chevron: true,
              onPressed: () => _pick<String>(
                context,
                title: loc.cat_genre,
                options: [
                  for (final g in facets.genres.entries) (g.key, g.value),
                ],
                current: f.genre,
                apply: (v) => f.copyWith(genre: () => v),
              ),
            ),
          if (facets.decades.isNotEmpty)
            RensiListRow(
              key: const ValueKey('f:filtro:decada'),
              autofocus: facets.genres.isEmpty,
              title: loc.cat_decade,
              value: f.decade == null ? loc.cat_any : labels.decade(f.decade!),
              chevron: true,
              onPressed: () => _pick<int>(
                context,
                title: loc.cat_decade,
                options: [
                  for (final d in facets.decades) (d, labels.decade(d)),
                ],
                current: f.decade,
                apply: (v) => f.copyWith(decade: () => v),
              ),
            ),
          if (controller.canSortByRating)
            RensiListRow(
              key: const ValueKey('f:filtro:nota'),
              title: loc.cat_min_rating,
              value: f.minRating == null
                  ? loc.cat_any
                  : labels.minRating(f.minRating!),
              chevron: true,
              onPressed: () => _pick<int>(
                context,
                title: loc.cat_min_rating,
                options: [
                  for (final r in const [9, 8, 7, 6, 5])
                    (r, labels.minRating(r)),
                ],
                current: f.minRating,
                apply: (v) => f.copyWith(minRating: () => v),
              ),
            ),
          RensiListRow(
            key: const ValueKey('f:filtro:estado'),
            autofocus: facets.genres.isEmpty && facets.decades.isEmpty,
            title: loc.cat_state,
            value: labels.state(f.state),
            chevron: true,
            onPressed: () => _pick<CatalogWatchState>(
              context,
              title: loc.cat_state,
              options: [
                for (final s in const [
                  CatalogWatchState.unwatched,
                  CatalogWatchState.started,
                  CatalogWatchState.watched,
                ])
                  (s, labels.state(s)),
              ],
              current: f.state == CatalogWatchState.any ? null : f.state,
              apply: (v) => f.copyWith(state: v ?? CatalogWatchState.any),
            ),
          ),
          RensiListRow(
            key: const ValueKey('f:filtro:quitar'),
            title: loc.cat_clear_filters,
            icon: RensiIcons.close,
            enabled: f.isActive,
            onPressed: () {
              Navigator.of(context).pop();
              controller.setFilter(CatalogFilter.none);
            },
          ),
        ],
      );
    },
  );
}
