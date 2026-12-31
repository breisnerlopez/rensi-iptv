import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/widgets/tmdb_cast_rail.dart';

/// Carril «Reparto»: OK en un actor abre su filmografía.
class DetailCastSection extends StatelessWidget {
  const DetailCastSection({
    super.key,
    required this.credits,
    required this.onActor,
  });

  final List<TmdbCredit> credits;
  final ValueChanged<TmdbCredit> onActor;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final ring = RensiFocusSpec.reserveOf(context);
    return RensiFocusSection(
      child: Padding(
        padding: EdgeInsets.only(bottom: m.sectionGap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: m.marginH),
              child: Semantics(
                header: true,
                child: Text(
                  context.loc.cast,
                  style: RensiType.of(context).heading,
                ),
              ),
            ),
            SizedBox(height: 8 - ring),
            // Tope lateral: en el último, DERECHA no salta a otro carril.
            DetailKeys(
              trapVertical: false,
              child: TmdbCastRail(
                cast: credits,
                sidePadding: m.marginH - ring,
                onActorTap: onActor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Carril de títulos afines de la misma categoría.
class DetailSimilarSection extends StatelessWidget {
  const DetailSimilarSection({
    super.key,
    required this.ownerId,
    required this.title,
    required this.items,
    required this.onOpen,
  });

  /// Ficha a la que pertenece: el carril recuerda su foco por título.
  final String ownerId;
  final String title;
  final List<ContentItem> items;
  final ValueChanged<ContentItem> onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: RensiMetrics.of(context).sectionGap),
    child: DetailKeys(
      trapVertical: false,
      child: RensiCarousel.posters(
        id: 'ficha:$ownerId:similares',
        title: title,
        itemCount: items.length,
        itemId: (i) => items[i].id,
        itemBuilder: (context, i) => RensiPosterCard(
          key: ValueKey('f:ficha:similar:${items[i].id}'),
          title: parseProviderTitle(items[i].name).title,
          imageUrl: items[i].imagePath,
          onPressed: () => onOpen(items[i]),
        ),
      ),
    ),
  );
}

/// «Otras versiones»: el mismo título en otra calidad o idioma. Botones y no
/// carteles, porque lo que las distingue es la etiqueta y no la imagen.
class DetailVersionsSection extends StatelessWidget {
  const DetailVersionsSection({
    super.key,
    required this.items,
    required this.onOpen,
  });

  final List<ContentItem> items;
  final ValueChanged<ContentItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final labels = [for (final i in items) versionLabel(i.name)];
    return RensiFocusSection(
      child: Padding(
        padding: EdgeInsets.only(bottom: m.sectionGap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: m.marginH),
              child: Semantics(
                header: true,
                child: Text(
                  context.loc.fic_other_versions,
                  style: RensiType.of(context).heading,
                ),
              ),
            ),
            const SizedBox(height: 8),
            DetailKeys(
              trapVertical: false,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                padding: EdgeInsets.symmetric(horizontal: m.marginH),
                child: Row(
                  children: [
                    for (final (i, item) in items.indexed) ...[
                      if (i > 0) const SizedBox(width: 8),
                      RensiButton(
                        key: ValueKey('f:ficha:version:${item.id}'),
                        // Dos con las mismas etiquetas no se distinguirían: el
                        // nombre del proveedor sí.
                        label: labels.where((l) => l == labels[i]).length > 1
                            ? item.name.trim()
                            : labels[i],
                        onPressed: () => onOpen(item),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
