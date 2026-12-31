import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

/// Ventana sobre los canales de un grupo: sabe cuántos hay y va trayendo solo
/// las páginas que se miran. Retiene [maxPages]; las demás se vuelven a pedir.
class LiveChannelPager extends ChangeNotifier {
  LiveChannelPager(this.source, this.group);

  final LiveChannelSource source;
  final LiveGroup group;

  static const int maxPages = 8;

  final LinkedHashMap<int, List<ContentItem>> _pages = LinkedHashMap();
  final Set<int> _loading = {};
  final Map<int, Timer> _retries = {};
  bool _disposed = false;

  /// Lo que se espera antes de volver a pedir una página que falló.
  static const Duration retryDelay = Duration(seconds: 2);

  /// Consultas hechas (tests: ninguna pide la lista entera).
  @visibleForTesting
  int queries = 0;

  int get length => group.count;

  @visibleForTesting
  int get loadedItems => _pages.values.fold(0, (n, p) => n + p.length);

  /// El canal [index], o null mientras llega su página (que queda pedida).
  ContentItem? at(int index) {
    final n = index ~/ LiveChannelSource.pageSize;
    final page = _pages.remove(n);
    if (page == null) {
      _load(n);
      return null;
    }
    _pages[n] = page; // la más reciente, al final
    final i = index % LiveChannelSource.pageSize;
    return i < page.length ? page[i] : null;
  }

  /// Trae ya la página vecina cuando [index] se acerca a ella: bajando deprisa,
  /// las filas llegan con su canal puesto.
  void warm(int index) {
    const size = LiveChannelSource.pageSize;
    for (final near in [index + size ~/ 2, index - size ~/ 4]) {
      if (near >= 0 && near < length && !_pages.containsKey(near ~/ size)) {
        _load(near ~/ size);
      }
    }
  }

  Future<void> _load(int n) async {
    if (_disposed || _retries.containsKey(n) || !_loading.add(n)) return;
    queries++;
    List<ContentItem> page;
    try {
      page = await source.page(group, n * LiveChannelSource.pageSize);
    } catch (_) {
      _loading.remove(n);
      if (_disposed) return;
      // No se guarda: sería una página vacía para siempre.
      _retries[n] = Timer(retryDelay, () {
        _retries.remove(n);
        if (!_disposed) notifyListeners();
      });
      return;
    }
    _loading.remove(n);
    if (_disposed) return;
    _pages[n] = page;
    while (_pages.length > maxPages) {
      _pages.remove(_pages.keys.first);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _retries.values) {
      t.cancel();
    }
    super.dispose();
  }
}
