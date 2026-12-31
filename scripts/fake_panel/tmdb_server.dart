// TMDb simulado: los mismos títulos inventados que `scripts/fake_panel.py` y el
// `seed-db` de la app QA, con recomendados, similares, sagas y series.
//
//   dart run scripts/fake_panel/tmdb_server.dart [--port 8797]
//
// En la app QA: `qa_base_tmdb` = http://10.0.2.2:8797 (emulador) o
// http://127.0.0.1:8797 (con `adb reverse tcp:8797 tcp:8797`). Con esa base no
// hace falta clave: se usa la ficticia `qa`.
//
// - Película n del panel (id 1001 + n)  → TMDb 100000 + n
// - Serie n del panel    (id 5001 + n)  → TMDb 200000 + n
// - Recomendados de n: los 12 siguientes, alternados con títulos que NO están en
//   el panel y uno marcado como adulto (no deben aparecer nunca).
// - Sagas de cinco: n ~/ 5; la quinta parte no está en el panel.
//
// Los tests usan la misma clase en memoria (`handle`). Órdenes de prueba:
//   GET  /__qa/state     peticiones recibidas
//   POST /__qa/fail      {"status":429,"times":1,"retryAfter":30}
import 'dart:convert';
import 'dart:io';

typedef FakeTmdbResponse = ({int status, Object? body, Map<String, String> headers});

class FakeTmdb {
  static const movie0 = 100000, tv0 = 200000, outside0 = 900000;
  static const seasons = 2, episodes = 6; // como el panel

  static const _adjectives = [
    'último', 'oscuro', 'largo', 'extraño', 'eterno', 'frágil', 'secreto', //
    'rojo',
  ];
  static const _nouns = [
    'invierno', 'faro', 'camino', 'reino', 'silencio', 'horizonte', 'espejo', //
    'verano', 'río',
  ];

  static String title(int n) {
    final base = 'El ${_adjectives[n % 8]} ${_nouns[n % 9]}';
    return n < 72 ? base : '$base ${n ~/ 72 + 1}';
  }

  final List<String> log = [];
  int _failStatus = 0, _failTimes = 0;
  int? _retryAfter;

  void fail(int status, {int times = 1, int? retryAfter}) {
    _failStatus = status;
    _failTimes = times;
    _retryAfter = retryAfter;
  }

  Map<String, Object?> _movie(int n) => {
        'id': movie0 + n,
        'title': title(n),
        'original_title': 'Original $n',
        'release_date': '${1980 + n % 45}-06-01',
        'adult': false,
        'vote_average': 7,
      };

  Map<String, Object?> _tv(int n) => {
        'id': tv0 + n,
        'name': 'Serie: ${title(n)}',
        'original_name': 'Original show $n',
        'first_air_date': '${1990 + n % 35}-01-15',
        'adult': false,
        'vote_average': 7,
      };

  Map<String, Object?> _outside(int n, {bool adult = false}) => {
        'id': outside0 + n,
        'title': 'Fuera del catálogo $n',
        'name': 'Fuera del catálogo $n',
        'release_date': '2001-01-01',
        'first_air_date': '2001-01-01',
        'adult': adult,
      };

  Map<String, Object?> _page(List<Object?> results) =>
      {'page': 1, 'results': results, 'total_pages': 1};

  FakeTmdbResponse handle(String method, Uri uri, [String body = '']) {
    FakeTmdbResponse ok(Object? b) => (status: 200, body: b, headers: const {});
    const missing = (
      status: 404,
      body: {'status_code': 34, 'status_message': 'not found'},
      headers: <String, String>{},
    );
    // Como la de verdad, con o sin la versión de la API delante.
    if (uri.pathSegments.firstOrNull == '3') {
      return handle(
          method, uri.replace(pathSegments: uri.pathSegments.skip(1)), body);
    }
    final p = uri.path;
    if (p == '/__qa/state') return ok({'requests': log});
    if (p == '/__qa/fail') {
      final j = jsonDecode(body) as Map;
      fail(j['status'] as int,
          times: j['times'] as int? ?? 1, retryAfter: j['retryAfter'] as int?);
      return ok({});
    }
    log.add(p);
    if (_failTimes > 0) {
      _failTimes--;
      return (
        status: _failStatus,
        body: const {},
        headers: {if (_retryAfter != null) 'retry-after': '$_retryAfter'},
      );
    }
    if ((uri.queryParameters['api_key'] ?? '').isEmpty) {
      return (status: 401, body: const {}, headers: const {});
    }
    final parts = uri.pathSegments;
    if (parts.length == 2 && parts[0] == 'search') {
      final tv = parts[1] == 'tv';
      final q = uri.queryParameters['query']!.toLowerCase();
      final year = int.tryParse(uri.queryParameters[
              tv ? 'first_air_date_year' : 'year'] ??
          '');
      return ok(_page([
        for (var n = 0; n < 5000; n++)
          if ((tv ? 'Serie: ${title(n)}' : title(n)).toLowerCase() == q)
            if (year == null || year == (tv ? 1990 + n % 35 : 1980 + n % 45))
              tv ? _tv(n) : _movie(n),
      ]));
    }
    final id = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (id == null) return missing;
    if (parts[0] == 'collection') {
      if (id >= 10000) return missing;
      return ok({
        'id': id,
        'name': 'Saga $id',
        'parts': [
          for (var n = id * 5 + 3; n >= id * 5; n--) _movie(n),
          _outside(id),
        ],
      });
    }
    final tv = parts[0] == 'tv';
    final n = id - (tv ? tv0 : movie0);
    if (n < 0 || n >= 50000 || (!tv && parts[0] != 'movie')) return missing;
    final make = tv ? _tv : _movie;
    return ok({
      ...make(n),
      if (!tv) 'belongs_to_collection': {'id': n ~/ 5, 'name': 'Saga ${n ~/ 5}'},
      if (tv)
        'last_episode_to_air': {
          'season_number': seasons,
          'episode_number': episodes,
          'air_date': '2020-01-01',
        },
      'recommendations': _page([
        for (var i = 1; i <= 12; i++) ...[make(n + i), _outside(n * 100 + i)],
        _outside(n * 100 + 99, adult: true),
      ]),
      'similar': _page([for (var i = 10; i <= 16; i++) make(n + i)]),
    });
  }
}

Future<void> main(List<String> args) async {
  final i = args.indexOf('--port');
  final tmdb = FakeTmdb();
  final server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    i < 0 ? 8797 : int.parse(args[i + 1]),
  );
  stdout.writeln('TMDb simulado en http://127.0.0.1:${server.port}');
  await for (final req in server) {
    final body = await utf8.decoder.bind(req).join();
    FakeTmdbResponse r;
    try {
      r = tmdb.handle(req.method, req.uri, body);
    } catch (e) {
      r = (status: 400, body: {'error': '$e'}, headers: const {});
    }
    // Sin la consulta: con una clave real de por medio, la llevaría.
    stdout.writeln('${req.method} ${req.uri.path} → ${r.status}');
    req.response.statusCode = r.status;
    r.headers.forEach(req.response.headers.set);
    req.response.headers.contentType =
        ContentType('application', 'json', charset: 'utf-8');
    req.response.write(jsonEncode(r.body));
    await req.response.close();
  }
}
