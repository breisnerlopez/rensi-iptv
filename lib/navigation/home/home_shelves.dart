import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/my_list.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';

/// Las filas del Inicio que salen de la base: Mi lista y lo añadido hace poco.
/// Se rehacen solas al marcar un favorito o al sincronizar.
class HomeShelves extends ChangeNotifier {
  HomeShelves() {
    _subs = [
      EventBus().on<dynamic>('favorites_changed').listen((_) => _loadMine()),
      EventBus().on<dynamic>('catalogue_changed').listen((_) => load()),
    ];
  }

  static const int limit = 13;

  late final List<StreamSubscription<dynamic>> _subs;
  bool _disposed = false;

  List<MyListCard> myList = const [];
  List<ContentItem> movies = const [], series = const [];

  /// Categorías que no deben asomar, tal como estaban al cargar.
  Set<String>? _excluded;

  Future<Set<String>> _readExcluded() async => {
        ...await UserPreferences.getHiddenCategories(),
        if (!ParentalService.instance.isUnlocked)
          ...await UserPreferences.getLockedCategories(),
      };

  /// Al volver al Inicio: bloquear u ocultar una categoría (o poner el PIN) no
  /// avisa a nadie, y sus títulos seguirían a la vista.
  Future<void> refreshIfFiltered() async {
    try {
      final now = await _readExcluded();
      if (!_disposed && _excluded != null && !setEquals(now, _excluded)) {
        await load();
      }
    } catch (_) {
      // Sin preferencias legibles se queda lo que había.
    }
  }

  Future<void> load() async {
    await _loadMine();
    final playlist = AppState.currentPlaylist;
    if (playlist == null) return;
    try {
      final excluded = _excluded = await _readExcluded();
      Future<List<ContentItem>> recent(bool series) async {
        final repo = CatalogRepository(playlist: playlist, series: series);
        // Un M3U no dice cuándo se añadió nada: ordenar sería inventárselo.
        if (!repo.canSortByAdded) return const [];
        final entries = await repo.page(
          CatalogQuery(
              scope: const CatalogScope(CatalogScopeType.recent),
              excludedCategoryIds: excluded),
          offset: 0,
          limit: limit,
        );
        return [
          for (final e in entries)
            if (await repo.resolve(e) case final item?) item,
        ];
      }

      final m = await recent(false);
      final s = await recent(true);
      if (_disposed) return;
      movies = m;
      series = s;
      notifyListeners();
    } catch (_) {
      // Sin estas filas el Inicio sigue siendo el Inicio.
    }
  }

  Future<void> _loadMine() async {
    try {
      final mine = await MyList.favorites(limit: limit);
      if (_disposed) return;
      myList = mine;
      notifyListeners();
    } catch (_) {
      // Igual que arriba.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
