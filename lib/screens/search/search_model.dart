import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/repositories/search_text.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';

/// Resultados propios de un tipo, por páginas.
@immutable
class SearchSection {
  const SearchSection({
    this.items = const [],
    this.hasMore = false,
    this.total,
    int? read,
  }) : _read = read;

  final List<LocalContentMatch> items;
  final bool hasMore;

  /// Filas leídas de la base: más que [items] si una obra está en varias listas.
  int get read => _read ?? items.length;
  final int? _read;

  /// Total de coincidencias, cuando ya se ha contado.
  final int? total;
}

/// En qué se ha entrado desde los resultados: la filmografía de una persona o de
/// un estudio, o los títulos de un género. ATRÁS sale de aquí a los resultados.
@immutable
class SearchDrill {
  const SearchDrill.person(TmdbPerson this.person)
      : company = null,
        genre = null;
  const SearchDrill.company(TmdbCompany this.company)
      : person = null,
        genre = null;
  const SearchDrill.genre(String this.genre)
      : person = null,
        company = null;

  final TmdbPerson? person;
  final TmdbCompany? company;
  final String? genre;

  String get title => person?.name ?? company?.name ?? genre!;
}

/// Una tarjeta por obra, como en el catálogo: la misma copia (título, año,
/// calidad e idioma) en dos listas sale una vez, de la primera. Lo que una lista
/// repite dentro de sí misma se deja; los canales también: «La 1» de cada
/// proveedor es una emisión distinta y su tarjeta dice de cuál.
List<LocalContentMatch> mergeSources(Iterable<LocalContentMatch> found) {
  final owner = <String, String>{};
  return [
    for (final m in found)
      if (m.content.contentType == ContentType.liveStream ||
          owner.putIfAbsent(_workKey(m), () => m.playlist.id) == m.playlist.id)
        m,
  ];
}

String _workKey(LocalContentMatch m) {
  final name = m.content.name;
  final keys = deriveKeys(CatalogRaw(
      name: name, releaseDate: m.content.seriesStream?.releaseDate));
  final upper = name.toUpperCase();
  return [
    m.content.contentType.name,
    foldText(keys.title),
    keys.year,
    keys.quality,
    keys.lang,
    for (final x in const [
      'HDR', '60FPS', '3D', 'DUAL', 'LAT', 'CAST', 'SUB', 'VOS', //
    ])
      if (upper.contains(x)) x,
  ].join('|');
}

/// El estado de la búsqueda, sin nada de interfaz.
///
/// Dos velocidades: lo propio responde en cada pulsación, sin espera; TMDb
/// espera a que se deje de escribir. Si llega una letra mientras la base de
/// datos trabaja, las consultas intermedias se saltan: solo se ejecuta la última.
class SearchModel extends ChangeNotifier {
  SearchModel({GlobalSearchService? service, this.locale})
      : _service = service ?? GlobalSearchService();

  final GlobalSearchService _service;
  final SearchRepository _repository = SearchRepository.instance;

  GlobalSearchService get service => _service;

  /// Idioma en que TMDb devuelve los títulos.
  Locale? locale;

  static const types = [
    ContentType.vod,
    ContentType.series,
    ContentType.liveStream,
  ];
  static const _railPage = 20;
  static const _gridPage = 60;
  static const _remoteDelay = Duration(milliseconds: 400);

  /// TMDb no busca por debajo de tres letras.
  static const _remoteMinimum = 3;

  // --- Estado visible --------------------------------------------------------

  String get query => _query;
  String _query = '';

  SearchFilter get filter => _filter;
  SearchFilter _filter = SearchFilter.all;

  /// Fuente a la que se limita la búsqueda, o null para todas.
  Playlist? get source => _source;
  Playlist? _source;

  /// Las fuentes configuradas. Con una sola no se ofrece filtrar.
  List<Playlist> get sources => _sources;
  List<Playlist> _sources = const [];

  SearchSection section(ContentType type) => _sections[type]!;
  final Map<ContentType, SearchSection> _sections = {
    for (final t in types) t: const SearchSection(),
  };

  /// La consulta cuyos resultados propios están en pantalla. Distinta de
  /// [query] durante los milisegundos en que se calcula la nueva.
  String get answeredQuery => _answered;
  String _answered = '';

  /// Parecidos a lo escrito, solo cuando no hay ninguna coincidencia propia.
  List<LocalContentMatch> get similar => _similar;
  List<LocalContentMatch> _similar = const [];

  /// La base de datos falló. Se ofrece reintentar.
  bool get failed => _failed;
  bool _failed = false;

  /// Copias propias que se llaman de otra manera (por TMDb).
  List<GlobalSearchResult> get otherTitles => _otherTitles;
  List<GlobalSearchResult> _otherTitles = const [];

  /// Lo que no está en ninguna lista.
  List<GlobalSearchResult> get discover => _discover;
  List<GlobalSearchResult> _discover = const [];

  List<TmdbPerson> get people => _people;
  List<TmdbPerson> _people = const [];

  List<TmdbCompany> get companies => _companies;
  List<TmdbCompany> _companies = const [];

  List<String> get genres => _genres;
  List<String> _genres = const [];

  TmdbFailure? get remoteFailure => _remoteFailure;
  TmdbFailure? _remoteFailure;

  /// TMDb aún no ha contestado a la consulta actual.
  bool get remotePending => _remotePending;
  bool _remotePending = false;

  /// Lista de deseos o contenido de [drill].
  UnifiedSearchResults? get listing => _listing;
  UnifiedSearchResults? _listing;
  bool get listingHasMore => _listingHasMore;
  bool _listingHasMore = false;

  SearchDrill? get drill => _drill;
  SearchDrill? _drill;

  List<String> get recent => _recent;
  List<String> _recent = const [];

  List<GlobalSearchResult> get trending => _trending;
  List<GlobalSearchResult> _trending = const [];

  /// El catálogo se está preparando por primera vez.
  bool get preparing => _preparing;
  bool _preparing = false;

  bool get isTextFilter => switch (_filter) {
        SearchFilter.all ||
        SearchFilter.movies ||
        SearchFilter.tv ||
        SearchFilter.live =>
          true,
        _ => false,
      };

  /// El único tipo que muestra el filtro actual, o null si los muestra todos.
  ContentType? get onlyType => switch (_filter) {
        SearchFilter.movies => ContentType.vod,
        SearchFilter.tv => ContentType.series,
        SearchFilter.live => ContentType.liveStream,
        _ => null,
      };

  bool get hasLocal => _sections.values.any((s) => s.items.isNotEmpty);

  /// Lo propio ya contestó a lo que hay escrito.
  bool get localSettled => _answered == _query.trim() && !_failed;

  // --- Ciclo de vida ---------------------------------------------------------

  bool _disposed = false;
  Timer? _remoteTimer;
  int _remoteToken = 0;
  int _listingToken = 0;

  Future<void> start() async {
    _repository.revision.addListener(_onIndexChanged);
    unawaited(_loadRecent());
    unawaited(_loadTrending());
    _sources = await PlaylistService.getPlaylists();
    _notify();
    unawaited(_prepareIndex());
  }

  Future<void> _prepareIndex() async {
    // Solo se avisa si de verdad tarda: con el índice ya hecho es instantáneo.
    final notice = Timer(const Duration(milliseconds: 600), () {
      if (_repository.isReady) return;
      _preparing = true;
      _notify();
    });
    try {
      await _repository.warmUp();
    } catch (_) {
      // La búsqueda directa cubre el hueco; el fallo se verá al buscar.
    }
    notice.cancel();
    if (_preparing) {
      _preparing = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _remoteTimer?.cancel();
    _repository.revision.removeListener(_onIndexChanged);
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// El catálogo cambió (sincronización, índice terminado): se repite lo que
  /// está en pantalla.
  void _onIndexChanged() {
    if (_query.trim().isEmpty || !isTextFilter || _drill != null) return;
    _keepLoaded = true;
    _runLocal();
  }

  // --- Escribir --------------------------------------------------------------

  void setQuery(String value) {
    if (value == _query) return;
    _query = value;
    _leaveDrill();
    if (_filter == SearchFilter.genre) {
      _notify();
      return;
    }
    _runLocal();
    _scheduleRemote();
    _notify();
  }

  /// La frase ya está entera (dictada): TMDb no espera a la siguiente letra.
  void searchNow() {
    if (_remoteTimer?.isActive ?? false) _scheduleRemote(now: true);
  }

  void append(String text) => setQuery(_query + text);

  void backspace() {
    if (_query.isEmpty) return;
    final chars = _query.runes.toList()..removeLast();
    setQuery(String.fromCharCodes(chars));
  }

  void setFilter(SearchFilter value) {
    // Elegir el mismo filtro desde una filmografía sale de ella.
    if (value == _filter && _drill == null) return;
    _filter = value;
    _leaveDrill();
    _clearRemote();
    if (value == SearchFilter.genre) {
      unawaited(_loadGenres());
    } else if (value == SearchFilter.wishlist) {
      unawaited(_loadWishlist());
    } else {
      _runLocal();
      _scheduleRemote(now: true);
    }
    _notify();
  }

  void setSource(Playlist? value) {
    if (value?.id == _source?.id) return;
    _source = value;
    _runLocal();
    _notify();
  }

  void retry() {
    _runLocal();
    _scheduleRemote(now: true);
    _notify();
  }

  // --- Lo propio -------------------------------------------------------------

  bool _localBusy = false;
  bool _localDirty = false;

  /// Repetir la consulta sin encoger lo que ya se había cargado: si no, la lista
  /// se recorta bajo el foco cuando cambia el catálogo.
  bool _keepLoaded = false;

  Future<void> _runLocal() async {
    if (_filter == SearchFilter.wishlist) {
      unawaited(_loadWishlist());
      return;
    }
    if (!isTextFilter) return;
    if (_localBusy) {
      _localDirty = true;
      return;
    }
    _localBusy = true;
    try {
      do {
        _localDirty = false;
        await _localPass();
      } while (_localDirty && !_disposed);
    } finally {
      _localBusy = false;
    }
  }

  Future<void> _localPass() async {
    final q = _query.trim();
    final source = _source?.id;
    final only = onlyType;
    final keep = _keepLoaded && q == _answered;
    _keepLoaded = false;
    final next = <ContentType, SearchSection>{};
    var similar = const <LocalContentMatch>[];
    try {
      for (final type in types) {
        if (q.isEmpty || (only != null && only != type)) continue;
        final size = only == null ? _railPage : _gridPage;
        final before = _sections[type]!;
        final page = await _repository.search(
          q,
          type: type,
          playlistId: source,
          limit: keep ? math.max(size, before.read) : size,
        );
        if (_localDirty || _disposed) return;
        next[type] = SearchSection(
          items: mergeSources(page.items),
          read: page.items.length,
          hasMore: page.hasMore,
          total: keep && page.hasMore ? before.total : null,
        );
      }
      if (q.length >= 3 && next.values.every((s) => s.items.isEmpty)) {
        similar = await _repository.similar(q,
            isCancelled: () => _localDirty || _disposed);
        if (_localDirty || _disposed) return;
      }
      _failed = false;
    } catch (e) {
      debugPrint('local search failed: ${e.runtimeType}');
      if (_disposed) return;
      _failed = true;
    }
    for (final type in types) {
      _sections[type] = next[type] ?? const SearchSection();
    }
    _similar = similar;
    _answered = q;
    _notify();
    _settleRecent();
    unawaited(_count(q, source));
  }

  /// El total se cuenta aparte, cuando ya se ven resultados y solo si no se ha
  /// seguido escribiendo.
  Future<void> _count(String q, String? source) async {
    if (!_sections.values.any((s) => s.hasMore)) return;
    final Map<ContentType, int> totals;
    try {
      totals = await _repository.count(q, playlistId: source);
    } catch (_) {
      return;
    }
    if (_disposed || _answered != q || _source?.id != source) return;
    for (final type in types) {
      final s = _sections[type]!;
      if (s.items.isEmpty) continue;
      _sections[type] =
          SearchSection(
              items: s.items,
              read: s.read,
              hasMore: s.hasMore,
              total: totals[type]);
    }
    _notify();
  }

  final Set<ContentType> _loadingMore = {};

  Future<void> loadMore(ContentType type) async {
    final current = _sections[type]!;
    if (!current.hasMore || !_loadingMore.add(type)) return;
    final q = _answered;
    try {
      final page = await _repository.search(
        q,
        type: type,
        playlistId: _source?.id,
        offset: current.read,
        limit: _gridPage,
      );
      // Si entretanto cambió la consulta, esta página ya no pega aquí.
      if (_disposed || !identical(_sections[type]!.items, current.items)) return;
      final known = {for (final m in current.items) m.dedupKey};
      _sections[type] = SearchSection(
        items: mergeSources([
          ...current.items,
          for (final m in page.items)
            if (known.add(m.dedupKey)) m,
        ]),
        read: current.read + page.items.length,
        hasMore: page.hasMore,
        total: _sections[type]!.total,
      );
      _notify();
    } catch (_) {
      // Se reintenta solo al volver a acercarse al final.
    } finally {
      _loadingMore.remove(type);
    }
  }

  // --- TMDb ------------------------------------------------------------------

  void _clearRemote() {
    _remoteTimer?.cancel();
    _remoteToken++;
    _otherTitles = const [];
    _discover = const [];
    _people = const [];
    _companies = const [];
    _remoteFailure = null;
    _remotePending = false;
  }

  void _scheduleRemote({bool now = false}) {
    final q = _query.trim();
    if (q.length < _remoteMinimum ||
        _filter == SearchFilter.live ||
        _filter == SearchFilter.wishlist ||
        _filter == SearchFilter.genre) {
      _clearRemote();
      return;
    }
    // Lo anterior se conserva a la vista hasta que llegue lo nuevo; así las
    // filas de abajo no parpadean en cada letra.
    _remoteTimer?.cancel();
    _remoteToken++;
    _remotePending = true;
    _remoteTimer =
        Timer(now ? Duration.zero : _remoteDelay, () => unawaited(_runRemote()));
  }

  Future<void> _runRemote() async {
    final token = ++_remoteToken;
    final q = _query.trim();
    bool stale() => _disposed || token != _remoteToken;

    if (_filter == SearchFilter.people || _filter == SearchFilter.studio) {
      final people = _filter == SearchFilter.people;
      var foundPeople = const <TmdbPerson>[];
      var foundCompanies = const <TmdbCompany>[];
      final failure = await _failureOf(() async {
        if (people) {
          foundPeople = await _service.searchPeople(q, locale: locale);
        } else {
          foundCompanies = await _service.searchCompanies(q, locale: locale);
        }
      });
      if (stale()) return;
      _people = foundPeople;
      _companies = foundCompanies;
      _remoteFailure = failure;
      _remotePending = false;
      _notify();
      return;
    }

    final titles = _service.discover(q, filter: _filter, locale: locale);
    var people = const <TmdbPerson>[];
    if (_filter == SearchFilter.all) {
      await _failureOf(() async {
        people = await _service.searchPeople(q, locale: locale);
      });
    }
    final found = await titles;
    if (stale()) return;
    // Lo que ya sale por su texto en las filas de arriba no se repite aquí.
    final words = normalizeQuery(q).split(' ');
    bool sameText(LocalContentMatch m) {
      final title = ' ${indexTitle(m.content.name).title}';
      return words.every((w) => title.contains(' $w'));
    }

    _otherTitles = [
      for (final r in found.withLocal)
        if (!r.localMatches.any(sameText)) r,
    ];
    _discover = found.tmdbOnly;
    _people = people.take(12).toList(growable: false);
    _remoteFailure = found.tmdbFailure;
    _remotePending = false;
    _notify();
    _settleRecent();
  }

  Future<TmdbFailure?> _failureOf(Future<void> Function() body) async {
    try {
      await body();
      return null;
    } on TmdbException catch (e) {
      return e.reason;
    } catch (_) {
      return TmdbFailure.network;
    }
  }

  // --- Filmografías, géneros y lista de deseos --------------------------------

  void _leaveDrill() {
    if (_drill == null) return;
    _drill = null;
    _listingToken++;
    _listing = null;
    _listingHasMore = false;
  }

  void closeDrill() {
    _leaveDrill();
    _notify();
  }

  Future<void> openDrill(SearchDrill value) async {
    final token = ++_listingToken;
    _drill = value;
    _listing = null;
    _listingHasMore = false;
    _notify();
    final UnifiedSearchResults result;
    var more = false;
    if (value.person case final person?) {
      result = await _service.searchByPerson(person, locale: locale);
    } else if (value.company case final company?) {
      result = await _service.searchByCompany(company, locale: locale);
    } else {
      final page = await _service.localByGenre(value.genre!, limit: _gridPage);
      more = page.hasMore;
      result = UnifiedSearchResults(
        withLocal: const [],
        tmdbOnly: const [],
        localOnly: page.items,
      );
    }
    if (_disposed || token != _listingToken) return;
    _listing = result;
    _listingHasMore = more;
    _notify();
  }

  bool _listingBusy = false;

  Future<void> loadMoreListing() async {
    final genre = _drill?.genre;
    final current = _listing;
    if (genre == null || current == null || !_listingHasMore || _listingBusy) {
      return;
    }
    _listingBusy = true;
    final token = _listingToken;
    try {
      final page = await _service.localByGenre(genre,
          offset: current.localOnly.length, limit: _gridPage);
      if (_disposed || token != _listingToken) return;
      _listing = UnifiedSearchResults(
        withLocal: const [],
        tmdbOnly: const [],
        localOnly: [...current.localOnly, ...page.items],
      );
      _listingHasMore = page.hasMore;
      _notify();
    } finally {
      _listingBusy = false;
    }
  }

  Future<void> _loadGenres() async {
    final token = ++_listingToken;
    final found = await _service.enumerateLocalGenres();
    if (_disposed || token != _listingToken) return;
    _genres = found;
    _notify();
  }

  Future<void> _loadWishlist() async {
    final token = ++_listingToken;
    final found = await _service.search(_query.trim(),
        filter: SearchFilter.wishlist, locale: locale);
    if (_disposed || token != _listingToken) return;
    _listing = found;
    _notify();
  }

  /// Guarda o quita [item] de la lista de deseos y devuelve cómo queda, o null
  /// si no se pudo escribir.
  Future<bool?> toggleWishlist(TmdbSearchResult item) async {
    final bool saved;
    final Set<String> keys;
    try {
      saved = await TmdbWishlistService.toggle(item);
      keys = await TmdbWishlistService.getKeys();
    } catch (_) {
      return null;
    }
    List<GlobalSearchResult> stamp(List<GlobalSearchResult> list) => [
          for (final r in list)
            r.copyWith(
              isWishlisted:
                  keys.contains('${r.tmdb.id}|${r.tmdb.mediaType.name}'),
            ),
        ];
    _discover = stamp(_discover);
    _trending = stamp(_trending);
    _otherTitles = stamp(_otherTitles);
    _listing = _listing?.withWishlistKeys(keys);
    if (_filter == SearchFilter.wishlist && _drill == null) {
      unawaited(_loadWishlist());
    }
    _notify();
    return saved;
  }

  // --- Recientes y tendencias -------------------------------------------------

  Future<void> _loadRecent() async {
    _recent = await RecentSearchesService.getAll();
    _notify();
  }

  /// Se guarda al abrir algo, no en cada letra.
  Future<void> remember([String? value]) async {
    await RecentSearchesService.record(value ?? _query);
    await _loadRecent();
  }

  /// Dictada o confirmada con el teclado: se guarda solo si encuentra algo. Una
  /// búsqueda sin resultados en Recientes no lleva a ninguna parte.
  void rememberIfFound(String value) {
    _recentCandidate = value.trim();
    _settleRecent();
  }

  String? _recentCandidate;

  void _settleRecent() {
    final value = _recentCandidate;
    if (value == null) return;
    if (value != _query.trim()) {
      _recentCandidate = null;
    } else if (_answered == value &&
        (hasLocal ||
            _otherTitles.isNotEmpty ||
            _discover.isNotEmpty ||
            _people.isNotEmpty)) {
      _recentCandidate = null;
      unawaited(remember(value));
    }
  }

  Future<void> forget(String value) async {
    await RecentSearchesService.remove(value);
    await _loadRecent();
  }

  Future<void> forgetAll() async {
    await RecentSearchesService.clear();
    await _loadRecent();
  }

  /// Sin clave de TMDb devuelve una lista vacía y la fila no existe.
  Future<void> _loadTrending() async {
    try {
      _trending = await _service.popular(PopularWindow.month, locale: locale);
      _notify();
    } catch (_) {}
  }
}
