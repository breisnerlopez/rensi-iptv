import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';
import 'package:rensi_iptv/widgets/tmdb_cast_rail.dart';

/// Carril «Reparto»: OK en un actor abre su filmografía.
class DetailCastSection extends StatelessWidget {
  const DetailCastSection(
      {super.key, required this.credits, required this.onActor});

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
                child: Text(context.loc.cast,
                    style: RensiType.of(context).heading),
              ),
            ),
            SizedBox(height: 8 - ring),
            TmdbCastRail(
              cast: credits,
              sidePadding: m.marginH - ring,
              onActorTap: onActor,
            ),
          ],
        ),
      ),
    );
  }
}

/// Carril de títulos afines de la misma categoría.
class DetailSimilarSection extends StatelessWidget {
  const DetailSimilarSection(
      {super.key,
      required this.ownerId,
      required this.title,
      required this.items,
      required this.onOpen});

  /// Ficha a la que pertenece: el carril recuerda su foco por título.
  final String ownerId;
  final String title;
  final List<ContentItem> items;
  final ValueChanged<ContentItem> onOpen;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: RensiMetrics.of(context).sectionGap),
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
      );
}
