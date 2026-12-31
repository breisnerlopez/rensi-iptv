// Trakt simulado, con el contrato publicado en github.com/trakt/trakt-api.
//
//   dart run scripts/fake_panel/trakt_server.dart [--port 8798] [--token-ttl 60]
//
// En la app QA: `qa_base_trakt` = http://127.0.0.1:8798 (TV/emulador con
// `adb reverse tcp:8798 tcp:8798`) o http://10.0.2.2:8798 (emulador).
//
// Los tests usan la misma clase en memoria, sin sockets (`handle`).
//
// Órdenes de prueba (sin autenticación, solo en el simulado):
//   GET  /__qa/state                 todo lo que «Trakt» sabe, en JSON
//   POST /__qa/approve               aprueba el último código de dispositivo
//   POST /__qa/deny                  lo rechaza
//   POST /__qa/watch {tmdb,season?,number?,at?}      marca visto en el servidor
//   POST /__qa/playback {tmdb,season?,number?,progress,at?}   deja una posición
//   POST /__qa/fail {status,times,retryAfter?}  las próximas peticiones fallan
//   POST /__qa/app {unapproved?,production?}    app sin aprobar (403) o Production
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

class FakeResponse {
  FakeResponse(this.status, [this.body, this.headers = const {}]);
  final int status;
  final Object? body;
  final Map<String, String> headers;
  String get text => body == null ? '' : jsonEncode(body);
}

class FakePlay {
  FakePlay(this.id, this.tmdb, this.season, this.number, this.at, this.via);
  final int id;
  final int tmdb;
  final int? season;
  final int? number;
  final DateTime at;

  /// `scrobble` o `watch`.
  final String via;
  String get key => season == null ? 'm:$tmdb' : 'e:$tmdb:$season:$number';
}

class FakeTrakt {
  FakeTrakt({DateTime Function()? now, this.tokenTtl = 604800})
      : now = now ?? DateTime.now;

  DateTime Function() now;
  int tokenTtl;
  int pageSize = 250;

  // Cuenta.
  String username = 'cuenta-demo';
  final Map<String, ({String title, int year, int runtime})> movies = {
    '603': (title: 'The Matrix', year: 1999, runtime: 136),
    '13': (title: 'Forrest Gump', year: 1994, runtime: 142),
    '278': (title: 'The Shawshank Redemption', year: 1994, runtime: 142),
  };
  final Map<String, ({String title, int year, int runtime})> shows = {
    '1399': (title: 'Game of Thrones', year: 2011, runtime: 60),
    '70523': (title: 'Dark', year: 2017, runtime: 50),
  };
  final List<FakePlay> plays = [];

  /// Clave → (progreso, fecha, id).
  final Map<String, (double, DateTime, int)> playback = {};
  final List<(String, int)> watchlist = []; // ('movie'|'show', tmdb)
  final Map<String, Object?> watchingNow = {};

  // OAuth.
  String? deviceCode;
  String userCode = 'ABCD1234';
  String deviceState = 'pending'; // pending, approved, denied, expired
  int deviceExpires = 600;
  int deviceInterval = 5;

  /// Simula una app a la que Trakt niega el canje del código de dispositivo.
  bool rejectDeviceExchange = false;

  /// Las apps Production no admiten la redirección «fuera de banda».
  bool production = false;
  static const oob = 'urn:ietf:wg:oauth:2.0:oob';
  String validAuthCode = 'PIN12345';

  /// Lo pedido en la última autorización: el canje debe cuadrar con ello.
  String? _challenge, _redirect;
  DateTime? _lastPoll;
  String? access;
  String? refresh;
  DateTime? accessExpires;
  int refreshes = 0;
  bool revoked = false;

  // Lo que la documentación no aclara, para probar las dos posibilidades.

  /// ¿Guarda una pausa entre el 80 y el 95 %?
  bool keepsHighPauses = true;

  /// Cuánto antes de recibirlo fecha un `stop` (cero = al recibirlo).
  Duration stopBackdate = Duration.zero;

  /// ¿Descarta un visto repetido del mismo título y minuto?
  bool dedupesHistory = false;

  /// Cuánto rechaza (409) volver a registrar lo mismo; va en `expires_at`.
  Duration rescrobbleWait = const Duration(minutes: 60);

  /// Límites de ritmo reales: 1 escritura/s, 500 lecturas/5 min y el intervalo
  /// de sondeo.
  bool enforceRates = true;
  DateTime? _lastWrite;
  final List<DateTime> _reads = [];

  /// App sin aprobar por Trakt: 403 a todo lo que lleve cuenta.
  bool unapproved = false;

  // Fallos programados.
  int failTimes = 0;
  int failStatus = 500;
  String? failRetryAfter;

  /// Procesa la petición pero responde con error: lo que ve la app cuando se
  /// corta la red justo después de enviar.
  bool failAfterProcessing = false;
  bool watchlistFull = false;

  final List<String> log = [];
  int _ids = 1000;
  int _activity = 0;
  final Map<String, String> _acts = {};

  void _touch(String what) => _acts[what] = DateTime.utc(2026)
      .add(Duration(minutes: ++_activity))
      .toIso8601String();

  static DateTime _minute(DateTime d) {
    final u = d.toUtc();
    return DateTime.utc(u.year, u.month, u.day, u.hour, u.minute);
  }

  FakePlay addPlay(
    int tmdb, {
    int? season,
    int? number,
    DateTime? at,
    String via = 'watch',
  }) {
    final p =
        FakePlay(_ids++, tmdb, season, number, _minute(at ?? now()), via);
    plays.add(p);
    _touch(season == null ? 'movies.watched_at' : 'episodes.watched_at');
    return p;
  }

  void setPlayback(
    int tmdb,
    double progress, {
    int? season,
    int? number,
    DateTime? at,
  }) {
    final key = season == null ? 'm:$tmdb' : 'e:$tmdb:$season:$number';
    playback[key] = (progress, (at ?? now()).toUtc(), _ids++);
    _touch(season == null ? 'movies.paused_at' : 'episodes.paused_at');
  }

  void addWish(String type, int tmdb) {
    if (watchlist.contains((type, tmdb))) return;
    watchlist.add((type, tmdb));
    _touch('watchlist.updated_at');
  }

  void removeWish(String type, int tmdb) {
    watchlist.remove((type, tmdb));
    _touch('watchlist.updated_at');
  }

  // ── Peticiones ────────────────────────────────────────────────────────────

  FakeResponse handle(
    String method,
    Uri uri,
    Map<String, String> headers,
    String bodyText,
  ) {
    final r = _handle(method, uri, headers, bodyText);
    return FakeResponse(
      r.status,
      r.body,
      {'date': HttpDate.format(now()), ...r.headers},
    );
  }

  FakeResponse _handle(
    String method,
    Uri uri,
    Map<String, String> headers,
    String bodyText,
  ) {
    final path = uri.path;
    log.add('$method $path');
    Map<String, dynamic> body = const {};
    if (bodyText.isNotEmpty) {
      final j = jsonDecode(bodyText);
      if (j is Map<String, dynamic>) body = j;
    }
    if (path.startsWith('/__qa/')) return _qa(path.substring(6), body);
    if (failTimes > 0) {
      failTimes--;
      if (failAfterProcessing) _route(method, uri, headers, body);
      return FakeResponse(failStatus, null, {
        if (failRetryAfter != null) 'retry-after': failRetryAfter!,
      });
    }
    return _route(method, uri, headers, body);
  }

  FakeResponse _route(
    String method,
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic> body,
  ) {
    final path = uri.path;
    if (path == '/oauth/authorize') return _authorize(uri);
    if (path == '/signin') return FakeResponse(200);
    if (path.startsWith('/oauth/')) return _oauth(path, body);

    final h = {
      for (final e in headers.entries) e.key.toLowerCase(): e.value,
    };
    if ((h['trakt-api-key'] ?? '').isEmpty || h['trakt-api-version'] != '2') {
      return FakeResponse(403);
    }
    final parts = uri.pathSegments;
    if (parts.first == 'search') return _search(parts, uri.queryParameters);
    if (parts.first == 'shows' && parts.length == 6) {
      final id = int.parse(parts[1]) - 1000000;
      if (unknown.contains(id)) return FakeResponse(404);
      final s = int.parse(parts[3]), n = int.parse(parts[5]);
      return FakeResponse(200, {
        'season': s,
        'number': n,
        'ids': {'trakt': id * 10000 + s * 100 + n},
      });
    }

    final expires = accessExpires;
    if (access == null ||
        h['authorization'] != 'Bearer $access' ||
        expires == null ||
        !now().isBefore(expires)) {
      return FakeResponse(401);
    }
    if (unapproved) return FakeResponse(403);
    if (enforceRates) {
      final wait = _overRate(method);
      if (wait != null) {
        return FakeResponse(429, null, {'retry-after': '$wait'});
      }
    }
    switch ('$method $path') {
      case 'GET /users/settings':
        return FakeResponse(200, {
          'user': {'username': username, 'vip': false},
          'limits': {
            'watchlist': {'item_count': 100},
          },
        });
      case 'GET /sync/last_activities':
        String at(String k) => _acts[k] ?? '2020-01-01T00:00:00.000Z';
        return FakeResponse(200, {
          'movies': {
            'watched_at': at('movies.watched_at'),
            'paused_at': at('movies.paused_at'),
          },
          'episodes': {
            'watched_at': at('episodes.watched_at'),
            'paused_at': at('episodes.paused_at'),
          },
          'watchlist': {'updated_at': at('watchlist.updated_at')},
        });
      case 'GET /sync/watched/movies':
        final last = <int, FakePlay>{};
        for (final p in plays.where((p) => p.season == null)) {
          final o = last[p.tmdb];
          if (o == null || p.at.isAfter(o.at)) last[p.tmdb] = p;
        }
        return _page(uri, [
          for (final p in last.values)
            {
              'plays': plays.where((o) => o.key == p.key).length,
              'last_watched_at': p.at.toIso8601String(),
              'movie': _movie(p.tmdb),
            },
        ]);
      case 'GET /sync/watched/shows':
        final byShow = <int, Map<int, Map<int, DateTime>>>{};
        for (final p in plays.where((p) => p.season != null)) {
          final eps = (byShow[p.tmdb] ??= {})[p.season!] ??= {};
          final o = eps[p.number!];
          if (o == null || p.at.isAfter(o)) eps[p.number!] = p.at;
        }
        // Sin `extended=progress`, Trakt ya no manda las temporadas.
        final progress = uri.queryParameters['extended'] == 'progress';
        return _page(uri, [
          for (final s in byShow.entries)
            {
              'plays': 1,
              'show': _show(s.key),
              if (progress)
                'seasons': [
                  for (final se in s.value.entries)
                    {
                      'number': se.key,
                      'episodes': [
                        for (final e in se.value.entries)
                          {
                            'number': e.key,
                            'plays': plays
                                .where((o) =>
                                    o.key == 'e:${s.key}:${se.key}:${e.key}')
                                .length,
                            'last_watched_at': e.value.toIso8601String(),
                          },
                      ],
                    },
                ],
            },
        ]);
      case 'GET /sync/playback':
        return _page(uri, [
          for (final e in playback.entries)
            {
              'id': e.value.$3,
              'progress': e.value.$1,
              'paused_at': e.value.$2.toIso8601String(),
              ..._media(e.key),
            },
        ]);
      case 'GET /sync/history':
        final from = DateTime.parse(uri.queryParameters['start_at']!);
        final to = DateTime.parse(uri.queryParameters['end_at']!);
        return _page(uri, [
          for (final p in plays)
            if (!p.at.isBefore(from) && !p.at.isAfter(to))
              {
                'id': p.id,
                'watched_at': p.at.toIso8601String(),
                'action': p.via,
                ..._media(p.key),
              },
        ]);
      case 'GET /sync/watchlist/movies/added/desc':
        return _page(uri, [
          for (final w in watchlist.reversed)
            if (w.$1 == 'movie') {'type': 'movie', 'movie': _movie(w.$2)},
        ]);
      case 'GET /sync/watchlist/shows/added/desc':
        return _page(uri, [
          for (final w in watchlist.reversed)
            if (w.$1 == 'show') {'type': 'show', 'show': _show(w.$2)},
        ]);
      case 'POST /scrobble/start':
      case 'POST /scrobble/pause':
      case 'POST /scrobble/stop':
        return _scrobble(parts.last, body);
      case 'POST /sync/history':
        return _addHistory(body);
      case 'POST /sync/history/remove':
        return _removeHistory(body);
      case 'POST /sync/watchlist':
        if (watchlistFull) return FakeResponse(420);
        for (final (type, id) in _wishes(body)) {
          addWish(type, id);
        }
        return FakeResponse(201, {'added': {}});
      case 'POST /sync/watchlist/remove':
        for (final (type, id) in _wishes(body)) {
          removeWish(type, id);
        }
        return FakeResponse(200, {'deleted': {}});
    }
    return FakeResponse(404);
  }

  /// Segundos que faltan si se superó el ritmo admitido, o null.
  int? _overRate(String method) {
    final t = now();
    if (method != 'GET') {
      final last = _lastWrite;
      if (last != null && t.difference(last) < const Duration(seconds: 1)) {
        return 1;
      }
      _lastWrite = t;
      return null;
    }
    const window = Duration(minutes: 5);
    _reads.removeWhere((r) => t.difference(r) >= window);
    if (_reads.length >= 500) return (window - t.difference(_reads.first)).inSeconds + 1;
    _reads.add(t);
    return null;
  }

  /// Lo que hace la web al autorizar: exige PKCE S256 y una redirección
  /// registrada; si no, redirige a su página de error.
  FakeResponse _authorize(Uri uri) {
    final q = uri.queryParameters;
    String? error;
    if (q['redirect_uri'] != oob || production) {
      error = 'invalid_redirect';
    } else if (q['response_type'] != 'code' ||
        q['code_challenge_method'] != 'S256' ||
        !RegExp(r'^[\w-]{43}$').hasMatch(q['code_challenge'] ?? '')) {
      error = 'invalid_request';
    }
    if (error != null) {
      return FakeResponse(
          302, null, {'location': '/api/auth/error?error=$error'});
    }
    _challenge = q['code_challenge'];
    _redirect = q['redirect_uri'];
    return FakeResponse(302, null, {'location': '/signin?response_type=code'});
  }

  FakeResponse _page(Uri uri, List<Object?> all) {
    final page = int.parse(uri.queryParameters['page'] ?? '1');
    final asked = int.parse(uri.queryParameters['limit'] ?? '100');
    final limit = asked > pageSize ? pageSize : asked;
    return FakeResponse(200, all.skip((page - 1) * limit).take(limit).toList());
  }

  Map<String, Object?> _movie(int id) => {
        'title': movies['$id']?.title ?? 'Película $id',
        'year': movies['$id']?.year ?? 2000,
        'runtime': movies['$id']?.runtime ?? 100,
        'ids': {'trakt': id + 1000000, 'tmdb': id},
      };
  Map<String, Object?> _show(int id) => {
        'title': shows['$id']?.title ?? 'Serie $id',
        'year': shows['$id']?.year ?? 2000,
        'runtime': shows['$id']?.runtime ?? 45,
        'ids': {'trakt': id + 1000000, 'tmdb': id},
      };
  Map<String, Object?> _media(String key) {
    final p = key.split(':').skip(1).map(int.parse).toList();
    return p.length == 1
        ? {'type': 'movie', 'movie': _movie(p[0])}
        : {
            'type': 'episode',
            'show': _show(p[0]),
            'episode': {
              'season': p[1],
              'number': p[2],
              'runtime': shows['${p[0]}']?.runtime ?? 45,
            },
          };
  }

  FakeResponse _search(List<String> parts, Map<String, String> q) {
    if (parts[1] == 'tmdb') {
      final id = int.parse(parts[2]);
      final type = q['type'];
      return FakeResponse(200, [
        if (!unknown.contains(id))
          {'type': type, type!: type == 'show' ? _show(id) : _movie(id)},
      ]);
    }
    final show = parts[1] == 'show';
    final text = (q['query'] ?? '').toLowerCase();
    return FakeResponse(200, [
      for (final e in (show ? shows : movies).entries)
        if (e.value.title.toLowerCase().contains(text) ||
            text.contains(e.value.title.toLowerCase()))
          {
            'type': parts[1],
            parts[1]: show ? _show(int.parse(e.key)) : _movie(int.parse(e.key)),
          },
    ]);
  }

  FakeResponse _oauth(String path, Map<String, dynamic> b) {
    switch (path) {
      case '/oauth/device/code':
        deviceCode = 'device-${_ids++}';
        deviceState = 'pending';
        _lastPoll = null;
        return FakeResponse(200, {
          'device_code': deviceCode,
          'user_code': userCode,
          'verification_url': 'https://auth.trakt.tv/activate',
          'expires_in': deviceExpires,
          'interval': deviceInterval,
        });
      case '/oauth/device/token':
        if (b['code'] != deviceCode) return FakeResponse(404);
        final last = _lastPoll;
        _lastPoll = now();
        if (enforceRates &&
            last != null &&
            now().difference(last).inSeconds < deviceInterval) {
          return FakeResponse(429);
        }
        switch (deviceState) {
          case 'approved':
            if (rejectDeviceExchange) {
              return FakeResponse(401, {'error': 'invalid_client'});
            }
            deviceCode = null;
            return _issue();
          case 'denied':
            return FakeResponse(418);
          case 'expired':
            return FakeResponse(410);
        }
        return FakeResponse(400);
      case '/oauth/token':
        if (b['grant_type'] == 'refresh_token') {
          // De un solo uso, como el real.
          if (b['refresh_token'] != refresh) {
            return FakeResponse(400, {
              'error': 'invalid_grant',
              'error_description': 'session not found',
            });
          }
          refreshes++;
          return _issue();
        }
        final proof = base64Url
            .encode(sha256.convert(ascii.encode('${b['code_verifier']}')).bytes)
            .replaceAll('=', '');
        if (b['code'] != validAuthCode ||
            _challenge == null ||
            proof != _challenge ||
            b['redirect_uri'] != _redirect) {
          return FakeResponse(400, {
            'error': 'invalid_grant',
            'error_description': 'invalid code',
          });
        }
        _challenge = null; // el código es de un solo uso
        return _issue();
      case '/oauth/revoke':
        revoked = b['token'] == access;
        access = refresh = null;
        return FakeResponse(200, {});
    }
    return FakeResponse(404);
  }

  FakeResponse _issue() {
    final n = _ids++;
    access = 'access-$n';
    refresh = 'refresh-$n';
    accessExpires = now().add(Duration(seconds: tokenTtl));
    revoked = false;
    return FakeResponse(200, {
      'access_token': access,
      'token_type': 'bearer',
      'expires_in': tokenTtl,
      'refresh_token': refresh,
      'scope': 'public',
      'created_at': now().millisecondsSinceEpoch ~/ 1000,
    });
  }

  static int? _id(Object? m) {
    final ids = m is Map ? m['ids'] : null;
    return ids is Map && ids['tmdb'] is int ? ids['tmdb'] as int : null;
  }

  FakeResponse _scrobble(String action, Map<String, dynamic> b) {
    final progress = (b['progress'] as num).toDouble();
    if (progress < 1 && action != 'start') return FakeResponse(422);
    final String key;
    if (b['movie'] != null) {
      final m = b['movie'] as Map;
      final id = _id(m);
      if (id == null || m['title'] is! String || m['year'] is! int) {
        return FakeResponse(400);
      }
      if (unknown.contains(id)) return FakeResponse(404);
      key = 'm:$id';
    } else {
      // El contrato solo identifica el episodio por sus propios ids.
      final e = b['episode'];
      final ids = e is Map ? e['ids'] : null;
      final id = ids is Map ? ids['trakt'] : null;
      if (id is! int) return FakeResponse(400);
      key = 'e:${id ~/ 10000}:${id ~/ 100 % 100}:${id % 100}';
    }
    final parts = key.split(':').skip(1).map(int.parse).toList();
    final season = parts.length > 1 ? parts[1] : null;
    final number = parts.length > 1 ? parts[2] : null;
    var id = 0;
    var result = action;
    if (action == 'start') {
      playback.remove(key);
      watchingNow['key'] = key;
    } else {
      watchingNow.clear();
      if (action == 'stop' && progress >= 80) {
        final last = _scrobbled[key];
        if (last != null && now().difference(last) < rescrobbleWait) {
          return FakeResponse(409, {
            'watched_at': last.toUtc().toIso8601String(),
            'expires_at': last.add(rescrobbleWait).toUtc().toIso8601String(),
          });
        }
        _scrobbled[key] = now();
        id = addPlay(
          parts[0],
          season: season,
          number: number,
          at: now().subtract(stopBackdate),
          via: 'scrobble',
        ).id;
        playback.remove(key);
        result = 'scrobble';
      } else {
        if (progress < 80 || keepsHighPauses) {
          setPlayback(parts[0], progress, season: season, number: number);
        }
        result = 'pause';
      }
    }
    return FakeResponse(201, {
      'id': id,
      'action': result,
      'progress': progress,
    });
  }

  final Map<String, DateTime> _scrobbled = {};

  /// Títulos que el simulado dice no conocer.
  final Set<int> unknown = {};

  /// Episodios desconocidos de una serie que sí existe: `e:1399:1:9`.
  final Set<String> unknownEpisodes = {};

  /// Títulos por los que Trakt rechaza el lote entero (422).
  final Set<int> poison = {};

  Iterable<(int, int?, int?, String?)> _items(Map<String, dynamic> b) sync* {
    for (final m in (b['movies'] as List? ?? const [])) {
      yield (_id(m)!, null, null, (m as Map)['watched_at'] as String?);
    }
    for (final s in (b['shows'] as List? ?? const [])) {
      for (final se in ((s as Map)['seasons'] as List? ?? const [])) {
        for (final e in ((se as Map)['episodes'] as List? ?? const [])) {
          yield (
            _id(s)!,
            se['number'] as int,
            (e as Map)['number'] as int,
            e['watched_at'] as String?,
          );
        }
      }
    }
  }

  FakeResponse _addHistory(Map<String, dynamic> b) {
    var movies = 0, episodes = 0;
    final missing = <Object?>[], missingEpisodes = <Object?>[];
    if (_items(b).any((i) => poison.contains(i.$1))) return FakeResponse(422);
    for (final (id, s, n, at) in _items(b)) {
      if (unknown.contains(id)) {
        if (s == null) {
          missing.add({
            'ids': {'tmdb': id},
          });
        }
        continue;
      }
      // La serie, con ese episodio solo, y en la lista `episodes`.
      if (unknownEpisodes.contains('e:$id:$s:$n')) {
        missingEpisodes.add({
          'ids': {'tmdb': id},
          'seasons': [
            {
              'number': s,
              'episodes': [
                {'number': n},
              ],
            },
          ],
        });
        continue;
      }
      final when = at == null ? now() : DateTime.parse(at);
      final repeated = plays.any((p) =>
          p.tmdb == id &&
          p.season == s &&
          p.number == n &&
          p.at == _minute(when));
      if (dedupesHistory && repeated) continue;
      addPlay(id, season: s, number: n, at: when);
      s == null ? movies++ : episodes++;
    }
    return FakeResponse(200, {
      'added': {'movies': movies, 'episodes': episodes},
      'not_found': {
        'movies': missing,
        'shows': [
          for (final s in (b['shows'] as List? ?? const []))
            if (unknown.contains(_id(s)))
              {'ids': (s as Map)['ids']},
        ],
        'seasons': <Object?>[],
        'episodes': missingEpisodes,
      },
    });
  }

  FakeResponse _removeHistory(Map<String, dynamic> b) {
    final before = plays.length;
    final ids = (b['ids'] as List? ?? const []).toSet();
    plays.removeWhere((p) => ids.contains(p.id));
    for (final (id, s, n, _) in _items(b)) {
      plays.removeWhere(
          (p) => p.tmdb == id && p.season == s && p.number == n);
    }
    _touch('movies.watched_at');
    _touch('episodes.watched_at');
    return FakeResponse(200, {
      'deleted': {'movies': before - plays.length, 'episodes': 0},
    });
  }

  Iterable<(String, int)> _wishes(Map<String, dynamic> b) sync* {
    for (final m in (b['movies'] as List? ?? const [])) {
      yield ('movie', _id(m)!);
    }
    for (final m in (b['shows'] as List? ?? const [])) {
      yield ('show', _id(m)!);
    }
  }

  FakeResponse _qa(String cmd, Map<String, dynamic> b) {
    final at = b['at'] is String ? DateTime.parse(b['at'] as String) : null;
    switch (cmd) {
      case 'approve':
        deviceState = 'approved';
      case 'deny':
        deviceState = 'denied';
      case 'watch':
        addPlay(b['tmdb'] as int,
            season: b['season'] as int?, number: b['number'] as int?, at: at);
      case 'playback':
        setPlayback(b['tmdb'] as int, (b['progress'] as num).toDouble(),
            season: b['season'] as int?, number: b['number'] as int?, at: at);
      case 'fail':
        failStatus = b['status'] as int? ?? 500;
        failTimes = b['times'] as int? ?? 1;
        failRetryAfter = b['retryAfter']?.toString();
      case 'app': // {unapproved?, production?}
        unapproved = b['unapproved'] == true;
        production = b['production'] == true;
    }
    return FakeResponse(200, {
      'device': deviceState,
      'connected': access != null,
      'refreshes': refreshes,
      'watching': watchingNow['key'],
      'plays': [
        for (final p in plays)
          {'key': p.key, 'at': p.at.toIso8601String(), 'via': p.via},
      ],
      'playback': {
        for (final e in playback.entries) e.key: e.value.$1,
      },
      'watchlist': [for (final w in watchlist) '${w.$1}:${w.$2}'],
    });
  }
}

Future<void> main(List<String> args) async {
  int option(String name, int fallback) {
    final i = args.indexOf(name);
    return i < 0 ? fallback : int.parse(args[i + 1]);
  }

  final trakt = FakeTrakt(tokenTtl: option('--token-ttl', 604800));
  final server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    option('--port', 8798),
  );
  stdout.writeln('Trakt simulado en http://127.0.0.1:${server.port}');
  await for (final req in server) {
    final text = await utf8.decoder.bind(req).join();
    final headers = <String, String>{};
    req.headers.forEach((k, v) => headers[k] = v.join(','));
    FakeResponse r;
    try {
      r = trakt.handle(req.method, req.uri, headers, text);
    } catch (e) {
      r = FakeResponse(400, {'error': '$e'});
    }
    stdout.writeln('${req.method} ${req.uri.path} → ${r.status}');
    req.response.statusCode = r.status;
    r.headers.forEach(req.response.headers.set);
    req.response.headers.contentType = ContentType.json;
    req.response.write(r.text);
    await req.response.close();
  }
}
