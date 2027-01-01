import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';

/// Marca una tarjeta de resultado en el árbol: la tecla «Resultados» y el
/// dictado llevan el foco a la primera, no a una píldora de filtro.
class SearchResultMark extends StatelessWidget {
  const SearchResultMark({super.key, required this.child});

  final Widget child;

  static bool holds(FocusNode node) =>
      node.context?.findAncestorWidgetOfExactType<SearchResultMark>() != null;

  @override
  Widget build(BuildContext context) => child;
}

/// Un título propio: póster, o tarjeta 16:9 con el logo si es un canal.
class SearchOwnedCard extends StatelessWidget {
  SearchOwnedCard({
    required this.match,
    required this.onPressed,
    this.onFocused,
    this.width,
    this.saved = false,
    String prefix = 'own',
  }) : super(key: ValueKey('$prefix:${match.dedupKey}'));

  final LocalContentMatch match;
  final VoidCallback onPressed;
  final ValueChanged<bool>? onFocused;
  final double? width;
  final bool saved;

  @override
  Widget build(BuildContext context) {
    final item = match.content;
    if (item.contentType == ContentType.liveStream) {
      return SearchResultMark(
        child: RensiLandscapeCard(
          // «LA 1 HD» y «LA 1 FHD» son canales distintos: su nombre no se toca.
          title: item.name,
          subtitle: match.playlist.name,
          imageUrl: item.imagePath,
          logo: true,
          width: width,
          onPressed: onPressed,
          onFocusChange: onFocused,
        ),
      );
    }
    // «4K - Dune (2021)» se rotula «Dune»; calidad y año van en la insignia, que
    // no se corta como el rótulo y distingue dos versiones con el mismo título.
    final keys = deriveKeys(CatalogRaw(
        name: item.name, releaseDate: item.seriesStream?.releaseDate));
    final badge = [
      if (keys.quality == '4K') '4K',
      if (keys.year != null) '${keys.year}',
    ].join(' · ');
    return SearchResultMark(
      child: RensiPosterCard(
        title: catalogTitle(item.name, keys.title),
        imageUrl: item.imagePath,
        rating: _ratingOf(context, item),
        badge: badge.isEmpty ? null : badge,
        favorite: saved,
        width: width,
        onPressed: onPressed,
        onFocusChange: onFocused,
      ),
    );
  }

  /// Nota sobre 10, o null. Las listas mandan «0» cuando no la saben.
  static String? _ratingOf(BuildContext context, ContentItem item) {
    final raw = item.vodStream?.rating ?? item.seriesStream?.rating ?? '';
    final value = double.tryParse(raw.replaceAll(',', '.')) ?? 0;
    if (value <= 0 || value > 10) return null;
    return NumberFormat('0.0', Localizations.localeOf(context).toLanguageTag())
        .format(value);
  }
}

/// Un título de TMDb que no está en ninguna lista: abre la hoja de detalle. OK
/// largo o MENU lo guarda en la lista de deseos sin entrar.
class SearchTmdbCard extends StatelessWidget {
  SearchTmdbCard({
    required this.result,
    required this.onPressed,
    required this.onToggleSaved,
    this.onFocused,
    this.width,
  }) : super(
            key: ValueKey(
                'tm:${result.tmdb.id}|${result.tmdb.mediaType.name}'));

  final GlobalSearchResult result;
  final VoidCallback onPressed, onToggleSaved;
  final ValueChanged<bool>? onFocused;
  final double? width;

  @override
  Widget build(BuildContext context) => SearchResultMark(
        child: RensiPosterCard(
          title: result.tmdb.title,
          imageUrl: result.tmdb.posterUrl,
          badge: result.tmdb.releaseYear,
          favorite: result.isWishlisted,
          width: width,
          onPressed: onPressed,
          onLongPress: onToggleSaved,
          onFocusChange: onFocused,
        ),
      );
}

/// Retrato redondo con el nombre debajo.
class SearchPersonCard extends StatelessWidget {
  SearchPersonCard({
    required this.person,
    required this.onPressed,
    required this.diameter,
  }) : super(key: ValueKey('person:${person.id}'));

  final TmdbPerson person;
  final VoidCallback onPressed;
  final double diameter;

  static Size sizeOf(BuildContext context, double diameter) {
    final t = RensiType.of(context).label;
    final line = MediaQuery.textScalerOf(context).scale(t.fontSize!) *
        t.height!;
    final ring = 2 * RensiFocusSpec.reserveOf(context);
    return Size(diameter + ring, diameter + ring + 4 + 2 * line.ceilToDouble());
  }

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    return SearchResultMark(
      child: RensiFocusable(
        kind: RensiFocusKind.ring,
        circle: true,
        onPressed: onPressed,
        semanticLabel: person.name,
        footer: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SizedBox(
            width: sizeOf(context, diameter).width,
            child: Builder(builder: (context) {
              final tone = RensiTone.of(context);
              return ExcludeSemantics(
                child: Text(
                  person.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: (tone.focused ? t.label.weight(700) : t.label)
                      .copyWith(
                          color:
                              tone.focused ? tone.primary : tone.secondary),
                ),
              );
            }),
          ),
        ),
        child: SizedBox.square(
          dimension: diameter,
          child: RensiArtwork(
            url: person.profileUrl,
            title: person.name,
            circle: true,
          ),
        ),
      ),
    );
  }
}

/// Un nombre sin imagen: estudio o género.
class SearchNameTile extends StatelessWidget {
  const SearchNameTile({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  static const double height = 56;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return SearchResultMark(
      child: RensiFocusable(
        onPressed: onPressed,
        semanticLabel: label,
        fill: c.surface2,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s3),
            child: Builder(builder: (context) {
              final tone = RensiTone.of(context);
              return Row(
                children: [
                  Icon(icon, size: 20, color: tone.secondary),
                  const SizedBox(width: RensiSpace.s2),
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.bodyStrong.copyWith(color: tone.primary)),
                    ),
                  ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// La línea bajo una fila con todo lo que no cabe en el rótulo del póster
/// enfocado: título completo, año, duración y de qué lista viene.
class SearchDataLine extends StatelessWidget {
  const SearchDataLine({super.key, required this.focused, this.duration});

  final Object? focused;
  final Duration? duration;

  static double heightOf(BuildContext context) {
    final s = RensiType.of(context).label;
    return (MediaQuery.textScalerOf(context).scale(s.fontSize!) * s.height!)
        .ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final (title, facts) = switch (focused) {
      final LocalContentMatch m => (m.content.name, _factsOf(context, m)),
      final GlobalSearchResult r => (
          r.tmdb.title,
          [
            r.tmdb.releaseYear,
            r.localMatches.isEmpty
                ? context.loc.search_not_in_lists
                : r.localMatches.first.playlist.name,
          ],
        ),
      _ => ('', const <String?>[]),
    };
    // Si el rótulo del póster ya lo dice entero, repetirlo debajo sobra: queda
    // lo que el rótulo quita (año, calidad, idioma).
    final channel = switch (focused) {
      final LocalContentMatch m =>
        m.content.contentType == ContentType.liveStream,
      _ => false,
    };
    final keys = channel ? null : deriveKeys(CatalogRaw(name: title));
    final repeated =
        _fitsInLabel(context,
        keys == null ? title : catalogTitle(title, keys.title), wide: channel);
    final rest = <String>{
      if (repeated && keys != null) ...[
        if (keys.year != null) '${keys.year}',
        ?qualityLabel(title, keys.quality),
        ?keys.lang,
      ],
      for (final s in facts)
        if (s != null && s.isNotEmpty) s,
    };
    return SizedBox(
      height: heightOf(context),
      child: Text.rich(
        TextSpan(children: [
          if (!repeated)
            TextSpan(
                text: rest.isEmpty ? title : '$title  ·  ',
                style: t.label.weight(700).copyWith(color: c.text)),
          TextSpan(text: rest.join('  ·  ')),
        ]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.label.copyWith(color: c.text2),
      ),
    );
  }

  bool _fitsInLabel(BuildContext context, String title, {required bool wide}) {
    final m = RensiMetrics.of(context);
    final painter = TextPainter(
      text: TextSpan(
          text: title, style: RensiType.of(context).label.weight(700)),
      maxLines: 1,
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width <= (wide ? m.landscapeWidth : m.posterWidth);
  }

  List<String?> _factsOf(BuildContext context, LocalContentMatch m) {
    final series = m.content.seriesStream;
    final release = series?.releaseDate ?? '';
    final episode = int.tryParse(series?.episodeRunTime ?? '') ?? 0;
    final minutes = duration?.inMinutes ?? episode;
    return [
      RegExp(r'^(19|20)\d{2}').stringMatch(release),
      if (minutes > 0) context.loc.bus_minutes(minutes),
      cleanGenre(m.content.vodStream?.genre ?? series?.genre),
      m.playlist.name,
    ];
  }
}
