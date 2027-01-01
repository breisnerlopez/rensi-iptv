import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/provider_title.dart';

import 'assistant_provider.dart';

/// Película, serie o canal.
enum AssistantKind {
  movie(ContentType.vod),
  series(ContentType.series),
  live(ContentType.liveStream);

  const AssistantKind(this.type);
  final ContentType type;

  static AssistantKind of(ContentType t) => switch (t) {
        ContentType.vod => movie,
        ContentType.series => series,
        ContentType.liveStream => live,
      };

  static AssistantKind? parse(Object? raw) =>
      raw is String ? values.asNameMap()[raw] : null;
}

/// Un título del catálogo tal como lo maneja el asistente: lo que se pinta en
/// su tarjeta y cómo llegar al ítem reproducible. Al modelo solo le llega
/// [ref] y los datos de [toModel]; nunca direcciones ni identificadores del
/// proveedor.
class AssistantItem {
  AssistantItem({
    required this.ref,
    required this.kind,
    required this.playlist,
    required this.id,
    required this.title,
    required this.image,
    required Future<ContentItem?> Function() resolve,
    this.year,
    this.rating,
    this.genre,
    this.language,
    this.categoryId,
    this.watched = false,
    this.favorite = false,
    this.progress,
    this.reason,
  }) : _resolve = resolve;

  /// Nombre corto que usa el modelo («t7»). Vale lo que dura la conversación.
  final String ref;
  final AssistantKind kind;
  final Playlist playlist;
  final String id;
  final String title;

  /// Solo para pintar la tarjeta en el aparato.
  final String image;
  final int? year;
  final double? rating;
  final String? genre;
  final String? language;
  final String? categoryId;
  bool watched;
  bool favorite;
  final double? progress;

  /// Por qué se recomienda («porque ves drama»).
  final String? reason;

  final Future<ContentItem?> Function() _resolve;
  ContentItem? _content;

  /// La fila completa, para abrir o reproducir. Null si ya no está.
  Future<ContentItem?> content() async => _content ??= await _resolve();

  Map<String, Object?> toModel() => {
        'ref': ref,
        'type': kind.name,
        'title': title,
        if (year != null) 'year': year,
        if (rating != null && rating! > 0) 'rating': rating,
        if (genre != null && genre!.isNotEmpty) 'genre': genre,
        if (language != null) 'language': language,
        if (watched) 'watched': true,
        if (progress != null) 'progress_percent': (progress! * 100).round(),
        if (favorite) 'favorite': true,
        if (reason != null) 'why': reason,
      };
}

/// Qué pasó al pedirle algo a la pantalla.
enum HostResult {
  done,

  /// El control parental no lo dejó (PIN no dado).
  blocked,

  /// Ya no está, o el aparato no puede.
  unavailable,
}

/// Pantallas a las que se puede ir.
enum AssistantScreen {
  home,
  movies,
  series,
  live,
  myList,
  settings,
  search,
  sources;

  static AssistantScreen? parse(Object? raw) => switch (raw) {
        'home' => home,
        'movies' => movies,
        'series' => series,
        'live' => live,
        'my_list' => myList,
        'settings' => settings,
        'search' => search,
        'sources' => sources,
        _ => null,
      };
}

/// Lo que se pregunta antes de hacer algo que no tiene vuelta atrás.
enum AssistantConfirm {
  clearHistory,
  clearFavorites,
  clearSearches,
  disconnectTrakt,
  disconnectDrive,
  parentalSetting,
  restoreBackup,
  changePin,
}

/// Lo que se hizo, para decirlo en pantalla.
enum AssistantDoneKind {
  opened,
  playing,
  trailer,
  favoriteAdded,
  favoriteRemoved,
  markedWatched,
  markedUnwatched,
  settingChanged,
  navigated,
  historyCleared,
  favoritesCleared,
  searchesCleared,
  accountDisconnected,

  /// La persona dijo que no en la confirmación.
  declined,

  /// El control parental lo paró.
  blocked,
}

@immutable
class AssistantDone {
  const AssistantDone(this.kind, {this.subject, this.value, this.undo});

  final AssistantDoneKind kind;

  /// Título, ajuste o pantalla.
  final String? subject;
  final String? value;

  /// Deshace lo hecho. Null: no tiene vuelta atrás (o no hay nada que deshacer).
  final Future<void> Function()? undo;
}

/// Un ajuste que el asistente puede leer y cambiar.
@immutable
class AssistantSetting {
  const AssistantSetting({
    required this.id,
    required this.title,
    required this.section,
    required this.kind,
    required this.value,
    this.options = const {},
    this.min,
    this.max,
    this.step,
    this.sensitive = false,
  });

  final String id;
  final String title;
  final String section;

  /// `toggle`, `choice` o `number`.
  final String kind;
  final Object value;

  /// Valor → etiqueta, en las de tipo `choice`.
  final Map<Object, String> options;
  final double? min, max, step;

  /// Control parental: pide confirmación y PIN.
  final bool sensitive;

  Map<String, Object?> toModel() => {
        'id': id,
        'title': title,
        'section': section,
        'kind': kind,
        'value': value,
        if (options.isNotEmpty)
          'options': [
            for (final e in options.entries) {'value': e.key, 'label': e.value},
          ],
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (step != null) 'step': step,
        if (sensitive) 'needs_confirmation': true,
      };
}

/// Lo que las herramientas necesitan de la pantalla: abrir, reproducir,
/// preguntar. Las consultas no pasan por aquí.
abstract interface class AssistantHost {
  bool get isTv;

  /// Pregunta en pantalla, con el foco en «No».
  Future<bool> confirm(AssistantConfirm what, {String? subject});

  /// Pide el PIN del control parental. Cierto si se dio o si no hay PIN.
  Future<bool> verifyPin();

  Future<HostResult> open(AssistantItem item);

  /// [season]/[episode] solo para series; sin ellos sigue por donde iba.
  Future<HostResult> play(AssistantItem item, {int? season, int? episode});

  /// Abre un tráiler: el vídeo [youtubeKey] si se conoce, o busca [query].
  Future<bool> trailer({String? youtubeKey, required String query});

  Future<bool> navigate(AssistantScreen screen);

  List<AssistantSetting> settings();

  /// Cambia un ajuste por el mismo camino que la pantalla de Ajustes.
  Future<bool> applySetting(String id, Object value);

  Future<void> disconnect(String account);

  /// El historial ha cambiado: quien lo enseñe lo vuelve a leer.
  Future<void> historyChanged();
}

/// Resultado de una herramienta: lo que vuelve al modelo y lo que se pinta.
class ToolOutcome {
  ToolOutcome(this.result, {this.cards = const [], this.done});

  ToolOutcome.error(String code, [Map<String, Object?> more = const {}])
      : result = {'error': code, ...more},
        cards = const [],
        done = null;

  final Map<String, Object?> result;
  final List<AssistantItem> cards;
  final AssistantDone? done;

  bool get isError => result.containsKey('error');
}

const _str = {'type': 'string'};
const _int = {'type': 'integer'};
const _bool = {'type': 'boolean'};

Map<String, Object?> _enum(List<String> values) =>
    {'type': 'string', 'enum': values};

Map<String, Object?> _schema(Map<String, Object?> properties,
        [List<String> required = const []]) =>
    {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    };

const _kinds = ['movie', 'series', 'live'];
const _refHelp = {
  'type': 'string',
  'description': 'Item ref exactly as returned by a previous tool (e.g. "t3").',
};

/// Las herramientas del asistente: qué sabe hacer la app por orden del modelo.
///
/// Todo se hace sobre la lista activa. Los títulos bloqueados por el control
/// parental no salen en ninguna consulta mientras no se dé el PIN.
class AssistantToolbox {
  AssistantToolbox({required this.host, AppDatabase? database})
      : _database = database;

  final AssistantHost host;
  final AppDatabase? _database;
  AppDatabase get _db => _database ?? getIt<AppDatabase>();

  /// Resultados por consulta que se mandan al modelo.
  static const maxItems = 12;

  /// Tope del texto de un resultado.
  static const maxResultChars = 6000;

  final Map<String, AssistantItem> _refs = {};
  final Map<String, String> _refByKey = {};

  AssistantItem? item(String ref) => _refs[ref];

  static final List<ToolSpec> specs = [
    ToolSpec(
      'search_catalog',
      "Search the user's own catalogue (movies, series, live channels). All "
          'filters are optional and combine. Without "query" it browses by '
          'filters. Returns at most 12 items with refs.',
      _schema({
        'query': {
          'type': 'string',
          'description': 'Title, person or channel name. Omit to browse.',
        },
        'type': _enum(_kinds),
        'genre': {
          'type': 'string',
          'description': 'A genre label from list_filters.',
        },
        'year_from': _int,
        'year_to': _int,
        'min_rating': {'type': 'number', 'description': '0-10'},
        'language': {
          'type': 'string',
          'description': 'Audio/version tag such as ES, LAT, VOSE, EN.',
        },
        'max_minutes': {
          'type': 'integer',
          'description': 'Only titles whose duration is known and shorter.',
        },
        'watched': _enum(['any', 'unwatched', 'started', 'watched']),
        'category': {
          'type': 'string',
          'description': 'A category name from list_filters.',
        },
        'sort': _enum(['relevance', 'name', 'newest', 'year', 'rating']),
        'limit': _int,
      }),
    ),
    ToolSpec(
      'list_filters',
      'Genres, decades and categories that exist in the catalogue for a type. '
          'Call it before filtering by genre or category.',
      _schema({'type': _enum(_kinds)}, ['type']),
    ),
    ToolSpec(
      'get_library',
      "The user's own lists: continue_watching, history, favorites (My list) "
          'or wishlist (titles wanted but not in the catalogue).',
      _schema({
        'list': _enum(['continue_watching', 'history', 'favorites', 'wishlist']),
        'type': _enum(_kinds),
        'limit': _int,
      }, [
        'list'
      ]),
    ),
    ToolSpec(
      'recommend',
      'Candidates for "what should I watch": unwatched, well rated titles '
          "from the user's catalogue, weighted by the genres they watch, plus "
          'what they left half-way. Pick a few and explain why.',
      _schema({
        'type': _enum(['movie', 'series']),
        'genre': _str,
        'limit': _int,
      }),
    ),
    ToolSpec(
      'get_details',
      'Details of one item: plot, cast, genre, seasons and episodes, progress.',
      _schema({'ref': _refHelp}, ['ref']),
    ),
    ToolSpec(
      'open_title',
      "Open the item's detail page on screen.",
      _schema({'ref': _refHelp}, ['ref']),
    ),
    ToolSpec(
      'play',
      'Start playback now: a movie, a live channel, or a series episode. For '
          'series give season and episode, or omit both to continue where the '
          'user left off.',
      _schema({'ref': _refHelp, 'season': _int, 'episode': _int}, ['ref']),
    ),
    ToolSpec(
      'play_trailer',
      'Open the trailer of an item (ref) or of any title by name.',
      _schema({'ref': _refHelp, 'title': _str, 'year': _int}),
    ),
    ToolSpec(
      'set_favorite',
      'Add an item to My list or remove it.',
      _schema({'ref': _refHelp, 'favorite': _bool}, ['ref', 'favorite']),
    ),
    ToolSpec(
      'set_watched',
      'Mark a movie or a whole series as watched or not watched.',
      _schema({'ref': _refHelp, 'watched': _bool}, ['ref', 'watched']),
    ),
    ToolSpec(
      'list_settings',
      'App settings that can be changed, with current value and allowed '
          'values. Use "search" to narrow down.',
      _schema({'search': _str}),
    ),
    ToolSpec(
      'set_setting',
      'Change one setting. The value must be allowed by list_settings.',
      _schema({
        'id': _str,
        'value': {
          'type': ['string', 'number', 'boolean'],
        },
      }, [
        'id',
        'value'
      ]),
    ),
    ToolSpec(
      'navigate',
      'Go to a screen of the app.',
      _schema({
        'screen': _enum([
          'home', 'movies', 'series', 'live', 'my_list', 'settings', 'search',
          'sources', //
        ]),
      }, [
        'screen'
      ]),
    ),
    ToolSpec(
      'list_sources',
      "The user's playlists (sources) and which one is active. Use navigate "
          'to "sources" to switch, add or remove them.',
      _schema(const {}),
    ),
    ToolSpec(
      'clear_data',
      'Delete user data in bulk. Irreversible: the app asks the user to '
          'confirm on screen first.',
      _schema({
        'what': _enum(['history', 'favorites', 'search_history']),
      }, [
        'what'
      ]),
    ),
    ToolSpec(
      'disconnect_account',
      'Unlink a connected account. The app asks the user to confirm first.',
      _schema({
        'account': _enum(['trakt', 'drive']),
      }, [
        'account'
      ]),
    ),
    ToolSpec(
      'protected_action',
      'Restoring a backup over the current data and changing the parental '
          'PIN are done by the user: after on-screen confirmation this opens '
          'Settings, where they finish it themselves.',
      _schema({
        'action': _enum(['restore_backup', 'change_pin']),
      }, [
        'action'
      ]),
    ),
  ];

  // --- Entrada ----------------------------------------------------------------

  /// Ejecuta [name] con los argumentos en JSON que escribió el modelo. No
  /// lanza: un fallo vuelve como `{error: …}` para que el modelo rectifique.
  Future<ToolOutcome> run(String name, String rawArguments) async {
    final Map<String, Object?> args;
    try {
      final decoded = jsonDecode(rawArguments.trim().isEmpty ? '{}' : rawArguments);
      if (decoded is! Map) return ToolOutcome.error('invalid_arguments');
      args = decoded.cast<String, Object?>();
    } catch (_) {
      return ToolOutcome.error('invalid_arguments',
          const {'hint': 'arguments must be a JSON object'});
    }
    if (AppState.currentPlaylist == null && name != 'navigate') {
      return ToolOutcome.error('no_playlist',
          const {'hint': 'the user has no playlist yet; navigate to sources'});
    }
    try {
      return await switch (name) {
        'search_catalog' => _search(args),
        'list_filters' => _filters(args),
        'get_library' => _library(args),
        'recommend' => _recommend(args),
        'get_details' => _details(args),
        'open_title' => _open(args),
        'play' => _play(args),
        'play_trailer' => _trailer(args),
        'set_favorite' => _favorite(args),
        'set_watched' => _watched(args),
        'list_settings' => _listSettings(args),
        'set_setting' => _setSetting(args),
        'navigate' => _navigate(args),
        'list_sources' => _sources(),
        'clear_data' => _clear(args),
        'disconnect_account' => _disconnect(args),
        'protected_action' => _protected(args),
        _ => Future.value(ToolOutcome.error('unknown_tool')),
      };
    } catch (e) {
      // Sin el texto del error: puede llevar direcciones del proveedor.
      return ToolOutcome.error('failed', {'kind': '${e.runtimeType}'});
    }
  }

  // --- Argumentos -------------------------------------------------------------

  static String? _text(Object? v) {
    if (v is! String) return null;
    final t = v.trim();
    if (t.isEmpty) return null;
    return t.length > 120 ? t.substring(0, 120) : t;
  }

  static int? _whole(Object? v) => switch (v) {
        final int i => i,
        final double d when d.isFinite => d.round(),
        final String s => int.tryParse(s.trim()),
        _ => null,
      };

  static double? _number(Object? v) => switch (v) {
        final num n when n.isFinite => n.toDouble(),
        final String s => double.tryParse(s.trim()),
        _ => null,
      };

  static bool? _flag(Object? v) => switch (v) {
        final bool b => b,
        'true' => true,
        'false' => false,
        _ => null,
      };

  static int _limit(Object? v) => (_whole(v) ?? maxItems).clamp(1, maxItems);

  AssistantItem? _itemOf(Map<String, Object?> args) {
    final ref = args['ref'];
    return ref is String ? _refs[ref.trim()] : null;
  }

  static final ToolOutcome _badRef = ToolOutcome.error('unknown_ref', const {
    'hint': 'use a ref returned by search_catalog, get_library or recommend',
  });

  // --- Catálogo ---------------------------------------------------------------

  Playlist get _playlist => AppState.currentPlaylist!;

  CatalogRepository _repo(bool series) => CatalogRepository(
      playlist: _playlist, series: series, database: _db);

  /// Categorías ocultas y, sin el PIN dado, las protegidas.
  Future<Set<String>> _excluded() async {
    final hidden = await UserPreferences.getHiddenCategories();
    final locked = await UserPreferences.getLockedCategories();
    if (locked.isEmpty || ParentalService.instance.isUnlocked) {
      return hidden.toSet();
    }
    bool pin;
    try {
      pin = await ParentalService.instance.hasPin();
    } catch (_) {
      pin = true; // ante la duda, no enseñar
    }
    return {...hidden, if (pin) ...locked};
  }

  String _ref(AssistantKind kind, String id) =>
      _refByKey['${kind.name}|${_playlist.id}|$id'] ??= 't${_refByKey.length + 1}';

  AssistantItem _keep(AssistantItem item) {
    final old = _refs[item.ref];
    if (old != null) {
      // Lo último leído manda, pero la fila ya resuelta se conserva.
      item._content = old._content;
    }
    return _refs[item.ref] = item;
  }

  AssistantItem _fromEntry(CatalogEntry e, bool series, {String? reason}) {
    final kind = series ? AssistantKind.series : AssistantKind.movie;
    final repo = _repo(series);
    return _keep(AssistantItem(
      ref: _ref(kind, e.id),
      kind: kind,
      playlist: e.playlist,
      id: e.id,
      title: e.title,
      image: e.image,
      year: e.year,
      rating: e.rating,
      genre: e.genre,
      language: e.version,
      categoryId: e.categoryId,
      watched: e.watched,
      favorite: e.favorite,
      progress: e.progress,
      reason: reason,
      resolve: () => repo.resolve(e),
    ));
  }

  AssistantItem _fromContent(ContentItem c, {bool favorite = false}) {
    final kind = AssistantKind.of(c.contentType);
    return _keep(AssistantItem(
      ref: _ref(kind, c.id),
      kind: kind,
      playlist: _playlist,
      id: c.id,
      title: catalogTitle(c.name, c.name),
      image: c.imagePath,
      genre: c.vodStream?.genre ?? c.seriesStream?.genre,
      categoryId: c.liveStream?.categoryId ??
          c.vodStream?.categoryId ??
          c.seriesStream?.categoryId ??
          c.m3uItem?.categoryId,
      favorite: favorite,
      resolve: () async => c,
    ));
  }

  ToolOutcome _list(List<AssistantItem> items, int limit,
      [Map<String, Object?> more = const {}]) {
    final shown = items.take(limit).toList();
    return ToolOutcome({
      'count': shown.length,
      if (items.length > shown.length) 'more_available': true,
      'items': [for (final i in shown) i.toModel()],
      if (shown.isEmpty) 'hint': 'nothing matches; relax the filters',
      ...more,
    }, cards: shown);
  }

  static Set<String> _foldGenres(String raw) =>
      {for (final g in splitGenreLabels(raw)) foldGenre(g)};

  static bool _sameText(String a, String b) => foldText(a) == foldText(b);

  Future<ToolOutcome> _search(Map<String, Object?> args) async {
    final query = _text(args['query']);
    final kind = AssistantKind.parse(args['type']);
    final limit = _limit(args['limit']);
    final genre = _text(args['genre']);
    final category = _text(args['category']);
    final from = _whole(args['year_from']), to = _whole(args['year_to']);
    final minRating = _number(args['min_rating']);
    final language = _text(args['language']);
    final maxMinutes = _whole(args['max_minutes']);
    final state = CatalogWatchState.values.asNameMap()[args['watched']] ??
        CatalogWatchState.any;
    final excluded = await _excluded();

    if (kind == AssistantKind.live) {
      return _searchLive(query, category, limit, excluded);
    }
    final kinds = kind == null
        ? const [AssistantKind.movie, AssistantKind.series]
        : [kind];
    final out = <AssistantItem>[];
    final notes = <String, Object?>{};

    for (final k in kinds) {
      final series = k == AssistantKind.series;
      final repo = _repo(series);
      String? genreKey, categoryId;
      if (genre != null) {
        final genres = (await repo.facets(excluded)).genres;
        final wanted = foldGenre(genre);
        genreKey = genres.keys.where((g) => g == wanted).firstOrNull ??
            genres.entries
                .where((e) => e.key.contains(wanted) || wanted.contains(e.key))
                .map((e) => e.key)
                .firstOrNull;
        if (genreKey == null) {
          notes['unknown_genre_${k.name}'] = genres.values.take(25).toList();
          continue;
        }
      }
      if (category != null) {
        final all = await repo.categories(excluded);
        final hit = all.where((c) => _sameText(c.name, category)).firstOrNull ??
            all
                .where((c) => foldText(c.name).contains(foldText(category)))
                .firstOrNull;
        if (hit == null) {
          notes['unknown_category_${k.name}'] =
              [for (final c in all.take(25)) c.name];
          continue;
        }
        categoryId = hit.id;
      }

      final List<CatalogEntry> entries;
      if (query != null) {
        // Búsqueda local primero; los datos para filtrar se leen después.
        final page = await SearchRepository.instance
            .search(query, type: k.type, playlistId: _playlist.id, limit: 60);
        final byId = await repo.entriesById(
            [for (final m in page.items) m.content.m3uItem?.url ?? m.content.id]);
        entries = [];
        for (final m in page.items) {
          final e = byId[m.content.m3uItem?.url ?? m.content.id];
          if (e != null) {
            entries.add(e);
          } else if (genre == null &&
              category == null &&
              from == null &&
              to == null &&
              minRating == null &&
              language == null &&
              state == CatalogWatchState.any &&
              maxMinutes == null) {
            out.add(_fromContent(m.content));
          }
        }
      } else {
        final sort = switch (args['sort']) {
          'name' => CatalogSort.name,
          'newest' => CatalogSort.added,
          'year' => CatalogSort.year,
          'rating' => CatalogSort.rating,
          // Sin nada escrito, lo mejor valorado es lo que se espera ver.
          _ => CatalogSort.rating,
        };
        final decade = from != null && to != null && from ~/ 10 == to ~/ 10
            ? from ~/ 10 * 10
            : null;
        final q = CatalogQuery(
          scope: categoryId != null
              ? CatalogScope.category(categoryId)
              : const CatalogScope(CatalogScopeType.all),
          sort: sort,
          filter: CatalogFilter(
            genre: genreKey,
            decade: decade,
            minRating: minRating?.floor(),
            state: state,
          ),
          excludedCategoryIds: excluded,
        );
        // Año exacto, idioma y duración se miran aquí: se lee de más.
        final wide = (from != null || to != null) && decade == null ||
            language != null ||
            maxMinutes != null;
        entries = await repo.page(q, offset: 0, limit: wide ? 400 : limit * 2);
      }

      for (final e in entries) {
        if (excluded.contains(e.categoryId)) continue;
        if (from != null && (e.year == null || e.year! < from)) continue;
        if (to != null && (e.year == null || e.year! > to)) continue;
        if (minRating != null && (e.rating ?? 0) < minRating) continue;
        if (language != null &&
            !(e.version ?? '').toLowerCase().contains(language.toLowerCase()) &&
            !e.rawName.toLowerCase().contains(language.toLowerCase())) {
          continue;
        }
        if (query != null) {
          if (genreKey != null &&
              !_foldGenres(e.genre ?? '').contains(genreKey)) {
            continue;
          }
          if (categoryId != null && e.categoryId != categoryId) continue;
          final started = e.progress != null;
          final ok = switch (state) {
            CatalogWatchState.any => true,
            CatalogWatchState.unwatched => !e.watched && !started,
            CatalogWatchState.started => started && !e.watched,
            CatalogWatchState.watched => e.watched,
          };
          if (!ok) continue;
        }
        if (maxMinutes != null) {
          final known = await _minutes(e.id, series);
          if (known == null || known > maxMinutes) continue;
        }
        out.add(_fromEntry(e, series));
        if (out.length >= limit * 2) break;
      }
    }
    if (maxMinutes != null) {
      notes['duration_note'] =
          'duration is only known for titles already played or for series '
          'with loaded episodes; others were left out';
    }
    return _list(_interleave(out, kinds.length), limit, notes);
  }

  /// Con dos tipos pedidos, que ninguno tape al otro.
  List<AssistantItem> _interleave(List<AssistantItem> items, int kinds) {
    if (kinds < 2) return items;
    final movies = [for (final i in items) if (i.kind == AssistantKind.movie) i];
    final series = [for (final i in items) if (i.kind == AssistantKind.series) i];
    return [
      for (var i = 0; i < movies.length || i < series.length; i++) ...[
        if (i < movies.length) movies[i],
        if (i < series.length) series[i],
      ],
    ];
  }

  /// Duración en minutos, si se sabe.
  Future<int?> _minutes(String id, bool series) async {
    final row = await _db.customSelect(
      series
          ? 'SELECT MAX(total_duration) AS d FROM watch_histories '
              'WHERE playlist_id = ? AND series_id = ?'
          : 'SELECT MAX(total_duration) AS d FROM watch_histories '
              'WHERE playlist_id = ? AND stream_id = ?',
      variables: [Variable.withString(_playlist.id), Variable.withString(id)],
    ).getSingleOrNull();
    final ms = row?.readNullable<int>('d') ?? 0;
    if (ms > 0) return (ms / 60000).round();
    if (!series) return null;
    final e = await _db.customSelect(
      'SELECT AVG(duration_secs) AS s FROM episodes WHERE playlist_id = ? '
      'AND series_id = ? AND duration_secs > 0',
      variables: [Variable.withString(_playlist.id), Variable.withString(id)],
    ).getSingleOrNull();
    final secs = e?.readNullable<double>('s') ?? 0;
    return secs > 0 ? (secs / 60).round() : null;
  }

  Future<List<(String, String)>> _liveCategories(Set<String> excluded) async => [
        for (final c in await _db.getCategoriesByTypeAndPlaylist(
            _playlist.id, CategoryType.live))
          if (!excluded.contains(c.categoryId)) (c.categoryId, c.categoryName),
      ];

  Future<ToolOutcome> _searchLive(String? query, String? category, int limit,
      Set<String> excluded) async {
    final items = <AssistantItem>[];
    if (query != null) {
      final page = await SearchRepository.instance.search(query,
          type: ContentType.liveStream, playlistId: _playlist.id, limit: 40);
      String? categoryId;
      if (category != null) {
        categoryId = (await _liveCategories(excluded))
            .where((c) => foldText(c.$2).contains(foldText(category)))
            .map((c) => c.$1)
            .firstOrNull;
      }
      for (final m in page.items) {
        final item = _fromContent(m.content);
        if (categoryId != null && item.categoryId != categoryId) continue;
        items.add(item);
      }
    } else if (category != null) {
      final all = await _liveCategories(excluded);
      final hit = all
          .where((c) => foldText(c.$2).contains(foldText(category)))
          .firstOrNull;
      if (hit == null) {
        return ToolOutcome.error('unknown_category',
            {'categories': [for (final c in all.take(40)) c.$2]});
      }
      final List<LiveStream> channels =
          await _db.getLiveStreamsByCategoryId(_playlist.id, hit.$1, top: 40);
      for (final ch in channels) {
        items.add(_fromContent(SearchRepository.matchLive(_playlist, ch).content));
      }
    } else {
      return ToolOutcome.error('need_query_or_category', const {
        'hint': 'for live channels give a name or a category (list_filters)',
      });
    }
    return _list(items, limit);
  }

  Future<ToolOutcome> _filters(Map<String, Object?> args) async {
    final kind = AssistantKind.parse(args['type']);
    if (kind == null) return ToolOutcome.error('invalid_type');
    final excluded = await _excluded();
    if (kind == AssistantKind.live) {
      return ToolOutcome({
        'categories': [
          for (final c in (await _liveCategories(excluded)).take(60)) c.$2,
        ],
      });
    }
    final repo = _repo(kind == AssistantKind.series);
    final facets = await repo.facets(excluded);
    return ToolOutcome({
      'genres': facets.genres.values.toList(),
      'decades': facets.decades,
      'categories': [
        for (final c in (await repo.categories(excluded)).take(60)) c.name,
      ],
    });
  }

  // --- Lo del usuario ---------------------------------------------------------

  Future<ToolOutcome> _library(Map<String, Object?> args) async {
    final list = args['list'];
    final kind = AssistantKind.parse(args['type']);
    final limit = _limit(args['limit']);
    if (list == 'wishlist') {
      final wishes = await TmdbWishlistService.getItems();
      return ToolOutcome({
        'note': 'wanted titles that are not in the catalogue; they have no ref',
        'items': [
          for (final w in wishes.take(limit)) {'title': w.title},
        ],
      });
    }
    final scope = switch (list) {
      'continue_watching' => CatalogScopeType.continueWatching,
      'history' => CatalogScopeType.history,
      'favorites' => CatalogScopeType.myList,
      _ => null,
    };
    if (scope == null) return ToolOutcome.error('invalid_list');
    final excluded = await _excluded();
    final items = <AssistantItem>[];
    for (final k in const [AssistantKind.movie, AssistantKind.series]) {
      if (kind != null && kind != k) continue;
      final series = k == AssistantKind.series;
      final entries = await _repo(series).page(
        CatalogQuery(scope: CatalogScope(scope), excludedCategoryIds: excluded),
        offset: 0,
        limit: limit,
      );
      items.addAll([for (final e in entries) _fromEntry(e, series)]);
    }
    if ((kind == null || kind == AssistantKind.live) &&
        scope == CatalogScopeType.myList) {
      for (final f in await _db.getFavoritesByContentType(
          _playlist.id, ContentType.liveStream)) {
        final ch = await _db.findLiveStreamById(f.streamId, _playlist.id);
        if (ch == null || excluded.contains(ch.categoryId)) continue;
        items.add(_fromContent(
            SearchRepository.matchLive(_playlist, ch).content,
            favorite: true));
      }
    }
    return _list(_interleave(items, kind == null ? 2 : 1), limit);
  }

  Future<ToolOutcome> _recommend(Map<String, Object?> args) async {
    final kind = AssistantKind.parse(args['type']);
    final limit = _limit(args['limit']);
    final asked = _text(args['genre']);
    final excluded = await _excluded();
    final out = <String, AssistantItem>{};
    final resume = <AssistantItem>[];

    for (final k in const [AssistantKind.movie, AssistantKind.series]) {
      if (kind != null && kind != k) continue;
      final series = k == AssistantKind.series;
      final repo = _repo(series);
      CatalogQuery q(CatalogScopeType scope,
              {CatalogFilter filter = CatalogFilter.none,
              CatalogSort sort = CatalogSort.rating}) =>
          CatalogQuery(
            scope: CatalogScope(scope),
            sort: sort,
            filter: filter,
            excludedCategoryIds: excluded,
          );

      for (final e in await repo.page(q(CatalogScopeType.continueWatching),
          offset: 0, limit: 2)) {
        resume.add(_fromEntry(e, series, reason: 'left half-way'));
      }
      final genres = (await repo.facets(excluded)).genres;
      final List<String> keys;
      if (asked != null) {
        final wanted = foldGenre(asked);
        keys = [
          for (final g in genres.keys)
            if (g == wanted || g.contains(wanted) || wanted.contains(g)) g,
        ].take(1).toList();
      } else {
        // Los géneros que más ve, por su historial.
        final seen = <String, int>{};
        for (final e in await repo.page(q(CatalogScopeType.history),
            offset: 0, limit: 40)) {
          for (final g in _foldGenres(e.genre ?? '')) {
            if (genres.containsKey(g)) seen[g] = (seen[g] ?? 0) + 1;
          }
        }
        keys = (seen.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .take(3)
            .map((e) => e.key)
            .toList();
      }
      for (final g in keys) {
        for (final e in await repo.page(
            q(CatalogScopeType.all,
                filter: CatalogFilter(
                    genre: g, state: CatalogWatchState.unwatched)),
            offset: 0,
            limit: 6)) {
          final item = _fromEntry(e, series,
              reason: asked != null ? null : 'you watch ${genres[g]}');
          out.putIfAbsent(item.ref, () => item);
        }
      }
      if (asked == null) {
        for (final e in await repo.page(
            q(CatalogScopeType.all,
                filter: const CatalogFilter(state: CatalogWatchState.unwatched)),
            offset: 0,
            limit: 6)) {
          final item = _fromEntry(e, series, reason: 'top rated, not watched');
          out.putIfAbsent(item.ref, () => item);
        }
        for (final e in await repo.page(
            q(CatalogScopeType.recent,
                filter: const CatalogFilter(state: CatalogWatchState.unwatched)),
            offset: 0,
            limit: 3)) {
          final item = _fromEntry(e, series, reason: 'recently added');
          out.putIfAbsent(item.ref, () => item);
        }
      }
    }
    final picks = _interleave(out.values.toList(), kind == null ? 2 : 1);
    return _list([...resume.take(2), ...picks], limit);
  }

  Future<ToolOutcome> _details(Map<String, Object?> args) async {
    final item = _itemOf(args);
    if (item == null) return _badRef;
    final content = await item.content();
    if (content == null) return ToolOutcome.error('gone');
    final out = <String, Object?>{...item.toModel()};
    final s = content.seriesStream;
    if (s != null) {
      out.addAll({
        if ((s.plot ?? '').isNotEmpty) 'plot': _clip(s.plot!, 500),
        if ((s.cast ?? '').isNotEmpty) 'cast': _clip(s.cast!, 200),
        if ((s.director ?? '').isNotEmpty) 'director': _clip(s.director!, 80),
        if ((s.releaseDate ?? '').isNotEmpty) 'released': s.releaseDate,
      });
    }
    if (item.kind == AssistantKind.series) {
      final rows = await _db.customSelect(
        'SELECT season, COUNT(*) AS n FROM episodes WHERE playlist_id = ? '
        'AND series_id = ? GROUP BY season ORDER BY season',
        variables: [
          Variable.withString(_playlist.id),
          Variable.withString(item.id),
        ],
      ).get();
      if (rows.isNotEmpty) {
        out['seasons'] = [
          for (final r in rows)
            {'season': r.read<int>('season'), 'episodes': r.read<int>('n')},
        ];
      } else {
        out['seasons_note'] = 'episodes load when the series page is opened';
      }
      final last = await _db.customSelect(
        'SELECT title FROM watch_histories WHERE playlist_id = ? '
        'AND series_id = ? ORDER BY last_watched DESC LIMIT 1',
        variables: [
          Variable.withString(_playlist.id),
          Variable.withString(item.id),
        ],
      ).getSingleOrNull();
      if (last != null) out['last_watched_episode'] = last.read<String>('title');
    }
    final minutes = await _minutes(item.id, item.kind == AssistantKind.series);
    if (minutes != null) out['minutes'] = minutes;
    return ToolOutcome(out, cards: [item]);
  }

  static String _clip(String s, int max) =>
      s.length > max ? '${s.substring(0, max)}…' : s;

  // --- Acciones ---------------------------------------------------------------

  ToolOutcome _hosted(HostResult r, AssistantItem item, AssistantDoneKind kind) =>
      switch (r) {
        HostResult.done => ToolOutcome({'ok': true, 'title': item.title},
            done: AssistantDone(kind, subject: item.title)),
        HostResult.blocked => ToolOutcome(
            {'error': 'parental_lock', 'hint': 'the user did not enter the PIN'},
            done: AssistantDone(AssistantDoneKind.blocked, subject: item.title)),
        HostResult.unavailable => ToolOutcome.error('unavailable'),
      };

  Future<ToolOutcome> _open(Map<String, Object?> args) async {
    final item = _itemOf(args);
    if (item == null) return _badRef;
    return _hosted(await host.open(item), item, AssistantDoneKind.opened);
  }

  Future<ToolOutcome> _play(Map<String, Object?> args) async {
    final item = _itemOf(args);
    if (item == null) return _badRef;
    final season = _whole(args['season']), episode = _whole(args['episode']);
    if ((season == null) != (episode == null)) {
      return ToolOutcome.error('need_season_and_episode');
    }
    if (season != null && item.kind != AssistantKind.series) {
      return ToolOutcome.error('not_a_series');
    }
    return _hosted(await host.play(item, season: season, episode: episode),
        item, AssistantDoneKind.playing);
  }

  Future<ToolOutcome> _trailer(Map<String, Object?> args) async {
    final item = _itemOf(args);
    final title = item?.title ?? _text(args['title']);
    if (title == null) return ToolOutcome.error('need_ref_or_title');
    final content = await item?.content();
    final key = content?.vodStream?.youtubeTrailer ??
        content?.seriesStream?.youtubeTrailer;
    final year = item?.year ?? _whole(args['year']);
    final ok = await host.trailer(
      youtubeKey: key != null && RegExp(r'^[\w-]{6,20}$').hasMatch(key)
          ? key
          : null,
      query: '$title${year == null ? '' : ' $year'} trailer',
    );
    return ok
        ? ToolOutcome({'ok': true, 'title': title},
            done: AssistantDone(AssistantDoneKind.trailer, subject: title))
        : ToolOutcome.error('unavailable');
  }

  Future<ToolOutcome> _favorite(Map<String, Object?> args) async {
    final item = _itemOf(args);
    final want = _flag(args['favorite']);
    if (item == null) return _badRef;
    if (want == null) return ToolOutcome.error('invalid_arguments');
    final content = await item.content();
    if (content == null) return ToolOutcome.error('gone');
    final favorites = FavoritesRepository();
    Future<void> set(bool on) async {
      final now = await favorites.isFavorite(content.id, content.contentType);
      if (now == on) return;
      on
          ? await favorites.addFavorite(content)
          : await favorites.removeFavorite(content.id, content.contentType);
      item.favorite = on;
    }

    final before = await favorites.isFavorite(content.id, content.contentType);
    await set(want);
    return ToolOutcome(
      {'ok': true, 'title': item.title, 'favorite': want},
      done: AssistantDone(
        want ? AssistantDoneKind.favoriteAdded : AssistantDoneKind.favoriteRemoved,
        subject: item.title,
        undo: before == want ? null : () => set(before),
      ),
    );
  }

  Future<ToolOutcome> _watched(Map<String, Object?> args) async {
    final item = _itemOf(args);
    final want = _flag(args['watched']);
    if (item == null) return _badRef;
    if (want == null) return ToolOutcome.error('invalid_arguments');
    if (item.kind == AssistantKind.live) return ToolOutcome.error('not_for_live');
    final series = item.kind == AssistantKind.series;
    final repo = _repo(series);
    final content = await item.content();
    if (content == null) return ToolOutcome.error('gone');

    Future<bool> set(bool on) async {
      if (series) {
        if (!await repo.setSeriesWatched(item.id, on)) return false;
      } else {
        await repo.setMovieWatched(content, on);
      }
      item.watched = on;
      await host.historyChanged();
      return true;
    }

    final before = item.watched;
    if (!await set(want)) {
      return ToolOutcome.error('episodes_unknown', const {
        'hint': 'open the series page once so its episodes load, then retry',
      });
    }
    // Desmarcar borra el progreso que hubiera: eso no se puede devolver.
    final undoable = want && !before && item.progress == null;
    return ToolOutcome(
      {'ok': true, 'title': item.title, 'watched': want},
      done: AssistantDone(
        want ? AssistantDoneKind.markedWatched : AssistantDoneKind.markedUnwatched,
        subject: item.title,
        undo: undoable ? () => set(false) : null,
      ),
    );
  }

  // --- Ajustes ----------------------------------------------------------------

  Future<ToolOutcome> _listSettings(Map<String, Object?> args) async {
    final search = _text(args['search']);
    var all = host.settings();
    if (search != null) {
      final words = foldText(search).split(' ').where((w) => w.length > 1);
      all = [
        for (final s in all)
          if (words.any((w) =>
              foldText('${s.title} ${s.section} ${s.id}').contains(w)))
            s,
      ];
    }
    const cap = 30;
    return ToolOutcome({
      'count': all.length,
      if (all.length > cap) 'hint': 'too many; pass "search" to narrow down',
      'settings': [for (final s in all.take(cap)) s.toModel()],
    });
  }

  Future<ToolOutcome> _setSetting(Map<String, Object?> args) async {
    final id = _text(args['id']);
    final setting = host.settings().where((s) => s.id == id).firstOrNull;
    if (setting == null) {
      return ToolOutcome.error('unknown_setting',
          const {'hint': 'use an id from list_settings'});
    }
    final raw = args['value'];
    final Object? value = switch (setting.kind) {
      'toggle' => _flag(raw),
      'number' => () {
          final n = _number(raw);
          if (n == null || n < setting.min! || n > setting.max!) return null;
          final step = setting.step ?? 1;
          final snapped = setting.min! + ((n - setting.min!) / step).round() * step;
          return setting.value is int ? snapped.round() : snapped;
        }(),
      _ => setting.options.keys
          .where((o) => o == raw || '$o' == '$raw')
          .firstOrNull,
    };
    if (value == null) {
      return ToolOutcome.error('invalid_value', {'allowed': setting.toModel()});
    }
    if (value == setting.value) {
      return ToolOutcome({'ok': true, 'unchanged': true});
    }
    if (setting.sensitive) {
      if (!await host.confirm(AssistantConfirm.parentalSetting,
          subject: setting.title)) {
        return _declined(setting.title);
      }
      if (!await host.verifyPin()) {
        return ToolOutcome({'error': 'parental_lock'},
            done: AssistantDone(AssistantDoneKind.blocked,
                subject: setting.title));
      }
    }
    final before = setting.value;
    if (!await host.applySetting(setting.id, value)) {
      return ToolOutcome.error('invalid_value', {'allowed': setting.toModel()});
    }
    final label = setting.options[value] ?? '$value';
    return ToolOutcome(
      {'ok': true, 'setting': setting.title, 'value': value},
      done: AssistantDone(
        AssistantDoneKind.settingChanged,
        subject: setting.title,
        value: value is bool ? null : label,
        // Lo protegido no se deshace con un botón: pasaría sin PIN.
        undo: setting.sensitive
            ? null
            : () async {
                await host.applySetting(setting.id, before);
              },
      ),
    );
  }

  ToolOutcome _declined(String? subject) => ToolOutcome(
        {'error': 'declined', 'hint': 'the user said no; do not retry'},
        done: AssistantDone(AssistantDoneKind.declined, subject: subject),
      );

  // --- Navegación y listas ----------------------------------------------------

  Future<ToolOutcome> _navigate(Map<String, Object?> args) async {
    final screen = AssistantScreen.parse(args['screen']);
    if (screen == null) return ToolOutcome.error('unknown_screen');
    return await host.navigate(screen)
        ? ToolOutcome({'ok': true},
            done: AssistantDone(AssistantDoneKind.navigated,
                subject: screen.name))
        : ToolOutcome.error('unavailable');
  }

  /// Nombre de una lista, para el modelo. Quien no le puso nombre tiene el del
  /// servidor: ese no sale.
  static String sourceLabel(Playlist p, int index) {
    final name = p.name.trim();
    final looksLikeHost = name.isEmpty ||
        name.contains('://') ||
        RegExp(r'^[\w\-.]+\.[a-zA-Z]{2,}(?::\d+)?(?:/\S*)?$').hasMatch(name) ||
        RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}').hasMatch(name);
    return looksLikeHost ? 'List ${index + 1}' : name;
  }

  Future<ToolOutcome> _sources() async {
    final all = await PlaylistService.getPlaylists();
    return ToolOutcome({
      'sources': [
        for (final (i, p) in all.indexed)
          {
            'name': sourceLabel(p, i),
            'kind': p.type.name,
            if (p.id == _playlist.id) 'active': true,
          },
      ],
    });
  }

  // --- Lo que no tiene vuelta atrás -------------------------------------------

  Future<ToolOutcome> _clear(Map<String, Object?> args) async {
    final (confirm, done) = switch (args['what']) {
      'history' => (
          AssistantConfirm.clearHistory,
          AssistantDoneKind.historyCleared
        ),
      'favorites' => (
          AssistantConfirm.clearFavorites,
          AssistantDoneKind.favoritesCleared
        ),
      'search_history' => (
          AssistantConfirm.clearSearches,
          AssistantDoneKind.searchesCleared
        ),
      _ => (null, null),
    };
    if (confirm == null) return ToolOutcome.error('invalid_arguments');
    if (!await host.confirm(confirm)) return _declined(null);
    switch (confirm) {
      case AssistantConfirm.clearHistory:
        await WatchHistoryService().clearAllHistory();
        await host.historyChanged();
      case AssistantConfirm.clearFavorites:
        await FavoritesRepository().clearAllFavorites();
      default:
        await RecentSearchesService.clear();
    }
    return ToolOutcome({'ok': true}, done: AssistantDone(done!));
  }

  Future<ToolOutcome> _disconnect(Map<String, Object?> args) async {
    final account = args['account'];
    final confirm = switch (account) {
      'trakt' => AssistantConfirm.disconnectTrakt,
      'drive' => AssistantConfirm.disconnectDrive,
      _ => null,
    };
    if (confirm == null) return ToolOutcome.error('invalid_arguments');
    if (!await host.confirm(confirm)) return _declined(null);
    await host.disconnect(account as String);
    return ToolOutcome({'ok': true},
        done: AssistantDone(AssistantDoneKind.accountDisconnected,
            subject: account == 'trakt' ? 'Trakt' : 'Google Drive'));
  }

  Future<ToolOutcome> _protected(Map<String, Object?> args) async {
    final confirm = switch (args['action']) {
      'restore_backup' => AssistantConfirm.restoreBackup,
      'change_pin' => AssistantConfirm.changePin,
      _ => null,
    };
    if (confirm == null) return ToolOutcome.error('invalid_arguments');
    if (!await host.confirm(confirm)) return _declined(null);
    if (!await host.navigate(AssistantScreen.settings)) {
      return ToolOutcome.error('unavailable');
    }
    return ToolOutcome({
      'ok': true,
      'note': 'Settings is open; the user completes it there themselves',
    }, done: const AssistantDone(AssistantDoneKind.navigated, subject: 'settings'));
  }

  // --- Privacidad -------------------------------------------------------------

  static final _url = RegExp(r'''[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s"'<>\\]+''');

  /// Lo que se manda al modelo, sin direcciones ni datos de acceso de ninguna
  /// lista. Es la última red: las herramientas ya no los ponen.
  static String scrub(String text, Iterable<Playlist> playlists) {
    var out = text.replaceAll(_url, '[…]');
    for (final p in playlists) {
      final host = Uri.tryParse(p.url ?? '')?.host ?? '';
      for (final secret in [p.username, p.password, host]) {
        if (secret != null && secret.length >= 4) {
          out = out.replaceAll(secret, '[…]');
        }
      }
    }
    return out;
  }

  /// El resultado como texto para el modelo, acotado.
  static String encode(Map<String, Object?> result) {
    var text = jsonEncode(result);
    final items = result['items'];
    if (text.length > maxResultChars && items is List && items.length > 3) {
      final fewer = {...result, 'items': items.take(items.length ~/ 2).toList()};
      text = jsonEncode(fewer);
    }
    return text.length > maxResultChars
        ? '${text.substring(0, maxResultChars)}…'
        : text;
  }
}
