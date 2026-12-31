import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../../scripts/fake_panel/tmdb_server.dart';
import '../../fakes/trakt_harness.dart';
import 'discovery_harness.dart';

/// Casos de la revisión: privacidad, avisos falsos y Trakt. Cada prueba
/// afirma lo que debe pasar.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const es = Locale('es');

  group('TMDb', () {
    late Discovery d;
    late FakeTmdb server;
    final sent = <Uri>[];
    setUp(() {
      sent.clear();
      server = FakeTmdb();
      d = Discovery(
        matchTitle: (title, {year, required series, required locale}) async {
          final u = Uri.https('tmdb.test', '/search/${series ? 'tv' : 'movie'}',
              {'api_key': 'clave', 'query': title, if (year != null) 'year': '$year'});
          sent.add(u);
          final found = (server.handle('GET', u).body! as Map)['results'] as List;
          return (found.firstOrNull as Map?)?['id'] as int?;
        },
        tmdb: (d) => DiscoveryTmdb(
          storage: d.disk,
          credential: () async => 'clave',
          now: () => d.now,
          delay: (_) async {},
          client: MockClient((r) async {
            sent.add(r.url);
            final x = server.handle(r.method, r.url, r.body);
            return http.Response.bytes(
                utf8.encode(jsonEncode(x.body)), x.status,
                headers: x.headers);
          }),
        ),
      );
    });
    tearDown(() => d.close());
    Future<void> movie(int n, {String category = 'v1'}) => d.movie(
        'm$n', '${FakeTmdb.title(n)} (${1980 + n % 45}) 1080p',
        category: category);

    test('R1 al bloquear la categoría, «Porque viste» deja de enseñarla',
        () async {
      for (var n = 10; n < 24; n++) {
        await movie(n, category: n == 10 ? 'v1' : 'v9');
      }
      await d.watchMovie('m10');
      await d.service.loadBecause(es);
      expect(d.service.because, isNotEmpty);
      await UserPreferences.setLockedCategories(['v9']);
      expect(d.service.because, isEmpty, reason: 'ni antes de recalcular');
      await d.service.refreshIfStale();
      await d.service.loadBecause(es);
      expect([for (final r in d.service.because) ...r.items.map((e) => e.id)],
          isEmpty);
    });

    test('R2 la ficha de un título de adultos no manda su nombre a TMDb',
        () async {
      await d.category('x', 'Adultos XXX', type: CategoryType.vod);
      await d.movie('m', 'Titulo Privado (2001)', category: 'x');
      await d.service
          .relatedTo(playlistId: 'p1', id: 'm', series: false, locale: es);
      expect(sent.map((u) => u.queryParameters['query']).nonNulls, isEmpty);
    });

    test('R2 bloqueada, tampoco con el PIN abierto ni con el id sabido',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(ParentalService.instance.relock);
      await UserPreferences.setLockedCategories(['v9']);
      await ParentalService.instance.setPin('1234');
      await d.movie('m', 'Titulo Privado (2001)', category: 'v9', tmdb: 100010);
      await d.watchMovie('m');
      await d.service.relatedTo(
          playlistId: 'p1', id: 'm', series: false, locale: es, tmdbId: 100010);
      await d.service.loadBecause(es);
      expect(sent, isEmpty);
    });

    test('R3 a TMDb va el título limpio, no el nombre del proveedor', () async {
      await d.movie('m', 'ES | Nombre Del Proveedor (2001) 1080p');
      await d.watchMovie('m');
      await d.service.loadBecause(es);
      expect(sent.single.queryParameters,
          {'api_key': 'clave', 'query': 'Nombre Del Proveedor', 'year': '2001'});
    });
  });

  group('avisos', () {
    test('R4 con el PIN abierto, lo bloqueado no sale en una notificación',
        () async {
      FlutterSecureStorage.setMockInitialValues({});
      final d = Discovery(playlists: [m3u('m')]);
      addTearDown(d.close);
      addTearDown(ParentalService.instance.relock);
      await UserPreferences.setLockedCategories(['c1']);
      await ParentalService.instance.setPin('1234');
      await d.loadM3u('m', {'Privada': {1: [1, 2]}});
      await d.watch('Privada#1', 1, 1, p: 'm', stream: 'Privada-1-1');
      await d.afterCatalogueChange();
      await d.service.setNotifications(true);
      await d.loadM3u('m', {'Privada': {1: [1, 2, 3]}});
      await d.afterCatalogueChange();
      expect(d.notifier.shown, isEmpty);
    });

    test('R5 panel que cambia la fecha de todo a diario: sin avisos falsos',
        () async {
      final d = Discovery();
      addTearDown(d.close);
      int secs() => d.now.millisecondsSinceEpoch ~/ 1000;
      Future<void> sync() => d.db.insertSeriesStreams([
            for (var i = 0; i < 300; i++)
              d.seriesRow('s$i', 'Serie $i', modified: secs()),
          ]);
      await sync();
      for (var i = 0; i < 4; i++) {
        await d.episodes('s$i', {1: [1, 2]});
        await d.watch('s$i', 1, 2);
      }
      await d.afterCatalogueChange();
      await d.service.setNotifications(true);
      for (var day = 0; day < 3; day++) {
        d.now = d.now.add(const Duration(days: 1));
        await sync();
        await d.afterCatalogueChange();
      }
      expect(d.notifier.shown.length, 0);
      expect(d.service.newEpisodes, isEmpty);

      // Una de verdad, sí; y sin abrirla no se repite el aviso.
      for (var day = 0; day < 2; day++) {
        d.now = d.now.add(const Duration(days: 1));
        await d.db.insertSeriesStreams(
            [d.seriesRow('s1', 'Serie 1', modified: secs())]);
        await d.afterCatalogueChange();
      }
      expect(d.service.newEpisodes.single.title, 'Serie 1');
      expect(d.notifier.shown, hasLength(1));
    });
  });

  group('Trakt', () {
    late Discovery d;
    late TraktHarness h;
    late DiscoveryService service;
    setUp(() {
      TraktConfig.debugClientId = 'app';
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      h = TraktHarness(db: d.db);
      TraktService.instance = h.service;
      final disk = MemoryDiscoveryStorage();
      service = DiscoveryService(
        database: d.db,
        storage: disk,
        tmdb: DiscoveryTmdb(storage: disk, credential: () async => null),
        playlists: () async => d.playlists,
        now: h.clock.call,
        isTelevision: () => true,
      );
    });
    tearDown(() async {
      service.dispose();
      TraktService.instance = null;
      TraktConfig.debugClientId = null;
      h.service.dispose();
      await d.close();
    });
    DateTime ago(int hours) => h.clock.value.subtract(Duration(hours: hours));
    Future<List<UpNextItem>> upNext() async {
      d.now = h.clock.value;
      await service.refresh();
      return service.upNext;
    }

    test('R6 al quitar una fuente, lo visto en Trakt sigue contando', () async {
      await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {
        1: [1, 2, 3, 4, 5],
      });
      for (var n = 1; n <= 3; n++) {
        h.server.addPlay(1399, season: 1, number: n, at: ago(50 - n));
      }
      await h.connect();
      expect(code((await upNext()).single), '1x4 next');
      await d.db.deletePlaylistById('p1');
      d.playlists.removeAt(0);
      await d.series('z', 'Game of Thrones', p: 'p2', tmdb: 1399, seasons: {
        1: [1, 2, 3, 4, 5],
      });
      await h.service.syncNow();
      final a = [for (final i in await upNext()) code(i)];
      // Y si aquí vuelve a poner el 1, se le propone el 2, visto en Trakt.
      expect(a, ['1x4 next']);
    });

    Future<int> rows() async =>
        (await d.db.select(d.db.watchHistories).get()).length;

    test('S1 lo borrado a mano no vuelve al quitar después su fuente',
        () async {
      for (final p in ['p1', 'p2']) {
        await d.series('g$p', 'Game of Thrones', p: p, tmdb: 1399, seasons: {
          1: [1, 2, 3],
        });
      }
      h.server.addPlay(1399, season: 1, number: 1, at: ago(5));
      await h.connect();
      final where = h.service.store.appliedTo.values.single;
      await WatchHistoryService().deleteWatchHistory(where, 'g$where-1-1');
      await h.service.syncNow();
      expect(await rows(), 0);
      await d.db.deletePlaylistById(where);
      h.clock.advance(const Duration(hours: 7));
      await h.service.syncNow();
      expect(await rows(), 0);
    });

    test('S1 lo que se fue con su fuente sí vuelve en la otra', () async {
      for (final p in ['p1', 'p2']) {
        await d.series('g$p', 'Game of Thrones', p: p, tmdb: 1399, seasons: {
          1: [1, 2, 3],
        });
      }
      h.server.addPlay(1399, season: 1, number: 1, at: ago(5));
      await h.connect();
      final where = h.service.store.appliedTo.values.single;
      await h.service.syncNow(); // la fila sigue: no se olvida de dónde
      expect(h.service.store.appliedTo.values.single, where);
      await d.db.deletePlaylistById(where);
      h.clock.advance(const Duration(hours: 7));
      await h.service.syncNow();
      expect(await rows(), 1);
    });

    test('R7 abrir sin querer (1 %) en otro aparato algo ya visto', () async {
      await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {
        1: [1, 2, 3, 4],
      });
      d.now = h.clock.value;
      await d.watch('g', 1, 3, ago: 5);
      await h.connect();
      h.service.store.remote.playback['e:1399:1:2'] = TraktPlayback(
        ref: const TraktRef.episode(1399, 1, 2),
        progress: 1,
        pausedAt: ago(1),
      );
      expect(code((await upNext()).single), '1x4 next');
    });
  });
}
