import 'dart:async';

import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';

/// Un favorito de «Mi lista», que es global: junta los de todas las listas.
class MyListCard {
  const MyListCard(this.content, this.origin, this.fromActivePlaylist,
      [this.favIds = const [], this.wishKey]);

  final ContentItem content;

  /// La lista de la que salió: hay que apuntar a ella para reproducirlo.
  final Playlist origin;
  final bool fromActivePlaylist;

  /// TODAS las filas de favoritos que se resumen en esta tarjeta. Al ordenar se
  /// escriben todas: la posición es de la tarjeta, no de una fila cualquiera.
  final List<String> favIds;

  /// Su título de TMDb como clave de deseo (`603|movie`), si se conoce por
  /// alguna de sus copias.
  final String? wishKey;

  static String? wishKeyOf(ContentItem c) {
    if (c.vodStream?.tmdbId case final id? when id > 0) return '$id|movie';
    if (c.seriesStream?.tmdbId case final id? when id > 0) return '$id|tv';
    return null;
  }

  String get key => '${origin.id}:${content.contentType.name}:${content.id}';
}

/// Favoritos y títulos de TMDb guardados.
class MyListData {
  const MyListData(this.favorites, this.wishlist);
  final List<MyListCard> favorites;
  final List<TmdbSearchResult> wishlist;

  bool get isEmpty => favorites.isEmpty && wishlist.isEmpty;
  int get length => favorites.length + wishlist.length;
}

abstract final class MyList {
  static String _titleKey(String name, ContentType type) =>
      GlobalSearchService.titleDedupKey(name, type);

  /// Los favoritos de todas las listas, en el orden del usuario.
  ///
  /// Un mismo título guardado desde dos listas es UNA tarjeta (con la clave de
  /// título y año de la búsqueda); se prefiere la copia de la lista activa, que
  /// se abre sin cambiar de credenciales, y si no la más reciente.
  ///
  /// [filter]: solo lo que puede asomar en el Inicio.
  static Future<List<MyListCard>> favorites(
      {int? limit, HomeFilter? filter}) async {
    final repo = FavoritesRepository();
    final activeId = AppState.currentPlaylist?.id;
    final cards = <String, MyListCard>{};
    final ids = <String, List<String>>{};
    final wishKeys = <String, String>{};
    for (final f in await repo.getAllFavoritesAcrossPlaylists()) {
      final resolved = await repo.resolveFavorite(f);
      // Su lista se borró: no hay con qué abrirlo.
      if (resolved == null) continue;
      if (filter != null &&
          !await filter.showsItem(resolved.origin.id, resolved.content)) {
        continue;
      }
      final active = resolved.origin.id == activeId;
      final key =
          _titleKey(resolved.content.name, resolved.content.contentType);
      if (limit != null && cards.length >= limit && !cards.containsKey(key)) {
        break;
      }
      (ids[key] ??= []).add(f.id);
      if (MyListCard.wishKeyOf(resolved.content) case final wish?) {
        wishKeys[key] ??= wish;
      }
      final kept = cards[key];
      if (kept == null || (active && !kept.fromActivePlaylist)) {
        cards[key] = MyListCard(resolved.content, resolved.origin, active);
      }
    }
    return [
      for (final e in cards.entries)
        MyListCard(e.value.content, e.value.origin, e.value.fromActivePlaylist,
            ids[e.key]!, wishKeys[e.key]),
    ];
  }

  static Future<MyListData> load() async {
    final mine = await favorites();
    final owned = {
      for (final c in mine) _titleKey(c.content.name, c.content.contentType),
    };
    // Por su id también: Trakt puede traerlo con el título en otro idioma.
    final ids = {for (final c in mine) c.wishKey};
    return MyListData(mine, [
      // Lo que ya se tiene no se repite como «guardado».
      for (final t in await TmdbWishlistService.getItems())
        if (!ids.contains('${t.id}|${t.mediaType.name}') &&
            !owned.contains(_titleKey(t.title, typeOf(t))))
          t,
    ]);
  }

  static ContentType typeOf(TmdbSearchResult t) =>
      t.mediaType == TmdbMediaType.tv ? ContentType.series : ContentType.vod;

  /// Abre [card]. Si es de otra lista, apunta a la suya en el mismo tick antes
  /// de navegar y vuelve a la activa al cerrar: lo que se guarde mientras tanto
  /// (historial, favorito) es de su lista, y lo de después, de la activa.
  static Future<void> open(
      MyListCard card, FutureOr<void> Function(ContentItem) onOpen) async {
    if (card.fromActivePlaylist) {
      await onOpen(card.content);
      return;
    }
    final previous = AppState.currentPlaylist;
    final service = GlobalSearchService()..repointTo(card.origin);
    try {
      await onOpen(card.content);
    } finally {
      if (previous != null) service.repointTo(previous);
    }
  }
}
