import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/database/database.dart' show AppDatabase;
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/unified_catalog.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_alphabet.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Lo que cada sección recuerda entre sesiones (viaja en la copia).
class CatalogSettings {
  const CatalogSettings({
    this.sort = CatalogSort.name,
    this.filter = CatalogFilter.none,
    this.scope = const CatalogScope(CatalogScopeType.recent),
    this.source,
    this.active,
    this.withCard = false,
  });

  final CatalogSort sort;
  final CatalogFilter filter;
  final CatalogScope scope;

  /// Lista que se mira: null = la activa, [allSources] = todas juntas, u otro
  /// valor = el id de esa lista.
  final String? source;
  static const String allSources = '*';

  /// La lista activa cuando se eligió [source]. Al cambiar de lista activa la
  /// elección deja de valer: el raíl decía una fuente y el catálogo, otra.
  final String? active;

  /// Vista «con ficha»: una fila de pósteres y arriba los datos del enfocado.
  final bool withCard;

  CatalogSettings copyWith({
    CatalogSort? sort,
    CatalogFilter? filter,
    CatalogScope? scope,
    String? Function()? source,
    String? active,
    bool? withCard,
  }) => CatalogSettings(
    sort: sort ?? this.sort,
    filter: filter ?? this.filter,
    scope: scope ?? this.scope,
    source: source != null ? source() : this.source,
    active: active ?? this.active,
    withCard: withCard ?? this.withCard,
  );

  /// Los filtros no se guardan: al volver otro día, la sección parecía vacía
  /// por algo que ya nadie recordaba haber puesto.
  String encode() => jsonEncode({
    'sort': sort.name,
    'scope': scope.key,
    if (source != null) 'source': source,
    if (source != null && active != null) 'active': active,
    if (withCard) 'card': true,
  });

  /// Nunca lanza: una preferencia ilegible vuelve a los valores por defecto.
  factory CatalogSettings.decode(String? raw) {
    if (raw == null) return const CatalogSettings();
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const CatalogSettings();
      final scope = j['scope'], source = j['source'];
      return CatalogSettings(
        sort: CatalogSort.values.firstWhere(
          (s) => s.name == j['sort'],
          orElse: () => CatalogSort.name,
        ),
        scope:
            CatalogScope.parse(scope is String ? scope : null) ??
            const CatalogScope(CatalogScopeType.recent),
        source: source is String ? source : null,
        active: j['active'] is String ? j['active'] as String : null,
        withCard: j['card'] == true,
      );
    } catch (_) {
      return const CatalogSettings();
    }
  }
}

/// Dónde estaba el foco en cada categoría, por identificador del título. Se
/// guarda en el dispositivo para sobrevivir a la muerte del proceso.
class CatalogFocusMemory {
  static const _max = 10;
  static Map<String, (String, int)>? _cache;
  static Timer? _save;

  static Future<Map<String, (String, int)>> _load() async {
    final cached = _cache;
    if (cached != null) return cached;
    final out = <String, (String, int)>{};
    try {
      final j = jsonDecode(await UserPreferences.getCatalogFocus() ?? '{}');
      if (j is Map) {
        j.forEach((k, v) {
          if (v is List && v.length == 2 && v[0] is String && v[1] is int) {
            out['$k'] = (v[0] as String, v[1] as int);
          }
        });
      }
    } catch (_) {
      /* memoria ilegible: se empieza de cero */
    }
    return _cache = out;
  }

  static Future<(String, int)?> read(String key) async => (await _load())[key];

  static void write(String key, String id, int index) {
    final c = _cache;
    if (c == null) return;
    c.remove(key);
    c[key] = (id, index);
    while (c.length > _max) {
      c.remove(c.keys.first);
    }
    // Se escribe al parar, no en cada pulsación.
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 600), flush);
  }

  static Future<void> flush() async {
    _save?.cancel();
    _save = null;
    final c = _cache;
    if (c == null) return;
    await UserPreferences.setCatalogFocus(
      jsonEncode({
        for (final e in c.entries) e.key: [e.value.$1, e.value.$2],
      }),
    );
  }

  @visibleForTesting
  static void reset() {
    _save?.cancel();
    _save = null;
    _cache = null;
  }
}

enum CatalogStatus {
  /// Consulta en curso y nada que enseñar todavía.
  loading,
  ready,
  empty,

  /// La lista aún no se ha descargado por primera vez.
  syncing,

  /// Categoría con control parental: no se enseña hasta el PIN.
  locked,
  error,
}

enum CatalogActionResult { on, off, failed }

/// Estado del catálogo de una sección. La rejilla le pide títulos por posición
/// y él trae de la base solo las páginas cercanas a lo que se ve.
class CatalogController extends ChangeNotifier {
  CatalogController({
    required this.series,
    Playlist? playlist,
    this.initialScope,
  }) : _playlist = playlist ?? AppState.currentPlaylist;

  static const int pageSize = 70;
  static const int _maxPages = 12;

  /// «Añadido recientemente» es una ventana, no otra vista de todo.
  static const int recentLimit = 500;

  final bool series;

  /// Abierto en una categoría concreta («Ver todo»): empieza ahí, sin filtros,
  /// y no cambia lo que la sección recuerda.
  final CatalogScope? initialScope;
  final Playlist? _playlist;
  CatalogReader? _repo;

  /// Las fuentes que se están viendo; más de una solo en «Todas las fuentes».
  List<CatalogRepository> _sources = const [];

  /// Listas guardadas, para el selector de fuente.
  List<Playlist> playlists = const [];
  final FavoritesRepository _favorites = FavoritesRepository();

  Playlist? get playlist => _playlist;
  bool get withCard => _settings.withCard;

  /// Fuente elegida; null = la lista activa.
  String? get source => _settings.source;
  bool get isUnified => _sources.length > 1;

  Future<CatalogFacets> facets() async {
    final found = await _repo!.facets({..._hidden, ..._locked});
    _genreNames = found.genres;
    return found;
  }

  /// El nombre del género filtrado, como lo escribe el proveedor.
  String genreName(String key) => _genreNames[key] ?? key;
  Map<String, String> _genreNames = const {};
  bool get canSortByRating => _repo?.canSortByRating ?? false;

  List<CatalogCategory> categories = const [];
  int allCount = 0;
  Map<CatalogScopeType, int> personalCounts = const {};
  Set<String> _hidden = const {};
  Set<String> _locked = const {};

  CatalogSettings _settings = const CatalogSettings();
  CatalogScope get scope => _settings.scope;
  CatalogSort get sort => _settings.sort;
  CatalogFilter get filter => _settings.filter;

  CatalogStatus status = CatalogStatus.loading;
  int total = 0;

  /// Iniciales de la lista agrupadas para la tira, según el idioma de la app.
  CatalogAlphabet _alphabet = CatalogAlphabet.empty;
  List<CatalogLetter> _initials = const [];
  List<CatalogLetter> get letters => _alphabet.letters;

  String _language = 'es';
  set language(String code) {
    if (code == _language) return;
    _language = code;
    _alphabet = CatalogAlphabet(_initials, code);
  }

  void _setInitials(List<CatalogLetter> raw) {
    _initials = raw;
    _alphabet = CatalogAlphabet(raw, _language);
  }

  /// 0–1 mientras se calculan las claves de filas antiguas; null si no toca.
  double? indexing;

  /// Posición enfocada. Aparte del resto para que moverse no reconstruya la
  /// rejilla: solo la escuchan el contador y la línea de datos.
  final ValueNotifier<int> selected = ValueNotifier(0);

  /// [selected] en reposo: no cambia mientras se mantiene la cruceta. Es la que
  /// escuchan el contador, la línea de datos, la ficha y la tira.
  final ValueNotifier<int> settled = ValueNotifier(0);

  /// Ha llegado una página de títulos. Aparte de los avisos del controlador para
  /// que solo se rehagan los pósteres que la esperaban, no la pantalla.
  final ValueNotifier<int> pages = ValueNotifier(0);

  /// Lo que depende del título en reposo.
  late final Listenable settledEntry = Listenable.merge([
    settled,
    pages,
    held,
  ]);

  /// La cruceta está mantenida: solo se traen los títulos que se enseñan.
  final ValueNotifier<bool> held = ValueNotifier(false);
  bool get _moving => held.value;
  set moving(bool on) {
    if (_disposed || on == _moving) return;
    held.value = on;
    if (!on) select(selected.value);
  }

  /// Cambia cuando la rejilla debe recolocarse en [selected].
  int revision = 0;

  final Map<int, List<CatalogEntry>> _pages = {};
  final Set<int> _stale = {};
  int _wantFirst = 0, _wantLast = 0;
  bool _fetching = false;

  /// Hay una consulta nueva en camino. Hasta que llegue, [query] sigue siendo la
  /// anterior: una página pedida ahora acabaría en la rejilla equivocada.
  bool _opening = false;
  bool _disposed = false;
  int _generation = 0;
  Timer? _syncPoll;
  final List<StreamSubscription<dynamic>> _subs = [];

  bool isLocked(String categoryId) {
    final repo = _repo;
    if (repo is! UnifiedCatalog) return _locked.contains(categoryId);
    final members = repo.members(categoryId);
    return members.isNotEmpty && members.every(_locked.contains);
  }

  CatalogQuery get query => _queryFor(_settings);

  CatalogQuery _queryFor(CatalogSettings s) => CatalogQuery(
    scope: s.scope,
    sort: s.sort,
    filter: s.scope.isPersonal ? CatalogFilter.none : s.filter,
    excludedCategoryIds: {..._hidden, ..._locked},
    provisional: indexing != null,
  );

  /// Mientras se ordena un catálogo antiguo no hay con qué ordenar ni filtrar:
  /// se ve en el orden de la lista y estas opciones esperan.
  bool get canSort => scope.isSortable && indexing == null;
  bool get canFilter => !scope.isPersonal && indexing == null;

  List<CatalogSort> get availableSorts => [
    CatalogSort.name,
    if (_repo?.canSortByAdded ?? false) CatalogSort.added,
    CatalogSort.year,
    if (_repo?.canSortByRating ?? false) CatalogSort.rating,
    CatalogSort.provider,
  ];

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _syncPoll?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    CatalogFocusMemory.flush();
    unawaited(_repo?.dispose().catchError((_) {}));
    selected.dispose();
    settled.dispose();
    held.dispose();
    pages.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ Carga

  Future<void> init() async {
    final playlist = _playlist;
    if (playlist == null) {
      status = CatalogStatus.empty;
      notifyListeners();
      return;
    }
    _subs
      ..add(EventBus().on<dynamic>('catalogue_changed').listen((_) => reload()))
      ..add(
        EventBus()
            .on<dynamic>('favorites_changed')
            .listen((_) => refreshUserState()),
      )
      ..add(
        EventBus()
            .on<dynamic>('history_changed')
            .listen((_) => refreshUserState()),
      );
    _settings = CatalogSettings.decode(
      await UserPreferences.getCatalogView(series: series),
    );
    final start = initialScope;
    if (start != null) {
      _settings = CatalogSettings(
          sort: sort, scope: start, withCard: _settings.withCard);
    } else {
      try {
        playlists = await PlaylistService.getPlaylists();
      } catch (e) {
        debugPrint('[catálogo] fuentes: ${scrubCredentials(e)}');
      }
    }
    if (_disposed) return;
    final chosenWith = _settings.active;
    if (chosenWith != null && chosenWith != playlist.id) {
      _settings = _settings.copyWith(
        source: () => null,
        scope: scope.type == CatalogScopeType.category
            ? const CatalogScope(CatalogScopeType.all)
            : null,
      );
    }
    _useSource();
    await _startIndexing();
  }

  /// Monta el lector de la fuente elegida. Una lista que ya no existe vuelve a
  /// la activa.
  void _useSource() {
    final active = _playlist!;
    final all = [active, ...playlists.where((p) => p.id != active.id)];
    final chosen = source;
    final List<Playlist> used;
    if (chosen == CatalogSettings.allSources && all.length > 1) {
      used = all;
    } else {
      final one = all.where((p) => p.id == chosen).firstOrNull;
      if (one == null) _settings = _settings.copyWith(source: () => null);
      used = [one ?? active];
    }
    unawaited(_repo?.dispose().catchError((_) {}));
    _sources = [
      for (final p in used) CatalogRepository(playlist: p, series: series),
    ];
    _repo = _sources.length > 1 ? UnifiedCatalog(_sources) : _sources.single;
  }

  Future<void> setSource(String? next) async {
    if (next == source) return;
    _generation++;
    _settings = _settings.copyWith(
      source: () => next,
      active: _playlist?.id,
      // Los géneros y décadas elegidos son de la otra lista.
      filter: CatalogFilter.none,
      // Las categorías son de cada lista.
      scope: scope.type == CatalogScopeType.category
          ? const CatalogScope(CatalogScopeType.all)
          : null,
    );
    unawaited(UserPreferences.setCatalogView(_settings.encode(), series: series));
    _useSource();
    _clear(CatalogStatus.loading);
    await _startIndexing();
  }

  /// Abre el catálogo y, si es la primera vez tras actualizar, calcula claves e
  /// índices en segundo plano.
  Future<void> _startIndexing() async {
    final sources = _sources;
    var pending = 0;
    try {
      for (final s in sources) {
        pending += await s.pendingKeys();
      }
      final ready = await getIt<AppDatabase>().hasCatalogIndexes;
      if (_disposed || !identical(sources, _sources)) return;
      indexing = pending == 0 && ready ? null : 0;
    } catch (e) {
      // La apertura de abajo dará el error con su botón de reintentar.
      debugPrint('[catálogo] claves: ${scrubCredentials(e)}');
      indexing = null;
    }
    await reload();
    if (indexing != null) unawaited(_index(sources, pending));
  }

  /// Relee categorías y rejilla conservando dónde estaba el foco.
  Future<void> reload() async {
    final gen = ++_generation;
    _repo?.invalidate();
    try {
      await _loadPanel();
      if (gen != _generation) return;
      final id = scope.categoryId;
      if (id != null && !categories.any((c) => c.id == id)) {
        // La categoría recordada ya no existe, o está oculta.
        _settings = _settings.copyWith(
          scope: const CatalogScope(CatalogScopeType.recent),
        );
      }
      await _open(_settings);
    } catch (e) {
      if (gen == _generation) _fail(e);
    }
  }

  Future<void> _loadPanel() async {
    final hidden = await UserPreferences.getHiddenCategories();
    final locked = await UserPreferences.getLockedCategories();
    _hidden = hidden.toSet();
    _locked =
        locked.isNotEmpty &&
            !ParentalService.instance.isUnlocked &&
            await ParentalService.instance.hasPin()
        ? locked.toSet().difference(_hidden)
        : const {};
    final repo = _repo!;
    final all = await repo.categories(_hidden);
    // Si «Todas» es además lo que se va a abrir, se prepara ya: el recuento sale
    // de lo preparado en vez de recorrer el catálogo dos veces.
    final opening = _queryFor(_settings);
    final sameAsOpening = opening.scope.type == CatalogScopeType.all &&
        !opening.filter.isActive;
    if (sameAsOpening) await repo.prepare(opening);
    final count = await repo.count(
      sameAsOpening
          ? opening
          : CatalogQuery(
              scope: const CatalogScope(CatalogScopeType.all),
              excludedCategoryIds: {..._hidden, ..._locked},
            ),
    );
    categories = all;
    allCount = count;
    await _loadPersonalCounts();
  }

  Future<void> _loadPersonalCounts() async {
    final out = <CatalogScopeType, int>{};
    for (final t in const [
      CatalogScopeType.continueWatching,
      CatalogScopeType.myList,
      CatalogScopeType.history,
    ]) {
      out[t] = await _repo!.count(
        CatalogQuery(
          scope: CatalogScope(t),
          excludedCategoryIds: {..._hidden, ..._locked},
        ),
      );
    }
    personalCounts = out;
  }

  String _memoryKey(CatalogScope s) =>
      '${isUnified ? CatalogSettings.allSources : _sources.single.playlist.id}'
      '|${series ? 's' : 'm'}|${s.key}';

  /// Abre [next]: total, iniciales y primera página se cambian de golpe. Lo
  /// anterior sigue en pantalla mientras tanto, salvo que tarde.
  Future<void> _open(CatalogSettings next, {int? at}) async {
    final gen = ++_generation;
    _opening = false;
    final categoryId = next.scope.categoryId;
    if (categoryId != null && isLocked(categoryId)) {
      _settings = next;
      _clear(CatalogStatus.locked);
      return;
    }
    _opening = true;
    final slow = Timer(const Duration(milliseconds: 150), () {
      if (gen != _generation) return;
      _settings = next;
      _clear(CatalogStatus.loading);
    });
    try {
      final repo = _repo!;
      final q = _queryFor(next);
      await repo.prepare(q);
      var n = await repo.count(q);
      if (next.scope.type == CatalogScopeType.recent && n > recentLimit) {
        n = recentLimit;
      }
      final marks = n > 0 && q.isAlphabetical
          ? await repo.letters(q)
          : <CatalogLetter>[];
      var index = 0;
      var first = <CatalogEntry>[];
      if (n > 0) {
        final saved = at == null
            ? await CatalogFocusMemory.read(_memoryKey(next.scope))
            : null;
        index = (at ?? saved?.$2 ?? 0).clamp(0, n - 1);
        first = await _page(q, index ~/ pageSize, n);
        if (saved != null &&
            (index % pageSize >= first.length ||
                first[index % pageSize].key != saved.$1)) {
          // El título se movió (refresco, otro orden): se busca por su id.
          index = (await repo.indexOf(q, saved.$1) ?? index).clamp(0, n - 1);
          first = await _page(q, index ~/ pageSize, n);
        }
      }
      var state = n > 0 ? CatalogStatus.ready : CatalogStatus.empty;
      if (n == 0 && allCount == 0 && !next.scope.isPersonal) {
        final only = isUnified ? null : _sources.single.playlist;
        if (only != null &&
            only.type == PlaylistType.xtream &&
            await UserPreferences.getLastSync(only.id) == null) {
          state = CatalogStatus.syncing;
        }
      }
      if (gen != _generation) return;
      _settings = next;
      _opening = false;
      _pages.clear();
      _stale.clear();
      if (n > 0) _pages[index ~/ pageSize] = first;
      total = n;
      _setInitials(marks);
      status = state;
      selected.value = settled.value = index;
      _wantFirst = _wantLast = index;
      revision++;
      _pollWhileSyncing();
      notifyListeners();
      unawaited(_pump());
    } catch (e) {
      if (gen == _generation) {
        _settings = next;
        _fail(e);
      }
    } finally {
      slow.cancel();
      if (gen == _generation) _opening = false;
    }
  }

  void _clear(CatalogStatus s) {
    _pages.clear();
    _stale.clear();
    _setInitials(const []);
    total = 0;
    status = s;
    notifyListeners();
  }

  void _fail(Object e) {
    debugPrint('[catálogo] ${scrubCredentials(e)}');
    _clear(CatalogStatus.error);
  }

  Future<void> retry() {
    _clear(CatalogStatus.loading);
    return reload();
  }

  /// La primera sincronización no avisa por el bus; se mira hasta que llega.
  void _pollWhileSyncing() {
    _syncPoll?.cancel();
    _syncPoll = status == CatalogStatus.syncing
        ? Timer(const Duration(seconds: 4), reload)
        : null;
  }

  /// Claves primero (90 % del avance) e índices después. Si se cambia de fuente
  /// a mitad, lo hecho queda hecho y sigue la próxima vez.
  Future<void> _index(List<CatalogRepository> sources, int pending) async {
    bool stopped() => _disposed || !identical(sources, _sources);
    void report(double p) {
      if (stopped()) return;
      indexing = p;
      notifyListeners();
    }

    try {
      var before = 0.0;
      for (final s in sources) {
        final mine = await s.pendingKeys();
        final share = pending == 0 ? 0.0 : mine / pending;
        await s.backfill(
          total: mine,
          isCancelled: stopped,
          onProgress: (p) =>
              report((0.9 * (before + p * share)).clamp(0, 0.9)),
        );
        before += share;
      }
      if (stopped()) return;
      await getIt<AppDatabase>()
          .createCatalogIndexes(onProgress: (p) => report(0.9 + 0.1 * p));
    } catch (e) {
      debugPrint('[catálogo] claves: ${scrubCredentials(e)}');
    }
    if (stopped()) return;
    indexing = null;
    await reload();
  }

  // ---------------------------------------------------------------- Páginas

  Future<List<CatalogEntry>> _page(CatalogQuery q, int page, int n) {
    final offset = page * pageSize;
    final limit = (n - offset).clamp(0, pageSize);
    return _repo!.page(q, offset: offset, limit: limit);
  }

  /// El título en [index], o null si su página aún no ha llegado.
  CatalogEntry? entryAt(int index) {
    final page = _pages[index ~/ pageSize];
    final i = index % pageSize;
    return page == null || i >= page.length ? null : page[i];
  }

  /// La rejilla enseña [first]–[last]: se traen esas páginas y una vecina por
  /// lado. Una sola consulta a la vez, y siempre la más cercana a lo que se ve
  /// AHORA: lo pedido por el camino al bajar deprisa nunca llega a consultarse.
  void showRange(int first, int last) {
    _wantFirst = first;
    _wantLast = last;
    unawaited(_pump());
  }

  int? _nextPage() {
    if (total == 0) return null;
    final lastPage = (total - 1) ~/ pageSize;
    final a = (_wantFirst ~/ pageSize).clamp(0, lastPage);
    final b = (_wantLast ~/ pageSize).clamp(0, lastPage);
    for (final p in [
      for (var i = a; i <= b; i++) i,
      if (!_moving) ...[b + 1, a - 1],
    ]) {
      if (p < 0 || p > lastPage) continue;
      if (!_pages.containsKey(p) || _stale.contains(p)) return p;
    }
    return null;
  }

  Future<void> _pump() async {
    if (_fetching) return;
    _fetching = true;
    try {
      while (!_disposed && !_opening && status == CatalogStatus.ready) {
        final p = _nextPage();
        if (p == null) break;
        final gen = _generation;
        final settings = _settings;
        final rows = await _page(query, p, total);
        if (gen != _generation || !identical(settings, _settings)) continue;
        _stale.remove(p);
        _pages[p] = rows;
        _evict();
        if (!_disposed) pages.value++;
      }
    } catch (e) {
      debugPrint('[catálogo] página: ${scrubCredentials(e)}');
    } finally {
      _fetching = false;
    }
  }

  void _evict() {
    if (_pages.length <= _maxPages) return;
    final centre = (_wantFirst + _wantLast) ~/ 2 ~/ pageSize;
    final far = _pages.keys.toList()
      ..sort((a, b) => (b - centre).abs().compareTo((a - centre).abs()));
    for (final p in far.take(_pages.length - _maxPages)) {
      _pages.remove(p);
      _stale.remove(p);
    }
  }

  @visibleForTesting
  int get loadedEntries => _pages.values.fold(0, (n, p) => n + p.length);

  // ------------------------------------------------------------- Selección

  void select(int index) {
    if (total == 0) return;
    selected.value = index.clamp(0, total - 1);
    if (_moving) return;
    settled.value = selected.value;
    final e = entryAt(selected.value);
    if (e != null) {
      CatalogFocusMemory.write(_memoryKey(scope), e.key, selected.value);
    }
  }

  /// Inicial del título en [index], para la burbuja y el selector de letra.
  String? letterAt(int index) => _alphabet.labelAt(index);

  // --------------------------------------------------------------- Cambios

  Future<void> setScope(CatalogScope next) async {
    if (next == scope && status != CatalogStatus.error) return;
    await _change(_settings.copyWith(scope: next));
  }

  /// El orden y los filtros nuevos empiezan arriba: la posición anterior no
  /// significa nada en la lista nueva.
  Future<void> setSort(CatalogSort next) =>
      _change(_settings.copyWith(sort: next), at: 0);

  Future<void> setFilter(CatalogFilter next) =>
      _change(_settings.copyWith(filter: next), at: 0);

  void setWithCard(bool on) {
    _settings = _settings.copyWith(withCard: on);
    // La fila cambia de sitio: que la rejilla se recoloque.
    revision++;
    if (initialScope == null) {
      unawaited(
          UserPreferences.setCatalogView(_settings.encode(), series: series));
    }
    notifyListeners();
  }

  Future<void> _change(CatalogSettings next, {int? at}) async {
    if (initialScope == null) {
      unawaited(UserPreferences.setCatalogView(next.encode(), series: series));
    }
    await _open(next, at: at);
  }

  /// Mi lista, historial… se ven en su propio orden: ahí no hay letras.
  bool get canJumpToLetter =>
      !scope.isPersonal && allCount > 0 && indexing == null;

  CatalogSettings get _alphabetical => _settings.copyWith(
    sort: CatalogSort.name,
    scope: scope.isSortable ? scope : const CatalogScope(CatalogScopeType.all),
  );

  /// Iniciales a las que [goToLetter] puede ir desde aquí, aunque el orden
  /// actual no sea por nombre.
  Future<List<CatalogLetter>> pickerLetters() async =>
      query.isAlphabetical
          ? letters
          : CatalogAlphabet(
              await _repo!.letters(_queryFor(_alphabetical)), _language,
            ).letters;

  /// Lleva la selección al primer título de [letter]. Si el orden no es por
  /// nombre lo cambia, y devuelve true para que la pantalla lo avise.
  Future<bool> goToLetter(String letter) async {
    var switched = false;
    if (!query.isAlphabetical) {
      switched = true;
      await _change(_alphabetical, at: 0);
    }
    // Sin títulos en esa letra, la siguiente que tenga.
    final to = _alphabet.offsetOf(letter, from: switched ? -1 : selected.value);
    if (to == null || total == 0) return switched;
    await jumpTo(to);
    return switched;
  }

  Future<void> jumpTo(int index) async {
    // La lista pudo vaciarse (una recarga) con la tira A–Z abierta.
    if (total == 0 || _opening) return;
    final i = index.clamp(0, total - 1);
    final p = i ~/ pageSize;
    if (!_pages.containsKey(p)) {
      final gen = _generation;
      final settings = _settings;
      final rows = await _page(query, p, total);
      if (gen != _generation || !identical(settings, _settings)) return;
      _pages[p] = rows;
    }
    _wantFirst = _wantLast = i;
    _evict();
    select(i);
    revision++;
    notifyListeners();
  }

  Future<void> unlocked() => reload();

  // ---------------------------------------------------- Marcas del usuario

  /// Mi lista o el historial cambiaron (aquí, en la ficha o en el reproductor).
  Future<void> refreshUserState() async {
    if (_repo == null) return;
    // En «Todas las fuentes» las colecciones se preparan una vez por consulta.
    if (scope.isPersonal || filter.state != CatalogWatchState.any) {
      _repo!.invalidate();
    }
    try {
      await _loadPersonalCounts();
      if (_disposed) return;
      if (scope.isPersonal || filter.state != CatalogWatchState.any) {
        // El propio contenido de la rejilla depende de esto.
        await _open(_settings, at: null);
        return;
      }
      // Se releen las páginas visibles sin vaciarlas: nada parpadea.
      _stale.addAll(_pages.keys);
      notifyListeners();
      await _pump();
    } catch (e) {
      debugPrint('[catálogo] marcas: ${scrubCredentials(e)}');
    }
  }

  CatalogRepository _sourceOf(CatalogEntry e) =>
      _sources.firstWhere((s) => s.playlist.id == e.playlist.id);

  Future<ContentItem?> resolve(CatalogEntry e) => _sourceOf(e).resolve(e);

  /// Panel de la lista de [p], que puede no ser la activa.
  static IptvRepository? _panelOf(Playlist p) {
    if (p.type != PlaylistType.xtream) return null;
    if (p.id == AppState.currentPlaylist?.id &&
        AppState.xtreamCodeRepository != null) {
      return AppState.xtreamCodeRepository;
    }
    final url = p.url, user = p.username, pass = p.password;
    if (url == null || user == null || pass == null) return null;
    return IptvRepository(
        ApiConfig(baseUrl: url, username: user, password: pass), p.id);
  }

  Future<CatalogActionResult> toggleFavorite(CatalogEntry e) async {
    final active = AppState.currentPlaylist;
    try {
      final item = await resolve(e);
      if (item == null) return CatalogActionResult.failed;
      // Mi lista se guarda en la lista activa: prestársela a la de este título
      // mientras se escribe.
      AppState.currentPlaylist = e.playlist;
      final now = await _favorites.toggleFavorite(item);
      e.favorite = now;
      notifyListeners();
      return now ? CatalogActionResult.on : CatalogActionResult.off;
    } catch (err) {
      debugPrint('[catálogo] mi lista: ${scrubCredentials(err)}');
      return CatalogActionResult.failed;
    } finally {
      if (identical(AppState.currentPlaylist, e.playlist)) {
        AppState.currentPlaylist = active;
      }
    }
  }

  /// Lo que se quitaría del historial al desmarcar [e].
  Future<List<WatchHistory>> watchedRows(CatalogEntry e) async {
    final repo = _sourceOf(e);
    if (series) return repo.seriesRows(e.id);
    final item = await resolve(e);
    return item == null ? const [] : repo.movieRows(item);
  }

  Future<CatalogActionResult> setWatched(CatalogEntry e, bool watched,
      {bool inTrakt = false}) async {
    try {
      final repo = _sourceOf(e);
      if (series) {
        var done =
            await repo.setSeriesWatched(e.id, watched, inTrakt: inTrakt);
        if (!done) {
          // Episodios aún desconocidos: pedírselos al panel una vez.
          await _panelOf(e.playlist)?.getSeriesInfo(e.id);
          done = await repo.setSeriesWatched(e.id, watched);
        }
        if (!done) return CatalogActionResult.failed;
      } else {
        final item = await resolve(e);
        if (item == null) return CatalogActionResult.failed;
        await repo.setMovieWatched(item, watched, inTrakt: inTrakt);
      }
      EventBus().emit('history_changed', null);
      return watched ? CatalogActionResult.on : CatalogActionResult.off;
    } catch (err) {
      debugPrint('[catálogo] visto: ${scrubCredentials(err)}');
      return CatalogActionResult.failed;
    }
  }

  /// Vacía el historial de esta sección en las fuentes que se están viendo.
  Future<bool> clearHistory() async {
    try {
      for (final s in _sources) {
        await s.clearHistory();
      }
      EventBus().emit('history_changed', null);
      return true;
    } catch (err) {
      debugPrint('[catálogo] historial: ${scrubCredentials(err)}');
      return false;
    }
  }

  final Map<String, (String?, String?)> _cards = {};

  /// Sinopsis y fondo para la vista con ficha. Las listas no traen la sinopsis
  /// de las películas: se pide al panel, una vez por título.
  Future<(String?, String?)> cardOf(CatalogEntry e) async {
    final known = _cards[e.key];
    if (known != null) return known;
    var card = (null, null) as (String?, String?);
    try {
      card = await _sourceOf(e).plotOf(e);
      if (!series && card.$1 == null) {
        final info = (await _panelOf(e.playlist)?.getVodInfo(e.id))?['info'];
        if (info is Map) {
          final backdrop = info['backdrop_path'];
          final first = backdrop is List ? backdrop.firstOrNull : backdrop;
          final plot = info['plot'];
          card = (
            plot is String && plot.trim().isNotEmpty ? plot.trim() : null,
            first is String && first.isNotEmpty ? first : null,
          );
        }
      }
    } catch (err) {
      debugPrint('[catálogo] ficha: ${scrubCredentials(err)}');
    }
    if (_cards.length > 200) _cards.clear();
    return _cards[e.key] = card;
  }

  /// Tirar para actualizar: vuelve a pedir esta sección a cada proveedor.
  Future<bool> refreshFromProvider() async {
    var asked = false, ok = false;
    for (final s in _sources) {
      final panel = _panelOf(s.playlist);
      if (panel == null) continue;
      asked = true;
      final rows = series
          ? await panel.getSeriesFromApi()
          : await panel.getMoviesFromApi();
      ok |= rows != null;
    }
    if (!asked) {
      await reload();
      return true;
    }
    if (ok) EventBus().emit('catalogue_changed', null);
    return ok;
  }
}
