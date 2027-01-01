// La pestaña Buscar de «Manejar la TV»: lo que se escribe, los resultados por
// tipo y las dos listas de la portada («Seguir viendo» y «Ver después»). Busca
// la TV en su catálogo; aquí solo se guarda lo que contesta.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/commands/areas/companion_commands.dart';
import 'companion_controller.dart';
import 'companion_models.dart';

class CompanionSearchModel extends ChangeNotifier {
  CompanionSearchModel(
    this.controller, {
    this.debounce = const Duration(milliseconds: 350),
    this.pageSize = 12,
  });

  final CompanionController controller;
  final Duration debounce;
  final int pageSize;

  /// En el orden en que se enseñan.
  static const types = [CatalogEntry.vod, CatalogEntry.show, CatalogEntry.live];

  String _query = '';
  String get query => _query;
  bool get hasQuery => _query.trim().isNotEmpty;

  bool _loading = false;
  bool get loading => _loading;

  String? _error;

  /// Código de por qué no se pudo buscar, o null.
  String? get error => _error;

  final Map<String, List<TvEntry>> _results = {};
  final Map<String, bool> _more = {};
  final Set<String> _loadingMore = {};

  List<TvEntry> resultsOf(String type) => _results[type] ?? const [];
  bool hasMore(String type) => _more[type] ?? false;
  bool isLoadingMore(String type) => _loadingMore.contains(type);
  bool get isEmpty => types.every((t) => resultsOf(t).isEmpty);
  int get total => types.fold(0, (n, t) => n + resultsOf(t).length);

  Timer? _timer;
  int _turn = 0;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Lo escrito en el buscador. Busca al dejar de teclear.
  void setQuery(String value) {
    if (value == _query) return;
    _query = value;
    _timer?.cancel();
    _turn++;
    if (!hasQuery) {
      _results.clear();
      _more.clear();
      _loading = false;
      _error = null;
      return _notify();
    }
    _loading = true;
    _notify();
    _timer = Timer(debounce, () => unawaited(_run()));
  }

  /// Repite la búsqueda (tras un error o al recuperar la conexión).
  Future<void> again() {
    _timer?.cancel();
    _turn++;
    if (!hasQuery) return Future.value();
    _loading = true;
    _notify();
    return _run();
  }

  Future<void> _run() async {
    final turn = _turn, q = _query.trim();
    final replies = await Future.wait([
      for (final t in types)
        controller.searchCatalog(q, t, limit: pageSize),
    ]);
    if (turn != _turn || _disposed) return;
    _results.clear();
    _more.clear();
    _error = null;
    for (final (i, r) in replies.indexed) {
      if (r.ok) {
        _results[types[i]] = TvEntry.listFromWire(r.data['items']);
        _more[types[i]] = r.data['more'] == true;
      } else {
        _error ??= r.error;
      }
    }
    // Con algo que enseñar, un tipo que falló no tapa a los demás.
    if (!isEmpty) _error = null;
    _loading = false;
    _notify();
  }

  Future<void> loadMore(String type) async {
    if (_loadingMore.contains(type) || !hasMore(type)) return;
    final turn = _turn, have = resultsOf(type);
    _loadingMore.add(type);
    _notify();
    final r = await controller.searchCatalog(_query.trim(), type,
        offset: have.length, limit: pageSize);
    _loadingMore.remove(type);
    if (turn != _turn || _disposed) return;
    if (r.ok) {
      final known = {for (final e in have) e.id};
      _results[type] = [
        ...have,
        for (final e in TvEntry.listFromWire(r.data['items']))
          if (known.add(e.id)) e,
      ];
      _more[type] = r.data['more'] == true;
    } else {
      _more[type] = false;
    }
    _notify();
  }

  // ── Portada ───────────────────────────────────────────────────────────────

  List<TvEntry>? _continue, _later;

  /// null = aún no se sabe.
  List<TvEntry>? get continueWatching => _continue;
  List<TvEntry>? get watchLater => _later;

  bool _libraryLoading = false;
  bool get libraryLoading => _libraryLoading;

  String? _libraryError;
  String? get libraryError => _libraryError;

  Future<void> loadLibrary() async {
    if (_libraryLoading) return;
    _libraryLoading = true;
    _notify();
    final replies = await Future.wait(
        [controller.continueWatching(), controller.watchLater()]);
    if (_disposed) return;
    final [cont, later] = replies;
    _libraryError = null;
    if (cont.ok) {
      _continue = TvEntry.listFromWire(cont.data['items']);
    } else {
      _libraryError = cont.error;
    }
    if (later.ok) {
      _later = TvEntry.listFromWire(later.data['items']);
    } else {
      _libraryError ??= later.error;
    }
    _libraryLoading = false;
    _notify();
  }

  /// [entry] se guardó o se quitó de «Ver después»: se refleja sin esperar.
  void markSaved(TvEntry entry, bool saved) {
    final later = _later;
    if (later != null) {
      _later = [
        if (saved && !later.any((e) => e.id == entry.id))
          entry.withSaved(true),
        for (final e in later)
          if (saved || e.id != entry.id) e,
      ];
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
