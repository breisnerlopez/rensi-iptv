import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/widgets/tmdb_lookup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../scripts/fake_panel/tmdb_server.dart';
import 'discovery_harness.dart';

http.Client http_(FakeTmdb server, bool Function() offline) =>
    MockClient((r) async {
      if (offline()) throw http.ClientException('sin red');
      final x = server.handle(r.method, r.url, r.body);
      return http.Response.bytes(utf8.encode(jsonEncode(x.body)), x.status,
          headers: x.headers);
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const es = Locale('es');
  late Discovery d;
  late FakeTmdb server;
  var offline = false;
  String? key = 'clave';

  DiscoveryTmdb client(Discovery d) => DiscoveryTmdb(
        storage: d.disk,
        credential: () async => key,
        now: () => d.now,
        delay: (_) async {},
        client: http_(server, () => offline),
      );

  Discovery make(List<Playlist> playlists) => Discovery(
      playlists: playlists,
      tmdb: client,
      // La de verdad, contra el simulado.
      matchTitle: (title, {year, required series, required locale}) async =>
          (await resolveTmdbDetail(
            title: title,
            year: year,
            mediaType: series ? TmdbMediaType.tv : TmdbMediaType.movie,
            locale: locale,
            service: TmdbService(client: http_(server, () => offline)),
          ))
              ?.id,
    );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    server = FakeTmdb();
    offline = false;
    key = 'clave';
    d = make([xtream('p1'), xtream('p2')]);
    TmdbCredentialsService.debugDefaultOverride = 'clave';
  });
  tearDown(() {
    TmdbCredentialsService.debugDefaultOverride = null;
    return d.close();
  });

  /// Película n del panel simulado, con el nombre que le pone un proveedor.
  Future<void> movie(int n, {String p = 'p1', String? name, int? tmdb,
          String category = 'v1'}) =>
      d.movie('m$n', name ?? '${FakeTmdb.title(n)} (${1980 + n % 45}) 1080p',
          p: p, tmdb: tmdb, category: category);

  Future<RelatedTitles> related(int n, {bool series = false}) =>
      d.service.relatedTo(
        playlistId: 'p1',
        id: series ? 's$n' : 'm$n',
        series: series,
        locale: es,
      );
  List<String> ids(Iterable<dynamic> l) => [for (final e in l) e.id as String];

  group('similares y saga', () {
    test('solo lo que está en las fuentes, en el orden de TMDb', () async {
      for (final n in [10, 11, 17, 15, 40]) {
        await movie(n);
      }
      final r = await related(10);
      // 11 es de la saga (10–14); 40 no se parece.
      expect(ids(r.similar), ['m15', 'm17']);
      expect(ids(r.saga), ['m11']);
      expect(r.sagaName, 'Saga 2');
      expect(r.sagaTotal, 5);
    });

    test('casa por id aunque el título esté traducido', () async {
      await movie(10);
      await movie(16, name: 'Un título sin relación', tmdb: 100016);
      expect(ids((await related(10)).similar), ['m16']);
    });

    test('mismo título con otro id de TMDb: es otra película', () async {
      await movie(10);
      await movie(16, tmdb: 777);
      expect((await related(10)).similar, isEmpty);
    });

    test('mismo título y otro año: no', () async {
      await movie(10);
      await movie(16, name: '${FakeTmdb.title(16)} (1955)');
      expect((await related(10)).similar, isEmpty);
    });

    test('en varias fuentes, una vez, la de la lista activa', () async {
      await movie(10);
      await movie(16, p: 'p2');
      await movie(17, p: 'p2');
      await d.movie('otra', '${FakeTmdb.title(17)} (${1980 + 17})');
      final r = await related(10);
      expect([for (final e in r.similar) e.key], ['p2|m16', 'p1|otra']);
    });

    test('ocultas, bloqueadas y adultos, fuera', () async {
      await d.category('v7', 'Adultos', type: CategoryType.vod);
      await UserPreferences.setHiddenCategories(['v8']);
      await UserPreferences.setLockedCategories(['v9']);
      await ParentalService.instance.setPin('1234');
      ParentalService.instance.relock();
      await movie(10);
      await movie(16, category: 'v7');
      await movie(17, category: 'v8');
      await movie(18, category: 'v9');
      await movie(19);
      expect(ids((await related(10)).similar), ['m19']);
    });

    test('series', () async {
      for (final n in [3, 4, 5]) {
        await d.series('s$n', 'Serie: ${FakeTmdb.title(n)} (${1990 + n})');
      }
      final r = await related(3, series: true);
      expect(ids(r.similar), ['s4', 's5']);
      expect(r.saga, isEmpty);
    });

    test('coincidencia corregida a mano, y «ninguna es correcta»', () async {
      await movie(10);
      await movie(31);
      (await SharedPreferences.getInstance())
          .setString('tmdb.matches', '{"p1|movie|m10": 100030}');
      expect(ids((await related(10)).saga), ['m31']);
      (await SharedPreferences.getInstance())
          .setString('tmdb.matches', '{"p1|movie|m10": 0}');
      expect((await related(10)).isEmpty, isTrue);
    });
  });

  group('peticiones', () {
    test('una por título, y ninguna la segunda vez ni al reabrir la app',
        () async {
      await movie(10, tmdb: 100010);
      await movie(16);
      await related(10);
      expect(server.log, ['/movie/100010', '/collection/2']);
      await related(10);
      d.service.dispose();
      d.service = d.create();
      expect(ids((await related(10)).similar), ['m16']);
      expect(server.log, hasLength(2));
      d.now = d.now.add(const Duration(days: 8));
      await related(10);
      expect(server.log, hasLength(4), reason: 'caduca a la semana');
    });

    test('sin red vale lo caducado; sin nada, vacío y sin insistir', () async {
      await movie(10, tmdb: 100010);
      await movie(16);
      await related(10);
      d.now = d.now.add(const Duration(days: 30));
      offline = true;
      expect(ids((await related(10)).similar), ['m16']);
      final before = d.service.tmdb.requests;
      await related(16);
      expect(d.service.tmdb.requests, before, reason: 'pausa tras el fallo');
    });

    test('429: espera lo que diga Retry-After', () async {
      await movie(10, tmdb: 100010);
      await movie(16);
      server.fail(429, retryAfter: 120);
      expect((await related(10)).similar, isEmpty);
      d.now = d.now.add(const Duration(seconds: 100));
      await related(10);
      expect(server.log, hasLength(1));
      d.now = d.now.add(const Duration(seconds: 30));
      expect((await related(10)).similar, isNotEmpty);
    });

    test('clave rechazada: no se vuelve a usar', () async {
      await movie(10, tmdb: 100010);
      server.fail(401, times: 9);
      await related(10);
      await related(10);
      expect(server.log, hasLength(1));
    });

    test('sin clave no se pide nada', () async {
      key = null;
      await movie(10, tmdb: 100010);
      await movie(16);
      expect((await related(10)).isEmpty, isTrue);
      expect(server.log, isEmpty);
    });
  });

  group('Porque viste…', () {
    Future<void> movie(int n, {String category = 'v1'}) => d.movie(
        'm$n', '${FakeTmdb.title(n)} (${1980 + n % 45}) 1080p',
        tmdb: FakeTmdb.movie0 + n, category: category);

    Future<List<BecauseRow>> rows() async {
      await d.service.loadBecause(es);
      return d.service.because;
    }

    test('propone lo que tiene y no ha visto', () async {
      for (var n = 10; n < 24; n++) {
        await movie(n);
      }
      await d.watchMovie('m10');
      await d.watchMovie('m12', ago: 900, pct: 100);
      await d.watchMovie('m13', ago: 901, pct: 20);
      final r = await rows();
      expect(r.first.seed, FakeTmdb.title(10));
      final got = ids(r.first.items);
      expect(got, isNot(contains('m12')), reason: 'vista');
      expect(got, isNot(contains('m13')), reason: 'empezada');
      expect(got.take(3), ['m11', 'm14', 'm15']);
      // La segunda fila no repite títulos de la primera.
      if (r.length > 1) {
        expect(ids(r[1].items).toSet().intersection(got.toSet()), isEmpty);
      }
    });

    test('con menos de cuatro no hay fila', () async {
      for (final n in [10, 11, 12, 13]) {
        await movie(n);
      }
      await d.watchMovie('m10');
      expect(await rows(), isEmpty);
    });

    test('lo bloqueado no se nombra', () async {
      for (var n = 10; n < 24; n++) {
        await movie(n, category: n == 10 ? 'v9' : 'v1');
      }
      await UserPreferences.setLockedCategories(['v9']);
      await d.watchMovie('m10');
      expect(await rows(), isEmpty);
    });

    test('no repite el trabajo cada vez que se vuelve al Inicio', () async {
      for (var n = 10; n < 24; n++) {
        await movie(n);
      }
      await d.watchMovie('m10');
      await rows();
      final n = server.log.length;
      await rows();
      d.now = d.now.add(const Duration(minutes: 20));
      await rows();
      expect(server.log, hasLength(n), reason: 'todo estaba guardado');
    });

    test('sin id, busca el título una vez y lo recuerda', () async {
      for (var n = 10; n < 24; n++) {
        await d.movie('m$n', '${FakeTmdb.title(n)} (${1980 + n}) 1080p');
      }
      await d.watchMovie('m10');
      Iterable<String> searches() =>
          server.log.where((p) => p.contains('/search'));
      expect((await rows()).single.seed, FakeTmdb.title(10));
      expect(searches(), hasLength(1));
      d.service.dispose();
      d.service = d.create(); // también tras reabrir la app
      expect(await rows(), hasLength(1));
      expect(searches(), hasLength(1));
    });

    test('M3U, sin abrir ninguna ficha', () async {
      await d.close();
      d = make([m3u('m')]);
      await d.loadM3uMovies('m', [
        for (var n = 10; n < 24; n++) '${FakeTmdb.title(n)} (${1980 + n})',
      ]);
      await d.watchMovie('v0', p: 'm');
      expect((await rows()).single.seed, FakeTmdb.title(10));
    });

    test('lo que no se encuentra: seis por tanda y no se repite', () async {
      for (var n = 0; n < 12; n++) {
        await d.movie('x$n', 'Inventada numero$n (2001)');
        await d.watchMovie('x$n', ago: n + 1);
      }
      var asked = 0;
      final s = d.create(
          matchTitle: (_, {year, required series, required locale}) async {
        asked++;
        return null;
      });
      addTearDown(s.dispose);
      await s.loadBecause(es);
      expect(asked, 6);
      d.now = d.now.add(const Duration(hours: 1));
      await s.loadBecause(es);
      expect(asked, 10, reason: 'solo las cuatro que faltaban de las diez');
      d.now = d.now.add(const Duration(hours: 1));
      await s.loadBecause(es);
      expect(asked, 10);
    });

    test('a partir de una serie', () async {
      for (var n = 3; n < 12; n++) {
        await d.series('s$n', 'Serie: ${FakeTmdb.title(n)} (${1990 + n})',
            tmdb: FakeTmdb.tv0 + n, seasons: {if (n == 3) 1: [1, 2]});
      }
      await d.watch('s3', 1, 1);
      final r = (await rows()).single;
      expect(r.id, 's:200003');
      expect(ids(r.items).first, 's4');
    });
  });

  test('serie sin episodios: TMDb dice si está terminada', () async {
    // El simulado emitió hasta el 2x6.
    await d.series('s3', 'Una', tmdb: 200003);
    await d.series('s4', 'Dos', tmdb: 200004);
    await d.watch('s3', 2, 6, title: 'T2 E6');
    await d.watch('s4', 2, 5, title: 'T2 E5', ago: 24 * 90);
    await d.service.refresh();
    expect(d.service.upNext.map((i) => i.title), isEmpty,
        reason: 'terminada una; la otra, vieja y sin consultar');
    await d.watch('s4', 2, 5, title: 'T2 E5', ago: 24 * 10);
    await d.service.refresh();
    expect(d.service.upNext.map((i) => i.title), ['Dos']);
  });

  test('compilación QA: base simulada por preferencia y clave ficticia, '
      'con sockets de verdad', () async {
    final http_ = await HttpOverrides.runWithHttpOverrides(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0), _RealHttp());
    http_.listen((req) async {
      final r = server.handle(req.method, req.uri);
      req.response
        ..statusCode = r.status
        ..headers.contentType =
            ContentType('application', 'json', charset: 'utf-8')
        ..write(jsonEncode(r.body));
      await req.response.close();
    });
    DiscoveryTmdb.debugQa = true;
    addTearDown(() async {
      DiscoveryTmdb.debugQa = null;
      await http_.close(force: true);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        DiscoveryTmdb.qaBaseKey, 'http://127.0.0.1:${http_.port}/');
    await HttpOverrides.runWithHttpOverrides(() async {
      final c = DiscoveryTmdb(
          storage: MemoryDiscoveryStorage(), credential: () async => null);
      expect(await c.isAvailable, isTrue);
      final r = await c.related(100010, series: false, locale: es);
      expect(r!.collectionId, 2);
      expect(r.recommended.map((w) => w.title), contains(FakeTmdb.title(11)));
      expect(r.recommended.any((w) => w.tmdb == 900000 + 1099), isFalse,
          reason: 'marcado como adulto');
    }, _RealHttp());
    // Fuera de QA la preferencia no existe.
    DiscoveryTmdb.debugQa = false;
    expect(
        await DiscoveryTmdb(
                storage: MemoryDiscoveryStorage(), credential: () async => null)
            .isAvailable,
        isFalse);
  });

  test('archivos: ida y vuelta, daños y limpieza', () async {
    final dir = await Directory.systemTemp.createTemp('descubrir');
    addTearDown(() => dir.delete(recursive: true));
    final s = FileDiscoveryStorage(directory: () async => dir);
    await s.save('tmdb_a/b', {'x': 1});
    expect(await s.read('tmdb_a/b'), {'x': 1});
    await s.save('tmdb_c', {'x': 2});
    await s.save('episodes', {'x': 3});
    File('${dir.path}/discovery/tmdb_c.json').writeAsStringSync('{roto');
    expect(await s.read('tmdb_c'), isNull);
    await s.prune('tmdb_', maxAge: const Duration(days: 1), keep: 1);
    expect(Directory('${dir.path}/discovery').listSync(), hasLength(2));
    expect(await s.read('episodes'), {'x': 3});
  });
}

class _RealHttp extends HttpOverrides {}
