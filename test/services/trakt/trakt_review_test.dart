// Defectos de integridad de datos encontrados al revisar la integración: cada
// test es la reproducción de uno.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/playback_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_scrobbler.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

class _Ev implements PlaybackEvents {
  final out = StreamController<PlaybackEvent>.broadcast(sync: true);
  @override
  Stream<PlaybackEvent> get events => out.stream;
  @override
  void dispose() => out.close();
}

class _Sink implements TraktScrobbleSink {
  final log = <String>[];
  @override
  Future<TraktRef?> identify(PlaybackItem i) async => const TraktRef.movie(603);
  @override
  Future<void> scrobbleStart(TraktRef r, double p) async => log.add('start ${p.round()}');
  @override
  Future<void> scrobblePause(TraktRef r, double p, DateTime at) async => log.add('pause ${p.round()}');
  @override
  Future<void> scrobbleWatched(TraktRef r, double p, DateTime at) async => log.add('watched ${p.round()}');
  @override
  Future<void> scrobbleLeave(TraktRef r, double p) async => log.add('leave ${p.round()}');
}

TmdbSearchResult wish(int id) => TmdbSearchResult(
    id: id, mediaType: TmdbMediaType.movie, title: 'D$id', voteAverage: 0);

void main() {
  late AppDatabase db;
  late TraktHarness h;
  late WatchHistoryService history;
  const ref = TraktRef.movie(603, title: 'The Matrix', year: 1999);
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
  DateTime ago(Duration d) => h.clock.value.subtract(d);
  Future<double?> fraction(String id) async {
    final r = await history.getWatchHistory('p1', id);
    return r == null ? null : r.watchDuration!.inMilliseconds / r.totalDuration!.inMilliseconds;
  }

  test('A pausa sin red vieja pisa la nueva de otro aparato (syncNow)', () async {
    await h.connect();
    h.http.offline = true;
    await h.service.scrobblePause(ref, 20, h.clock.value);
    h.clock.advance(const Duration(hours: 3));
    h.http.offline = false;
    h.server.setPlayback(603, 70);
    await h.service.syncNow();
    expect(h.server.playback['m:603']!.$1, 70);
  });

  test('B posicion de hace 20 dias subida por otro aparato pisa la local de ayer', () async {
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    await history.saveWatchHistory(historyRow('1', .6, ago(const Duration(days: 1))));
    h.server.setPlayback(603, 10); // el otro aparato subio su 10 % antiguo: Trakt lo fecha hoy
    await h.connect();
    expect(await fraction('1'), closeTo(.6, .001));
  });

  test('C fin prematuro (EOF al 30 %) no es visto', () {
    fakeAsync((async) {
      final ev = _Ev();
      final sink = _Sink();
      final s = TraktScrobbler(events: ev, sink: sink);
      final t0 = DateTime(2026);
      const item = PlaybackItem(playlistId: 'p', streamId: '1', type: ContentType.vod);
      void emit(PlaybackEventType t, int sec) {
        ev.out.add(PlaybackEvent(t, item, position: Duration(seconds: sec),
            duration: const Duration(seconds: 6000), at: t0.add(async.elapsed)));
        async.flushMicrotasks();
      }
      emit(PlaybackEventType.started, 1800);
      for (var i = 0; i < 20; i++) {
        emit(PlaybackEventType.progress, 1800 + i);
        async.elapse(const Duration(seconds: 1));
      }
      emit(PlaybackEventType.completed, 1820);
      expect(sink.log.where((l) => l.startsWith('watched')), isEmpty, reason: '${sink.log}');
      s.dispose();
    });
  });

  test('E deshacer con envio a medias: lo que quedaba no vuelve a subir', () async {
    for (var i = 1; i <= 130; i++) {
      await seedMovie(db, '$i', 'Peli $i', tmdb: 1000 + i);
      await history.saveWatchHistory(historyRow('$i', 1, ago(Duration(days: 40 + i))));
    }
    await h.connect();
    await h.service.decideUpload(send: true);
    expect(h.server.plays.length, 100);
    expect(await h.service.undoLastUpload(), isTrue);
    expect(h.server.plays, isEmpty);
    h.clock.advance(const Duration(hours: 25));
    await h.service.syncNow();
    expect(h.server.plays.length, 0);
  });

  test('F primera sync sin nada identificable no autoriza subidas futuras', () async {
    await history.saveWatchHistory(historyRow('1', 1, ago(const Duration(days: 90))));
    await h.connect(); // catalogo aun sin cargar
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    await h.service.syncNow();
    expect(h.server.plays, isEmpty);
    expect(h.service.plan.isEmpty, isFalse);
  });

  test('G restaurar copia antigua no borra deseos en Trakt', () async {
    for (var i = 1; i <= 10; i++) {
      await TmdbWishlistService.toggle(wish(i));
      h.server.addWish('movie', i);
    }
    await h.connect();
    expect(h.server.watchlist.length, 10);
    for (var i = 1; i <= 4; i++) {
      await TmdbWishlistService.remove(wish(i)); // lo que haria la copia antigua
    }
    await h.service.reloadAfterRestore();
    await h.service.syncNow();
    expect(h.server.watchlist.length, 10);
  });

  test('H quitar la posicion en Trakt no se deshace', () async {
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    h.server.setPlayback(603, 40);
    await h.connect();
    expect(await fraction('1'), closeTo(.4, .001));
    h.server.playback.clear();
    h.server.setPlayback(13, 10);
    h.clock.advance(const Duration(hours: 1));
    await h.service.syncNow();
    expect(h.server.playback.containsKey('m:603'), isFalse);
  });

  testWidgets('I 403 en la cola: peticiones por hora', (tester) async {
    await tester.runAsync(() async {
      await h.connect();
    });
    h.service.outbox.add(TraktOp(type: TraktOpType.history, target: 'm:603', at: h.clock.value));
    h.server
      ..failTimes = 1 << 30
      ..failStatus = 403;
    await tester.runAsync(() => h.service.flushOutbox());
    final next = h.service.outbox.nextAttempt;
    expect(h.service.isConnected, isTrue);
    expect(next!.isAfter(h.clock.value.add(const Duration(minutes: 5))), isTrue,
        reason: 'proximo intento: $next, ahora ${h.clock.value}');
  });

  // ── Variantes de lo mismo ─────────────────────────────────────────────────

  TraktOp seen(int id, {int days = 0, bool bulk = false}) => TraktOp(
        type: TraktOpType.history,
        target: 'm:$id',
        at: ago(Duration(days: days)),
        bulk: bulk,
      );
  Set<String> plays() => {for (final p in h.server.plays) p.key};

  test('A bis: tampoco al vaciar la cola sin sincronizar', () async {
    await h.connect();
    h.http.offline = true;
    await h.service.scrobblePause(ref, 20, h.clock.value);
    h.clock.advance(const Duration(hours: 3));
    h.http.offline = false;
    h.server.addPlay(603); // lo terminó en el móvil
    await h.service.flushOutbox();
    expect(h.server.playback, isEmpty);
    expect(h.service.pendingCount, 0);
  });

  test('B bis: si ya coincidieron, sí manda lo último', () async {
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    h.server.setPlayback(603, 60, at: ago(const Duration(days: 1)));
    await h.connect();
    expect(await fraction('1'), closeTo(.6, .001));
    h.server.setPlayback(603, 10); // la empezó de nuevo en otro aparato
    h.clock.advance(const Duration(hours: 1));
    await h.service.syncNow();
    expect(await fraction('1'), closeTo(.1, .001));
  });

  test('B ter: una posición ajena no rebaja lo visto aquí', () async {
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    await history
        .saveWatchHistory(historyRow('1', 1, ago(const Duration(days: 1))));
    h.server.setPlayback(603, 10);
    await h.connect();
    await h.service.decideUpload(send: true);
    h.clock.advance(const Duration(hours: 1));
    await h.service.syncNow();
    expect(await fraction('1'), 1);
    expect(plays(), {'m:603'});
  });

  test('F bis: tras decir «Enviar», otro lote grande vuelve a preguntar',
      () async {
    Future<void> old(int from, int to) async {
      for (var i = from; i <= to; i++) {
        await seedMovie(db, '$i', 'Peli $i', tmdb: 1000 + i);
        await history
            .saveWatchHistory(historyRow('$i', 1, ago(Duration(days: 40 + i))));
      }
    }

    await old(1, 2);
    await h.connect();
    await h.service.decideUpload(send: true);
    expect(h.server.plays.length, 2);
    await old(3, 30);
    await h.service.syncNow();
    expect(h.server.plays.length, 2);
    expect(h.service.plan.watched, 28);
    // Lo que se ve ahora no espera a esa respuesta.
    h.clock.advance(const Duration(hours: 1));
    await seedMovie(db, '50', 'Nueva', tmdb: 2000);
    await history.saveWatchHistory(historyRow('50', 1, h.clock.value));
    await h.service.syncNow();
    expect(h.server.plays.length, 3);
    expect(h.service.plan.watched, 28);
  });

  test('F ter: tras restaurar una copia se vuelve a preguntar', () async {
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    await h.connect();
    await h.service.decideUpload(send: true);
    h.clock.advance(const Duration(days: 1));
    await history
        .saveWatchHistory(historyRow('1', 1, ago(const Duration(hours: 2))));
    await h.service.reloadAfterRestore();
    await h.service.syncNow();
    expect(h.server.plays, isEmpty);
    expect(h.service.plan.watched, 1);
  });

  test('E bis: un visto suelto posterior no estropea «Deshacer»', () async {
    for (var i = 1; i <= 3; i++) {
      await seedMovie(db, '$i', 'Peli $i', tmdb: 1000 + i);
      await history
          .saveWatchHistory(historyRow('$i', 1, ago(Duration(days: 40 + i))));
    }
    await h.connect();
    await h.service.decideUpload(send: true);
    h.clock.advance(const Duration(hours: 1));
    await seedMovie(db, '50', 'Nueva', tmdb: 2000);
    await history.saveWatchHistory(historyRow('50', 1, h.clock.value));
    await h.service.syncNow();
    expect(h.server.plays.length, 4);
    expect(h.service.undoable, 3);
    await h.service.undoLastUpload();
    expect(plays(), {'m:2000'});
  });

  test('I bis: rechazada la app, seis horas de silencio aunque se reabra',
      () async {
    await h.connect();
    h.server.unapproved = true;
    h.service.outbox.add(seen(603));
    await h.service.syncNow();
    expect(h.service.lastError, TraktErrorKind.client);
    h.server.log.clear();
    await h.service.syncNow();
    await h.service.flushOutbox();
    await h.service.scrobbleStart(ref, 1);
    await h.service.scrobbleWatched(const TraktRef.movie(13), 97, h.clock.value);
    final again = h.create();
    addTearDown(again.dispose);
    await again.load();
    await again.syncNow();
    expect(again.lastError, TraktErrorKind.client);
    expect(h.server.log, isEmpty);
    expect(h.service.pendingCount, 2, reason: 'nada se pierde');

    h.server.unapproved = false;
    await h.service.syncNow(force: true); // «Sincronizar ahora»
    expect(h.service.lastError, isNull);
    expect(plays(), {'m:603', 'm:13'});
  });

  test('G bis: una baja en cola no sobrevive a la copia restaurada', () async {
    await TmdbWishlistService.toggle(wish(1));
    h.server.addWish('movie', 1);
    await h.connect();
    h.service.outbox.add(TraktOp(
      type: TraktOpType.wishRemove,
      target: '1|movie',
      at: h.clock.value,
    ));
    await h.service.reloadAfterRestore();
    await h.service.syncNow();
    expect(h.server.watchlist.length, 1);
  });

  test('H bis: si Trakt no guarda las pausas altas, no se insiste', () async {
    await seedMovie(db, '1', 'The Matrix', tmdb: 603);
    h.server.keepsHighPauses = false;
    await h.connect();
    h.clock.advance(const Duration(hours: 1));
    await history.saveWatchHistory(historyRow('1', .85, h.clock.value));
    int pauses() =>
        h.server.log.where((l) => l == 'POST /scrobble/pause').length;
    await h.service.syncNow();
    expect(pauses(), 1);
    h.clock.advance(const Duration(hours: 7));
    await h.service.syncNow();
    expect(pauses(), 1);
  });

  test('9: una copia vieja no pisa la sesión viva', () async {
    await h.connect();
    final spent = h.tokens.tokens!;
    h.clock.advance(const Duration(days: 6, hours: 12));
    await h.service.syncNow(); // renueva: la anterior queda gastada
    final live = h.tokens.tokens!;
    expect(live.refresh, isNot(spent.refresh));
    for (final restored in [spent, null]) {
      await h.tokens.write(restored);
      await h.service.reloadAfterRestore();
      expect(h.tokens.tokens!.refresh, live.refresh);
    }
    h.clock.advance(const Duration(days: 7));
    await h.service.syncNow();
    expect(h.service.isConnected, isTrue);
    expect(h.service.lastError, isNull);
  });

  test('12: un título inválido no arrastra al lote ni se repite', () async {
    await h.connect();
    h.server.poison.add(1007);
    for (var i = 1; i <= 20; i++) {
      h.service.outbox.add(seen(1000 + i, days: i));
    }
    await h.service.flushOutbox();
    expect(h.server.plays.length, 19);
    expect(plays().contains('m:1007'), isFalse);
    expect(h.service.pendingCount, 0);
    expect(h.service.store.excluded, {'m:1007'});
  });

  test('12 bis: si Trakt no acepta nada, no se descarta nada', () async {
    await h.connect();
    h.server.poison.addAll([for (var i = 1; i <= 20; i++) 1000 + i]);
    for (var i = 1; i <= 20; i++) {
      h.service.outbox.add(seen(1000 + i, days: i));
    }
    await h.service.flushOutbox();
    expect(h.service.pendingCount, 20);
    expect(h.service.store.excluded, isEmpty);
    expect(h.service.outbox.nextAttempt!.isAfter(h.clock.value), isTrue);
  });

  test('13: con el reloj de la TV atrasado no duplica ni confunde fechas',
      () async {
    const late = Duration(hours: 3);
    h.server.now = () => h.clock.value.add(late);
    await seedMovie(db, '1', 'Forrest Gump', tmdb: 13);
    await h.connect();
    h.server
      ..failTimes = 1
      ..failStatus = 502
      ..failAfterProcessing = true;
    await h.service.scrobbleWatched(ref, 97, h.clock.value);
    h.clock.advance(const Duration(minutes: 5));
    await h.service.flushOutbox();
    expect(h.server.plays.length, 1);

    // Aquí va por el 60 % hace una hora; en Trakt, 20 % hace dos.
    h.server.setPlayback(13, 20,
        at: h.server.now().subtract(const Duration(hours: 2)));
    await history.saveWatchHistory(
        historyRow('1', .6, ago(const Duration(hours: 1))));
    await h.service.syncNow();
    expect(await fraction('1'), closeTo(.6, .001));
    // Y lo que baja queda con la hora de este aparato.
    h.server.setPlayback(13, 70);
    await h.service.syncNow();
    final row = (await history.getWatchHistory('p1', '1'))!;
    expect(row.lastWatched.difference(h.clock.value).inMinutes.abs(),
        lessThan(2));
  });

  test('un aviso dudoso que Trakt fechó al empezar no se duplica', () async {
    await h.connect();
    h.server
      ..stopBackdate = const Duration(hours: 2)
      ..failTimes = 1
      ..failStatus = 502
      ..failAfterProcessing = true;
    await h.service.scrobbleWatched(ref, 97, h.clock.value);
    h.clock.advance(const Duration(minutes: 5));
    await h.service.flushOutbox();
    expect(h.server.plays.length, 1);
    expect(h.service.pendingCount, 0);
  });

  test('15: una caché con basura no deja Trakt inutilizado', () async {
    await h.connect();
    await h.disk.write('cache', {
      'remote': {
        'watched': {'m:1': 'x', 'zzz': 3},
        'playback': {
          'm:603': ['x', null, 'y'],
        },
        'titles': {
          'm:603': [3, 'mal', []],
        },
      },
      'applied': [1],
      'scanned': 4,
    });
    final again = h.create();
    addTearDown(again.dispose);
    await again.load();
    expect(again.status, TraktStatus.connected);
    await again.syncNow();
    expect(again.lastError, isNull);
  });
}
