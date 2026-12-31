import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';

/// Textos del catálogo que dependen de datos.
class CatalogLabels {
  CatalogLabels(this.context, {required this.series})
    : loc = context.loc,
      _int = NumberFormat.decimalPattern(
        Localizations.localeOf(context).toLanguageTag(),
      ),
      _rating = NumberFormat(
        '0.0',
        Localizations.localeOf(context).toLanguageTag(),
      );

  final BuildContext context;
  final bool series;
  final AppLocalizations loc;
  final NumberFormat _int;
  final NumberFormat _rating;

  String number(int n) => _int.format(n);
  String rating(double r) => _rating.format(r);

  String scope(CatalogScope s, List<CatalogCategory> categories) =>
      switch (s.type) {
        CatalogScopeType.recent => loc.cat_recent,
        CatalogScopeType.all =>
          series ? loc.cat_all_series : loc.cat_all_movies,
        CatalogScopeType.myList => loc.cat_my_list,
        CatalogScopeType.continueWatching => loc.cat_continue,
        CatalogScopeType.history => loc.cat_history,
        CatalogScopeType.category =>
          categories.where((c) => c.id == s.categoryId).firstOrNull?.name ?? '',
      };

  String sort(CatalogSort s) => switch (s) {
    CatalogSort.name => loc.cat_sort_name,
    CatalogSort.added => loc.cat_sort_added,
    CatalogSort.year => loc.cat_sort_year,
    CatalogSort.rating => loc.cat_sort_rating,
    CatalogSort.provider => loc.cat_sort_provider,
  };

  String state(CatalogWatchState s) => switch (s) {
    CatalogWatchState.any => loc.cat_any,
    CatalogWatchState.unwatched => loc.cat_unwatched,
    CatalogWatchState.started => loc.cat_started,
    CatalogWatchState.watched => loc.cat_watched,
  };

  String decade(int d) => '$d–${d + 9}';
  String minRating(int r) => '$r+';

  /// «2024 · Acción, Aventura · 4K · LAT». La nota ya va en el póster.
  String details(CatalogEntry e) => [
    if (e.year != null) '${e.year}',
    if (e.genre != null && e.genre!.trim().isNotEmpty) e.genre!.trim(),
    if (e.quality != null) e.quality!,
    if (e.lang != null) e.lang!,
  ].join(' · ');
}
