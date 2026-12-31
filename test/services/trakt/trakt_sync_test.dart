import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

TmdbSearchResult wish(int id, {bool tv = false}) => TmdbSearchResult(
      id: id,
      mediaType: tv ? TmdbMediaType.tv : TmdbMediaType.movie,
      title: 'Deseo $id',
      voteAverage: 0,
    );

Future<Set<String>> wishes() => TmdbWishlistService.getKeys();

void main() {
  late AppDatabase db;
  late TraktHarness h;
  late WatchHistoryService history;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    TraktConfig.debugClientId = 'app';
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    history = WatchHistoryService();
    h = TraktHarness(db: db);
  });

  tearDown(() async {
    TraktConfig.debugClientId = null;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  DateTime ago(int days) => h.clock.value.subtract(Duration(days: days));
  Set<String> plays() => {for (final p in h.server.plays) p.key};
  Future<double?> fraction(String id, [String pl = 'p1']) async {
    final r = await history.getWatchHistory(pl, id);
    return r == null
        ? null
        : r.watchDuration!.inMilliseconds / r.totalDuration!.inMilliseconds;
  }

  group('importar de Trakt', () {
    test('vistos y posiciones de películas y episodios', () async {
      await seedMovie(db, '10', 'Matrix 4K', tmdb: 603);
      await seedMovie(db, '11', 'Otra', tmdb: 13);
      await seedSeries(db, 's1', 'Juego de tronos', tmdb: 1399, episodes: 4);
      h.server
        ..addPlay(603, at: ago(5))
        ..addPlay(1399, season: 1, number: 1, at: ago(4))
        ..setPlayback(13, 40, at: ago(1))
        ..setPlayback(1399, 50, season: 1, number: 2, at: ago(2));
      await h.connect();

      expect(h.service.lastError, isNull);
      expect(await fraction('10'), 1);
      expect(await fraction('s1-e1'), 1);
      expect(await fraction('11'), closeTo(.4, .001));
      expect(await fraction('s1-e2'), closeTo(.5, .001));
      expect(await fraction('s1-e3'), isNull);
      final ep = (await history.getWatchHistory('p1', 's1-e2'))!;
      expect(ep.seriesId, 's1');
      expect(ep.totalDuration, const Duration(minutes: 50));
      expect(ep.title, 'Episodio 2');
      // Nada que subir: no hay vista previa y no se escribió en la cuenta.
      expect(h.service.plan.isEmpty, isTrue);
      expect(h.server.log.where((l) => l.startsWith('POST /sync')), isEmpty);
    });

    test('un título con varias copias se apunta en una sola', () async {
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      await seedMovie(db, '11', 'Matrix 4K', tmdb: 603);
      await seedMovie(db, '12', 'Matrix', tmdb: 603, playlist: 'p2');
      h.server.addPlay(603, at: ago(5));
      await h.connect();
      expect((await history.getAllWatchHistory()).length, 1);
    });

    test('sin id de TMDb: por título y año, y nunca se sube solo', () async {
      await seedMovie(db, '10', 'Forrest Gump (1994)');
      await seedMovie(db, '11', 'Forrest Gump (2004)');
      h.server.addPlay(13, at: ago(5));
      await h.connect();
      expect(await fraction('10'), 1);
      expect(await fraction('11'), isNull);
    });

    test('lo borrado del historial no reaparece', () async {
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      h.server.addPlay(603, at: ago(5));
      await h.connect();
      await history.deleteWatchHistory('p1', '10');
      h.server.addPlay(13, at: ago(1)); // cambia algo
      await h.service.syncNow();
      expect(await fraction('10'), isNull);
      // Pero verlo de nuevo en otro aparato sí cuenta.
      h.server.addPlay(603);
      await h.service.syncNow();
      expect(await fraction('10'), 1);
    });

    test('lo quitado en la web de Trakt no se vuelve a subir', () async {
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      final p = h.server.addPlay(603, at: ago(5));
      await h.connect();
      h.server.handle('POST', Uri.parse('http://x/__qa/state'), {}, '');
      h.server.plays.remove(p);
      h.server.addPlay(13);
      await h.service.syncNow();
      expect(h.service.pendingCount, 0);
      expect(plays(), {'m:13'});
    });

    test('episodios que se cargan después reciben lo ya conocido', () async {
      await seedSeries(db, 's1', 'Juego de tronos', tmdb: 1399);
      h.server.addPlay(1399, season: 1, number: 2, at: ago(3));
      await h.service.load();
      await h.connect();
      expect(await history.getAllWatchHistory(), isEmpty);
      await seedEpisodes(db, 's1', 3);
      await h.service.syncNow();
      expect(await fraction('s1-e2'), 1);
    });
  });

  group('primera subida', () {
    Future<void> seedLocal(int n) async {
      for (var i = 1; i <= n; i++) {
        await seedMovie(db, '$i', 'Película $i', tmdb: 5000 + i);
        await history.saveWatchHistory(historyRow('$i', 1, ago(200 - i)));
      }
    }

    test('pregunta antes; «Enviar» respeta lo desmarcado', () async {
      await seedLocal(3);
      await seedMovie(db, '20', 'A medias', tmdb: 6000);
      await history.saveWatchHistory(historyRow('20', .3, ago(1)));
      await h.connect();
      expect(h.service.plan.watched, 3);
      expect(h.service.plan.positions, 1);
      expect(h.server.plays, isEmpty);
      expect(h.server.playback, isEmpty);

      await h.service.decideUpload(send: true, skip: {'m:5002'});
      expect(plays(), {'m:5001', 'm:5003'});
      expect(h.server.playback.keys, ['m:6000']);
      // Con su fecha real, no con la de hoy.
      expect(ago(199).difference(h.server.plays.first.at).inMinutes, 0);

      await h.service.syncNow();
      expect(h.server.plays.length, 2, reason: 'sin duplicados ni excluidos');
      expect(h.service.pendingCount, 0);
    });

    test('«Solo descargar»: lo anterior no sube, lo nuevo sí', () async {
      await seedLocal(3);
      await h.connect();
      await h.service.decideUpload(send: false);
      await h.service.syncNow();
      expect(h.server.plays, isEmpty);
      h.clock.advance(const Duration(days: 1));
      await seedMovie(db, '30', 'Nueva', tmdb: 7000);
      await history.saveWatchHistory(historyRow('30', .99, h.clock.value));
      await h.service.syncNow();
      expect(plays(), {'m:7000'});
    });

    test('máximo 100 el primer día; el resto, al siguiente', () async {
      await seedLocal(130);
      await h.connect();
      await h.service.decideUpload(send: true);
      expect(h.server.plays.length, 100);
      expect(h.service.pendingCount, 30);
      h.clock.advance(const Duration(hours: 25));
      await h.service.syncNow();
      expect(h.server.plays.length, 130);
      expect(plays().length, 130);
    });

    test('deshacer quita solo lo enviado y no lo vuelve a subir', () async {
      await seedLocal(3);
      final own = h.server.addPlay(603, at: ago(150));
      await h.connect();
      await h.service.decideUpload(send: true);
      expect(h.server.plays.length, 4);
      expect(h.service.undoable, 3);
      expect(await h.service.undoLastUpload(), isTrue);
      expect(h.server.plays, [own]);
      await h.service.syncNow();
      expect(h.server.plays, [own]);
      expect(await fraction('1'), 1, reason: 'lo local se conserva');
    });

    test('sin id de TMDb no se sube: queda sin emparejar', () async {
      await seedMovie(db, '1', 'The Matrix (1999)');
      await history.saveWatchHistory(historyRow('1', 1, ago(3)));
      await h.connect();
      expect(h.service.plan.isEmpty, isTrue);
      final item = h.service.unmatched.single;
      expect((item.title, item.year), ('The Matrix', 1999));

      final found = await h.service.searchMatches(item);
      expect(found.first.tmdb, 603);
      await h.service.link(item, found.first);
      await h.service.syncNow();
      expect(h.service.unmatched, isEmpty);
      expect(h.server.plays, isEmpty, reason: 'es anterior a conectar');
      expect(h.service.plan.watched, 1);
      await h.service.decideUpload(send: true);
      expect(plays(), {'m:603'});
    });

    test('ignorar un título sin emparejar', () async {
      await seedMovie(db, '1', 'Boda de Ana');
      await history.saveWatchHistory(historyRow('1', 1, ago(3)));
      await h.connect();
      await h.service.ignore(h.service.unmatched.single);
      await h.service.syncNow();
      expect(h.service.unmatched, isEmpty);
    });
  });

  group('cola sin conexión', () {
    const ref = TraktRef.movie(603, title: 'The Matrix', year: 1999);

    test('se guarda, sobrevive al cierre y se envía una vez', () async {
      await h.connect();
      h.http.offline = true;
      final seen = h.clock.value;
      await h.service.scrobbleWatched(ref, 97, seen);
      expect(h.service.pendingCount, 1);
      h.clock.advance(const Duration(hours: 5));

      final again = h.create();
      addTearDown(again.dispose);
      await again.load();
      expect(again.pendingCount, 1);
      h.http.offline = false;
      await again.syncNow();
      expect(again.pendingCount, 0);
      expect(h.server.plays.single.at.toLocal(), seen,
          reason: 'con la hora a la que se vio, no la del envío');
    });

    test('si el aviso sí llegó pero se perdió la respuesta, no se duplica',
        () async {
      await h.connect();
      h.server
        ..failTimes = 1
        ..failStatus = 502
        ..failAfterProcessing = true;
      await h.service.scrobbleWatched(ref, 97, h.clock.value);
      expect(h.server.plays.length, 1);
      expect(h.service.pendingCount, 1);
      h.clock.advance(const Duration(minutes: 5));
      await h.service.flushOutbox();
      expect(h.service.pendingCount, 0);
      expect(h.server.plays.length, 1);
    });

    test('respeta Retry-After y no insiste antes', () async {
      await h.connect();
      h.server
        ..failTimes = 1
        ..failStatus = 429
        ..failRetryAfter = '120';
      h.http.offline = false;
      h.service.outbox.add(TraktOp(
        type: TraktOpType.history,
        target: ref.key,
        at: h.clock.value,
      ));
      await h.service.flushOutbox();
      expect(h.service.pendingCount, 1);
      final n = h.server.log.length;
      h.clock.advance(const Duration(seconds: 60));
      await h.service.flushOutbox();
      expect(h.server.log.length, n);
      h.clock.advance(const Duration(seconds: 61));
      await h.service.flushOutbox();
      expect(h.service.pendingCount, 0);
    });

    test('fusiona posiciones, el visto las anula y hay tope de 500', () async {
      await h.connect();
      TraktOp op(TraktOpType t, int id, [double p = 0]) => TraktOp(
            type: t,
            target: 'm:$id',
            at: h.clock.value,
            progress: p,
          );
      final box = h.service.outbox;
      box
        ..add(op(TraktOpType.pause, 1, 10))
        ..add(op(TraktOpType.pause, 1, 20));
      expect(h.service.store.outbox.single.progress, 20);
      box
        ..add(op(TraktOpType.history, 1))
        ..add(op(TraktOpType.history, 1));
      expect(h.service.store.outbox.single.type, TraktOpType.history);
      box.add(op(TraktOpType.pause, 2, 5));
      for (var i = 10; i < 520; i++) {
        box.add(op(TraktOpType.history, i));
      }
      expect(h.service.pendingCount, 500);
      expect(
        h.service.store.outbox.any((o) => o.type == TraktOpType.pause),
        isFalse,
      );
    });

    test('junta los vistos en un lote aunque haya posiciones en medio',
        () async {
      await h.connect();
      for (var i = 1; i <= 6; i++) {
        h.service.outbox.add(TraktOp(
          type: i.isOdd ? TraktOpType.history : TraktOpType.pause,
          target: 'm:$i',
          at: h.clock.value,
          progress: 30,
        ));
      }
      h.server.log.clear();
      await h.service.flushOutbox();
      expect(h.server.log.where((l) => l == 'POST /sync/history').length, 1);
      expect(plays(), {'m:1', 'm:3', 'm:5'});
      expect(h.server.playback.length, 3);
    });

    test('una posición vieja no tapa otra más nueva de otro aparato',
        () async {
      await h.connect();
      h.http.offline = true;
      await h.service.scrobblePause(ref, 20, h.clock.value);
      h.clock.advance(const Duration(hours: 3));
      h.http.offline = false;
      h.server.setPlayback(603, 70);
      await h.service.refreshPositions();
      await h.service.flushOutbox();
      expect(h.server.playback['m:603']!.$1, 70);
      expect(h.service.pendingCount, 0);
    });
  });

  group('deseos', () {
    test('unión al principio y altas y bajas en ambos sentidos', () async {
      await TmdbWishlistService.toggle(wish(1));
      await TmdbWishlistService.toggle(wish(2, tv: true));
      h.server
        ..addWish('movie', 603)
        ..addWish('show', 1399);
      await h.connect();
      expect(await wishes(), {'1|movie', '2|tv', '603|movie', '1399|tv'});
      expect(h.service.plan.wishes, 2);
      await h.service.decideUpload(send: true);
      expect(h.server.watchlist.toSet(),
          {('movie', 1), ('show', 2), ('movie', 603), ('show', 1399)});

      await TmdbWishlistService.remove(wish(1));
      h.server.removeWish('show', 1399);
      await h.service.syncNow();
      expect(h.server.watchlist.toSet(),
          {('show', 2), ('movie', 603)});
      expect(await wishes(), {'2|tv', '603|movie'});
    });

    test('sin responder a la vista previa no se borra nada de aquí', () async {
      await TmdbWishlistService.toggle(wish(1));
      await h.connect();
      h.server.addWish('movie', 603);
      await h.service.syncNow();
      await h.service.syncNow();
      expect(await wishes(), {'1|movie', '603|movie'});
      expect(h.server.watchlist, [('movie', 603)]);
    });

    test('lista llena: avisa, no borra y no insiste', () async {
      await TmdbWishlistService.toggle(wish(1));
      h.server.watchlistFull = true;
      await h.connect();
      await h.service.decideUpload(send: true);
      expect(h.service.store.accountLimitHit, isTrue);
      await h.service.syncNow();
      expect(await wishes(), {'1|movie'});
      expect(h.service.pendingCount, 0);
    });

    test('disponibles en las listas', () async {
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      await seedSeries(db, 's1', 'Dark', tmdb: 70523);
      expect(
        await h.service.library
            .availableWishes(['603|movie', '603|tv', '70523|tv', '13|movie']),
        {'603|movie', '70523|tv'},
      );
    });
  });

  group('cuenta', () {
    test('sesión muerta: pide reconectar y conserva cola e historial',
        () async {
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      h.server.addPlay(603, at: ago(5));
      await h.connect();
      h.server
        ..refresh = 'otro'
        ..accessExpires = h.clock.value;
      await h.service.scrobbleWatched(
          const TraktRef.movie(13), 99, h.clock.value);
      expect(h.service.status, TraktStatus.needsReconnect);
      expect(h.service.pendingCount, 1);
      expect(await fraction('10'), 1);

      final code = await h.service.auth.requestDeviceCode();
      h.server.deviceState = 'approved';
      await h.service.auth.pollDevice(code);
      await h.service.onConnected();
      expect(h.service.status, TraktStatus.connected);
      expect(plays(), {'m:603', 'm:13'});
    });

    // Al sincronizar, al abrir una ficha o al enviar, y lo llame como lo llame.
    for (final (name, status, body) in [
      ('invalid_grant', 400, '{"error":"invalid_grant"}'),
      ('401 vacío', 401, ''),
      ('401 invalid_token', 401, '{"error":"invalid_token"}'),
    ]) {
      for (final (where, act) in <(String, Future<void> Function())>[
        ('sincronizar', () => h.service.syncNow()),
        ('ficha', () => h.service.refreshPositions()),
      ]) {
        test('renovación rechazada ($name) al $where: pide reconectar',
            () async {
          await h.connect();
          h.clock.advance(const Duration(minutes: 5));
          h.server.accessExpires = h.clock.value;
          h.http.refreshAnswer = (status, body);
          await act();
          expect(h.service.status, TraktStatus.needsReconnect);
          h.service = h.create();
          await h.service.load();
          expect(h.service.status, TraktStatus.needsReconnect,
              reason: 'también tras reabrir la app');
        });
      }
    }

    test('sin red o con Trakt caído al renovar, sigue conectado', () async {
      await h.connect();
      h.server.accessExpires = h.clock.value;
      h.http.refreshAnswer = (503, '');
      await h.service.syncNow();
      expect(h.service.status, TraktStatus.connected);
    });

    test('reconectar con la red floja no pierde la cola', () async {
      await h.connect();
      h.service.outbox.add(TraktOp(
        type: TraktOpType.history,
        target: 'm:603',
        at: h.clock.value,
      ));
      final code = await h.service.auth.requestDeviceCode();
      h.server.deviceState = 'approved';
      await h.service.auth.pollDevice(code);
      h.http.offline = true;
      await h.service.onConnected();
      expect(h.service.pendingCount, 1);
      h.http.offline = false;
      h.clock.advance(const Duration(hours: 2));
      await h.service.syncNow();
      expect(plays(), {'m:603'});
    });

    test('lo que se enciende después se baja entonces', () async {
      SharedPreferences.setMockInitialValues({
        'trakt_sync_history': false,
        'trakt_sync_progress': false,
      });
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      h.server.addPlay(603, at: ago(5));
      await h.connect();
      expect(await fraction('10'), isNull);
      await h.service.updateSettings(
          () => UserPreferences.setTraktSyncHistory(true));
      await h.service.syncNow();
      expect(await fraction('10'), 1);
    });

    test('desconectar revoca y conserva lo local', () async {
      await seedMovie(db, '10', 'Matrix', tmdb: 603);
      h.server.addPlay(603, at: ago(5));
      await h.connect();
      await h.service.disconnect();
      expect(h.server.revoked, isTrue);
      expect(h.tokens.tokens, isNull);
      expect(h.service.status, TraktStatus.disconnected);
      expect(await fraction('10'), 1);
      expect(h.disk.data.containsKey('cache'), isFalse);
    });

    test('otra cuenta empieza de cero', () async {
      await h.connect();
      h.service.store.outbox.add(TraktOp(
        type: TraktOpType.history,
        target: 'm:1',
        at: h.clock.value,
      ));
      h.server.username = 'otra';
      await h.connect();
      expect(h.service.username, 'otra');
      expect(h.server.plays, isEmpty);
    });

    test('marcar no visto quita el visto de Trakt', () async {
      h.server.addPlay(603, at: ago(5));
      await h.connect();
      await h.service.setWatched(const TraktRef.movie(603), false);
      expect(h.server.plays, isEmpty);
      await h.service.setWatched(const TraktRef.movie(603), true);
      expect(plays(), {'m:603'});
    });

    test('copia restaurada en otro aparato: sesión y correspondencias',
        () async {
      await h.connect();
      await h.service.link(
        const TraktUnmatched(
            link: 'm|p1|10', title: 'M', isShow: false, year: 1999),
        const TraktTitle(tmdb: 603, title: 'M', year: 1999, isShow: false),
      );
      final sp = await SharedPreferences.getInstance();
      expect(UserPreferences.backupKeys, contains('trakt_matches'));
      final matches = sp.getString('trakt_matches')!;

      await sp.setString('trakt_matches', 'basura');
      final other = TraktHarness(db: db);
      addTearDown(other.service.dispose);
      await other.service.reloadAfterRestore();
      expect(other.service.status, TraktStatus.disconnected);
      expect(other.service.store.links, isEmpty);

      await sp.setString('trakt_matches', matches);
      other.server
        ..access = h.server.access
        ..refresh = h.server.refresh;
      await other.tokens.write(h.tokens.tokens);
      await other.service.reloadAfterRestore();
      expect(other.service.status, TraktStatus.connected);
      expect(other.service.store.links['m|p1|10']!.tmdb, 603);
      await other.service.syncNow();
      expect(other.service.username, 'cuenta-demo');
      expect(other.service.store.unverifiedAccount, isFalse);
    });

    test('copia con la sesión de otra cuenta: la cola no se le envía',
        () async {
      await h.connect();
      h.service.outbox.add(TraktOp(
        type: TraktOpType.history,
        target: 'm:603',
        at: h.clock.value,
      ));
      h.server.username = 'otra-cuenta';
      await h.service.reloadAfterRestore();
      await h.service.syncNow();
      expect(h.service.username, 'otra-cuenta');
      expect(h.server.plays, isEmpty);
      expect(h.service.pendingCount, 0);
    });
  });

  test('archivos: escribe, relee y tolera uno dañado', () async {
    final dir = await Directory.systemTemp.createTemp('trakt');
    addTearDown(() => dir.delete(recursive: true));
    final disk = FileTraktStorage(directory: () async => dir);
    final s = TraktStore(disk)
      ..username = 'x'
      ..outbox.add(TraktOp(
        type: TraktOpType.pause,
        target: 'm:1',
        at: h.clock.value,
        progress: 33,
      ));
    await s.save();
    final t = TraktStore(disk);
    await t.load();
    expect(t.username, 'x');
    expect(t.outbox.single.progress, 33);
    await File('${dir.path}/trakt_state.json').writeAsString('{"outb');
    await t.load();
    expect(t.outbox, isEmpty);
  });
}
