import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:http/http.dart' as http;

import 'trakt_auth.dart';
import 'trakt_clock.dart';
import 'trakt_models.dart';

/// Marcas de `sync/last_activities` que deciden qué hay que volver a bajar.
class TraktActivities {
  const TraktActivities({
    this.moviesWatched = '',
    this.episodesWatched = '',
    this.moviesPaused = '',
    this.episodesPaused = '',
    this.watchlist = '',
  });

  final String moviesWatched;
  final String episodesWatched;
  final String moviesPaused;
  final String episodesPaused;
  final String watchlist;

  factory TraktActivities.fromTrakt(Map<String, dynamic> j) {
    String at(String group, String field) {
      final g = j[group];
      final v = g is Map ? g[field] : null;
      return v is String ? v : '';
    }

    return TraktActivities(
      moviesWatched: at('movies', 'watched_at'),
      episodesWatched: at('episodes', 'watched_at'),
      moviesPaused: at('movies', 'paused_at'),
      episodesPaused: at('episodes', 'paused_at'),
      watchlist: '${at('watchlist', 'updated_at')}'
          '|${at('movies', 'watchlisted_at')}|${at('shows', 'watchlisted_at')}',
    );
  }

  TraktActivities withWatchlist(String value) => TraktActivities(
        moviesWatched: moviesWatched,
        episodesWatched: episodesWatched,
        moviesPaused: moviesPaused,
        episodesPaused: episodesPaused,
        watchlist: value,
      );

  Map<String, dynamic> toJson() => {
        'mw': moviesWatched,
        'ew': episodesWatched,
        'mp': moviesPaused,
        'ep': episodesPaused,
        'wl': watchlist,
      };

  factory TraktActivities.fromJson(Object? raw) {
    final j = raw is Map ? raw : const {};
    String s(String k) => j[k] is String ? j[k] as String : '';
    return TraktActivities(
      moviesWatched: s('mw'),
      episodesWatched: s('ew'),
      moviesPaused: s('mp'),
      episodesPaused: s('ep'),
      watchlist: s('wl'),
    );
  }
}

class TraktHistoryResult {
  const TraktHistoryResult(this.added, this.notFound);
  final int added;

  /// Claves de [TraktRef] que Trakt no reconoce.
  final Set<String> notFound;
}

/// API de Trakt. Reglas de la casa: nada se escribe si [mayWrite] dice que no,
/// una escritura por segundo como mucho,
/// 401 → renovar una vez, 429 → [TraktException] con su `Retry-After`, y toda
/// lectura se pagina hasta recibir una página vacía.
class TraktClient {
  TraktClient({
    required this.auth,
    required http.Client httpClient,
    required this.mayWrite,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
    this.writeInterval = const Duration(seconds: 1),
    this.onServerDate,
    this.elapsed = monotonic,
  })  : _http = httpClient,
        _delay = delay ?? Future<void>.delayed,
        _now = now ?? DateTime.now;

  final TraktAuth auth;
  final http.Client _http;

  /// LA compuerta de escritura: [_send] la consulta justo antes de cada
  /// petición que no sea de lectura. Con ella cerrada nada llega a Trakt, lo
  /// pida quien lo pida.
  final bool Function() mayWrite;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;
  final Duration writeInterval;

  /// Cuánto va Trakt por delante de este aparato, según cada respuesta.
  final void Function(Duration offset)? onServerDate;

  final Elapsed elapsed;

  static const _timeout = Duration(seconds: 25);
  static const _pageSize = 250;
  static const _maxPages = 400;

  Future<void> _writeGate = Future.value();
  Duration? _lastWrite;

  /// Espera turno para escribir: Trakt admite una escritura por segundo. El
  /// turno se devuelve con la función recibida al llegar la respuesta: contar
  /// desde el envío dejaría que la red juntara dos.
  Future<void Function()> _awaitWriteSlot() async {
    final prev = _writeGate;
    final turn = Completer<void>();
    _writeGate = turn.future;
    await prev;
    final last = _lastWrite;
    if (last != null) {
      final wait = writeInterval - (elapsed() - last);
      if (wait > Duration.zero) await _delay(wait);
    }
    return () {
      _lastWrite = elapsed();
      turn.complete();
    };
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool authed = true,
  }) async {
    var tokens = authed ? await auth.validTokens() : null;
    for (var attempt = 0;; attempt++) {
      final release = method == 'GET' ? null : await _awaitWriteSlot();
      // Después de esperar turno: pudo apagarse mientras tanto.
      if (release != null && !mayWrite()) {
        release();
        throw const TraktException(TraktErrorKind.receiveOnly);
      }
      final req = http.Request(
        method,
        Uri.parse('${auth.config.apiBase}$path').replace(
          queryParameters: query == null || query.isEmpty ? null : query,
        ),
      );
      req.headers.addAll({
        'Content-Type': 'application/json',
        'User-Agent': auth.userAgent,
        'trakt-api-version': '2',
        'trakt-api-key': tokens?.clientId ?? auth.config.clientId,
        if (tokens != null) 'Authorization': 'Bearer ${tokens.access}',
      });
      if (body != null) req.body = jsonEncode(body);
      final http.Response r;
      try {
        r = await _http
            .send(req)
            .then(http.Response.fromStream)
            .timeout(_timeout);
      } catch (_) {
        throw const TraktException(TraktErrorKind.network);
      } finally {
        release?.call();
      }
      if (tokens != null) _noteDate(r.headers);
      if (r.statusCode >= 200 && r.statusCode < 300) return r;
      if (r.statusCode == 401 && tokens != null && attempt == 0) {
        tokens = await auth.refresh(tokens);
        continue;
      }
      throw TraktException(
        switch (r.statusCode) {
          400 || 412 || 422 => TraktErrorKind.invalid,
          401 => TraktErrorKind.unauthorized,
          403 => TraktErrorKind.client,
          404 => TraktErrorKind.notFound,
          409 => TraktErrorKind.conflict,
          420 || 426 => TraktErrorKind.accountLimit,
          423 => TraktErrorKind.locked,
          429 => TraktErrorKind.rateLimited,
          >= 500 => TraktErrorKind.server,
          _ => TraktErrorKind.invalid,
        },
        status: r.statusCode,
        retryAfter: TraktAuth.parseRetryAfter(r.headers['retry-after']),
      );
    }
  }

  void _noteDate(Map<String, String> headers) {
    final raw = headers['date'];
    // Una respuesta guardada por un intermediario trae la fecha de entonces.
    if (raw == null || headers.containsKey('age')) return;
    try {
      onServerDate?.call(HttpDate.parse(raw).difference(_now()));
    } catch (_) {
      // Cabecera rara: se sigue con el último desfase conocido.
    }
  }

  static dynamic _decode(http.Response r) {
    try {
      return jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw const TraktException(TraktErrorKind.server);
    }
  }

  /// Recorre todas las páginas hasta una vacía (lo que pide la documentación:
  /// las cabeceras de recuento pueden ser de relleno); [onItem] recibe cada elemento para no retener
  /// el JSON entero de un historial de miles de títulos.
  Future<void> _paged(
    String path,
    void Function(Map<String, dynamic>) onItem, {
    Map<String, String> query = const {},
  }) async {
    String? previousFirst;
    for (var page = 1; page <= _maxPages; page++) {
      final r = await _send('GET', path, query: {
        ...query,
        'page': '$page',
        'limit': '$_pageSize',
      });
      final list = _decode(r);
      if (list is! List || list.isEmpty) return;
      // Un servidor que ignore `page` devolvería siempre lo mismo.
      final first = jsonEncode(list.first);
      if (first == previousFirst) return;
      previousFirst = first;
      for (final item in list) {
        if (item is Map<String, dynamic>) onItem(item);
      }
    }
  }

  // ── Lectura ───────────────────────────────────────────────────────────────

  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toLocal() : null;
  static int? _int(Object? v) => v is num ? v.toInt() : null;
  static int? _tmdb(Object? media) {
    final ids = media is Map ? media['ids'] : null;
    final id = ids is Map ? _int(ids['tmdb']) : null;
    return id != null && id > 0 ? id : null;
  }

  static String _title(Object? media) =>
      media is Map && media['title'] is String ? media['title'] as String : '';
  static int? _year(Object? media) =>
      media is Map ? _int(media['year']) : null;

  /// Película o episodio de un elemento de historial o de reproducción.
  static TraktRef? _refOf(Map<String, dynamic> j) {
    final movie = j['movie'];
    if (movie is Map) {
      final id = _tmdb(movie);
      return id == null
          ? null
          : TraktRef.movie(id, title: _title(movie), year: _year(movie));
    }
    final show = j['show'], ep = j['episode'];
    final id = _tmdb(show);
    if (id == null || ep is! Map) return null;
    final s = _int(ep['season']), n = _int(ep['number']);
    if (s == null || n == null) return null;
    return TraktRef.episode(id, s, n, title: _title(show), year: _year(show));
  }

  Future<String> username() async {
    final j = _decode(await _send('GET', '/users/settings'));
    final user = j is Map ? j['user'] : null;
    final name = user is Map ? user['username'] : null;
    return name is String ? name : '';
  }

  Future<TraktActivities> lastActivities() async {
    final j = _decode(await _send('GET', '/sync/last_activities'));
    return TraktActivities.fromTrakt(j is Map<String, dynamic> ? j : const {});
  }

  Future<List<TraktWatchedMovie>> watchedMovies() async {
    final out = <TraktWatchedMovie>[];
    await _paged('/sync/watched/movies', (j) {
      final id = _tmdb(j['movie']);
      final at = _date(j['last_watched_at']);
      if (id == null || at == null) return;
      out.add(TraktWatchedMovie(
        TraktRef.movie(id, title: _title(j['movie']), year: _year(j['movie'])),
        at,
        plays: _int(j['plays']) ?? 1,
        runtimeMinutes: _int((j['movie'] as Map)['runtime']),
      ));
    });
    return out;
  }

  Future<List<TraktWatchedShow>> watchedShows() async {
    final out = <TraktWatchedShow>[];
    await _paged('/sync/watched/shows', query: {'extended': 'progress'}, (j) {
      final show = j['show'];
      final id = _tmdb(show);
      final seasons = j['seasons'];
      if (id == null || seasons is! List) return;
      final eps = <(int, int), DateTime>{}, plays = <(int, int), int>{};
      for (final s in seasons.whereType<Map>()) {
        final number = _int(s['number']);
        final list = s['episodes'];
        if (number == null || list is! List) continue;
        for (final e in list.whereType<Map>()) {
          final n = _int(e['number']);
          final at = _date(e['last_watched_at']);
          if (n == null || at == null) continue;
          eps[(number, n)] = at;
          plays[(number, n)] = _int(e['plays']) ?? 1;
        }
      }
      if (eps.isEmpty) return;
      out.add(TraktWatchedShow(
        tmdb: id,
        title: _title(show),
        year: _year(show),
        runtimeMinutes: _int((show as Map)['runtime']),
        episodes: eps,
        plays: plays,
      ));
    });
    return out;
  }

  Future<List<TraktPlayback>> playback() async {
    final out = <TraktPlayback>[];
    await _paged('/sync/playback', query: {'extended': 'full'}, (j) {
      final ref = _refOf(j);
      final at = _date(j['paused_at']);
      final p = j['progress'];
      if (ref == null || at == null || p is! num) return;
      final media = j['movie'] ?? j['episode'];
      out.add(TraktPlayback(
        ref: ref,
        progress: p.toDouble(),
        pausedAt: at,
        runtimeMinutes: media is Map ? _int(media['runtime']) : null,
      ));
    });
    return out;
  }

  /// Reproducciones registradas entre dos fechas. Trakt redondea al minuto.
  Future<List<TraktHistoryItem>> history(DateTime from, DateTime to) async {
    final out = <TraktHistoryItem>[];
    await _paged('/sync/history', query: {
      'start_at': from.toUtc().toIso8601String(),
      'end_at': to.toUtc().toIso8601String(),
    }, (j) {
      final ref = _refOf(j);
      final id = _int(j['id']);
      final at = _date(j['watched_at']);
      if (ref != null && id != null && at != null) {
        out.add(TraktHistoryItem(id, ref, at));
      }
    });
    return out;
  }

  Future<List<TraktTitle>> watchlist() async {
    final out = <TraktTitle>[];
    for (final type in const ['movies', 'shows']) {
      await _paged('/sync/watchlist/$type/added/desc', (j) {
        final isShow = type == 'shows';
        final media = j[isShow ? 'show' : 'movie'];
        final id = _tmdb(media);
        if (id == null) return;
        out.add(TraktTitle(
          isShow: isShow,
          tmdb: id,
          title: _title(media),
          year: _year(media),
        ));
      });
    }
    return out;
  }

  /// Búsqueda pública (no necesita cuenta) para emparejar a mano.
  Future<List<TraktTitle>> search(String text, {required bool show}) async {
    final type = show ? 'show' : 'movie';
    final j = _decode(await _send(
      'GET',
      '/search/$type',
      query: {'query': text, 'limit': '20'},
      authed: false,
    ));
    return [
      if (j is List)
        for (final e in j.whereType<Map>())
          if (_tmdb(e[type]) case final int id)
            TraktTitle(
              isShow: show,
              tmdb: id,
              title: _title(e[type]),
              year: _year(e[type]),
            ),
    ];
  }

  // ── Escritura ─────────────────────────────────────────────────────────────

  /// Envía `start`, `pause` o `stop`. Devuelve el id de historial si Trakt lo
  /// dio por visto. [progress] va de 0 a 100.
  Future<int?> scrobble(String action, TraktRef ref, double progress) async {
    final p = double.parse(progress.clamp(0, 100).toStringAsFixed(2));
    final media = await _scrobbleMedia(ref);
    if (media == null) throw const TraktException(TraktErrorKind.notFound);
    final j = _decode(await _send(
      'POST',
      '/scrobble/$action',
      body: {...media, 'progress': p},
    ));
    if (j is! Map || action != 'stop' || j['action'] == 'pause') return null;
    final id = _int(j['id']);
    return id != null && id > 0 ? id : null;
  }

  /// Identidades ya preguntadas en esta sesión.
  final Map<String, Map<String, dynamic>> _media = {};

  /// El título como lo pide el contrato de `scrobble`: una película con título,
  /// año e ids; un episodio, por SU id (no por serie, temporada y número).
  Future<Map<String, dynamic>?> _scrobbleMedia(TraktRef ref) async {
    final known = _media[ref.key];
    if (known != null) return known;
    if (ref.kind == TraktKind.movie) {
      if (ref.title.isNotEmpty && ref.year != null) {
        return {
          'movie': {
            'title': ref.title,
            'year': ref.year,
            'ids': {'tmdb': ref.tmdb},
          },
        };
      }
      final movie = await _byTmdb('movie', ref.tmdb);
      final ids = movie?['ids'];
      if (movie == null || ids is! Map) return null;
      return _media[ref.key] = {
        'movie': {
          'title': _title(movie),
          'year': _year(movie) ?? ref.year,
          'ids': {'trakt': ids['trakt'], 'tmdb': ref.tmdb},
        },
      };
    }
    final id = await episodeId(ref);
    if (id == null) return null;
    return _media[ref.key] = {
      'episode': {
        'ids': {'trakt': id},
      },
    };
  }

  final Map<int, int> _showIds = {};

  Future<Map<dynamic, dynamic>?> _byTmdb(String type, int tmdb) async {
    final found = _decode(await _send(
      'GET',
      '/search/tmdb/$tmdb',
      query: {'type': type},
      authed: false,
    ));
    final first = found is List && found.isNotEmpty ? found.first : null;
    final media = first is Map ? first[type] : null;
    return media is Map ? media : null;
  }

  /// Id de Trakt de un episodio, o null si Trakt no lo tiene.
  Future<int?> episodeId(TraktRef ref) async {
    try {
      var showId = _showIds[ref.tmdb];
      if (showId == null) {
        final ids = (await _byTmdb('show', ref.tmdb))?['ids'];
        showId = ids is Map ? _int(ids['trakt']) : null;
        if (showId == null) return null;
        _showIds[ref.tmdb] = showId;
      }
      final ep = _decode(await _send(
        'GET',
        '/shows/$showId/seasons/${ref.season}/episodes/${ref.number}',
        authed: false,
      ));
      final epIds = ep is Map ? ep['ids'] : null;
      return epIds is Map ? _int(epIds['trakt']) : null;
    } on TraktException catch (e) {
      if (e.kind == TraktErrorKind.notFound) return null;
      rethrow;
    }
  }

  /// Cuerpo de lote: episodios agrupados por serie y temporada. [watchedAt]
  /// null omite la fecha (bajas).
  static Map<String, dynamic> batchBody(
    Iterable<(TraktRef, DateTime?)> items,
  ) {
    Map<String, dynamic> stamp(DateTime? at) =>
        at == null ? {} : {'watched_at': at.toUtc().toIso8601String()};
    final movies = <Map<String, dynamic>>[];
    final shows = <int, Map<int, List<Map<String, dynamic>>>>{};
    for (final (ref, at) in items) {
      if (ref.kind == TraktKind.movie) {
        movies.add({
          'ids': {'tmdb': ref.tmdb},
          ...stamp(at),
        });
      } else {
        ((shows[ref.tmdb] ??= {})[ref.season] ??= []).add({
          'number': ref.number,
          ...stamp(at),
        });
      }
    }
    return {
      if (movies.isNotEmpty) 'movies': movies,
      if (shows.isNotEmpty)
        'shows': [
          for (final s in shows.entries)
            {
              'ids': {'tmdb': s.key},
              'seasons': [
                for (final e in s.value.entries)
                  {'number': e.key, 'episodes': e.value},
              ],
            },
        ],
    };
  }

  static Set<String> _notFound(Object? j, Iterable<TraktRef> sent) {
    final nf = j is Map ? j['not_found'] : null;
    if (nf is! Map) return const {};
    final out = <String>{};
    List<Object?> list(String k) => nf[k] is List ? nf[k] as List : const [];
    for (final m in list('movies')) {
      final id = _tmdb(m);
      if (id != null) out.add('m:$id');
    }
    // Si falta la serie entera viene en `shows`; si faltan una temporada o un
    // episodio, en su propia lista y con la misma forma (la serie, con eso solo).
    for (final s in [
      ...list('shows'),
      ...list('seasons'),
      ...list('episodes'),
    ]) {
      final id = _tmdb(s);
      if (id == null) continue;
      final seasons = s is Map ? s['seasons'] : null;
      if (seasons is! List || seasons.isEmpty) {
        // Falta la serie entera.
        out.addAll([
          for (final r in sent)
            if (r.kind == TraktKind.episode && r.tmdb == id) r.key,
        ]);
        continue;
      }
      for (final se in seasons.whereType<Map>()) {
        final number = _int(se['number']);
        final eps = se['episodes'];
        final all = eps is! List || eps.isEmpty;
        final numbers = all
            ? const <int?>{}
            : {for (final e in eps.whereType<Map>()) _int(e['number'])};
        out.addAll([
          for (final r in sent)
            if (r.kind == TraktKind.episode &&
                r.tmdb == id &&
                r.season == number &&
                (all || numbers.contains(r.number)))
              r.key,
        ]);
      }
    }
    return out;
  }

  Future<TraktHistoryResult> addHistory(
    List<(TraktRef, DateTime)> items,
  ) async {
    final j = _decode(
      await _send('POST', '/sync/history', body: batchBody(items)),
    );
    final added = j is Map && j['added'] is Map ? j['added'] as Map : const {};
    return TraktHistoryResult(
      (_int(added['movies']) ?? 0) + (_int(added['episodes']) ?? 0),
      _notFound(j, items.map((e) => e.$1)),
    );
  }

  /// Quita TODAS las reproducciones de esos títulos (acción explícita).
  Future<void> removeHistory(List<TraktRef> refs) => _send(
        'POST',
        '/sync/history/remove',
        body: batchBody([for (final r in refs) (r, null)]),
      );

  /// Quita reproducciones concretas: es lo que usa «Deshacer», para no tocar
  /// las que el usuario ya tenía del mismo título.
  Future<void> removeHistoryIds(List<int> ids) =>
      _send('POST', '/sync/history/remove', body: {'ids': ids});

  Future<void> changeWatchlist(
    List<TraktTitle> items, {
    required bool add,
  }) =>
      _send('POST', add ? '/sync/watchlist' : '/sync/watchlist/remove', body: {
        for (final show in const [false, true])
          if (items.any((t) => t.isShow == show))
            show ? 'shows' : 'movies': [
              for (final t in items)
                if (t.isShow == show)
                  {
                    'ids': {'tmdb': t.tmdb},
                  },
            ],
      });
}
