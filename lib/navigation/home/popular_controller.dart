import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/navigation/title_menu.dart';
import 'package:rensi_iptv/redesign/search_detail_sheet.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';

/// Datos del carril «Populares» (mes / año / siempre).
///
/// Se esconde solo: sin clave de TMDb, o si no hay nada, [results] queda vacío
/// y el Inicio no enseña ni el carril ni un error por algo opcional. Al cambiar
/// de periodo conserva la lista anterior hasta que llega la nueva.
class PopularController extends ChangeNotifier {
  final GlobalSearchService _service = GlobalSearchService();

  PopularWindow window = PopularWindow.month;
  List<GlobalSearchResult> results = const [];

  bool _available = false;
  bool _started = false;
  bool _disposed = false;
  int _token = 0;
  Locale? _locale;

  Future<void> start(Locale locale) async {
    _locale = locale;
    if (_started) return;
    _started = true;
    try {
      _available = await TmdbCredentialsService.getCredential() != null;
    } catch (_) {
      _available = false; // sin almacén seguro = sin clave
    }
    if (_available) await _load();
  }

  Future<void> _load() async {
    final token = ++_token;
    List<GlobalSearchResult> next;
    try {
      next = await _service.popular(window, locale: _locale!);
    } catch (_) {
      next = const [];
    }
    if (_disposed || token != _token || next.isEmpty) return;
    results = next;
    notifyListeners();
  }

  void select(PopularWindow w) {
    if (w == window) return;
    window = w;
    notifyListeners();
    _load();
  }

  static String windowLabel(BuildContext context, PopularWindow w) =>
      switch (w) {
        PopularWindow.month => context.loc.popular_window_month,
        PopularWindow.year => context.loc.popular_window_year,
        PopularWindow.allTime => context.loc.popular_window_all_time,
      };

  static bool owned(GlobalSearchResult r) => r.localMatches.isNotEmpty;

  static ContentItem itemOf(GlobalSearchResult r) => owned(r)
      ? r.localMatches.first.content
      : ContentItem(
          'tmdb:${r.tmdb.id}',
          r.tmdb.title,
          r.tmdb.posterUrl,
          r.tmdb.mediaType == TmdbMediaType.tv
              ? ContentType.series
              : ContentType.vod,
        );

  void open(BuildContext context, GlobalSearchResult r,
      void Function(ContentItem) onOpen) {
    void local(LocalContentMatch m) {
      // Un título popular puede estar en OTRA lista: hay que apuntar a ella
      // antes de navegar.
      _service.openLocalMatch(m);
      onOpen(m.content);
    }

    if (owned(r)) {
      local(r.localMatches.first); // el servicio ordena primero el exacto
      return;
    }
    SearchDetailSheet.show(
      context,
      result: r,
      service: _service,
      onPlayLocal: local,
      onToggleWishlist: () => _toggleWishlist(r),
      onActorTap: (credit) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SearchRedesign(
            onOpen: onOpen,
            initialPerson: TmdbPerson(
              id: credit.id,
              name: credit.name,
              profilePath: credit.profilePath,
            ),
          ),
        ),
      ),
    );
  }

  /// Lo que falte en la lista (sinopsis, id de la ficha) lo pone TMDb.
  static HomeSpotlight spotlightOf(GlobalSearchResult r) {
    final base = HomeSpotlight.item(itemOf(r));
    final overview = r.tmdb.overview?.trim() ?? '';
    return base.withDetail(
      synopsis: overview.isEmpty ? null : overview,
      tmdbId: r.tmdb.mediaType == TmdbMediaType.movie ? r.tmdb.id : null,
    );
  }

  /// «Más opciones»: si el título está en alguna lista, es el de esa lista.
  Future<void> menu(BuildContext tile, GlobalSearchResult r) {
    final local = r.localMatches.firstOrNull;
    return local == null
        ? TitleMenu.showWish(tile, r.tmdb, toggle: () => _toggleWishlist(r))
        : TitleMenu.show(tile, local.content, origin: local.playlist);
  }

  Future<bool> _toggleWishlist(GlobalSearchResult r) async {
    final bool saved;
    try {
      saved = await TmdbWishlistService.toggle(r.tmdb);
    } catch (_) {
      return r.isWishlisted;
    }
    if (!_disposed) {
      results = [
        for (final x in results)
          x.tmdb.id == r.tmdb.id && x.tmdb.mediaType == r.tmdb.mediaType
              ? x.copyWith(isWishlisted: saved)
              : x,
      ];
      notifyListeners();
    }
    return saved;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
