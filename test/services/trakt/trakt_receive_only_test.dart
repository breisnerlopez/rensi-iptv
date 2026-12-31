import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/cast/cast_history_link.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/trakt/playback_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_auth.dart';
import 'package:rensi_iptv/services/trakt/trakt_client.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/trakt/watched_mark.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

TmdbSearchResult wish(int id) => TmdbSearchResult(
      id: id,
      mediaType: TmdbMediaType.movie,
      title: 'Deseo $id',
      voteAverage: 0,
    );

const matrix = TraktRef.movie(603, title: 'The Matrix', year: 1999);
const gump = TraktRef.movie(13, title: 'Forrest Gump', year: 1994);

class _Playing implements PlaybackEvents {
  final _out = StreamController<PlaybackEvent>.broadcast(sync: true);
  @override
  Stream<PlaybackEvent> get events => _out.stream;
  @override
  void dispose() => _out.close();

  /// Un título de 100 minutos.
  void tell(PlaybackEventType type, PlaybackItem item, int second,
          DateTime at) =>
      _out.add(PlaybackEvent(type, item,
          position: Duration(seconds: second),
          duration: const Duration(minutes: 100),
          at: at));
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 60));

/// «Enviar a Trakt lo que veo»: apagado, Rensi solo recibe, y encenderlo no
/// saca nada de lo de antes.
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
    PlayerState.incognito.value = false;
    PlayerState.isPlayerActive = false;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  /// Todo lo que no es leer ni conectar la cuenta.
  List<String> writes() => [
        for (final l in h.server.log)
          if (!l.startsWith('GET ') && !l.contains(' /oauth/')) l,
      ];
  Set<String> plays() => {for (final p in h.server.plays) p.key};
  Future<void> send(bool on) =>
      h.service.updateSettings(() => UserPreferences.setTraktSend(on));
  Future<void> use(bool on) =>
      h.service.updateSettings(() => UserPreferences.setTraktEnabled(on));
  Future<void> watch(String id, int tmdb, [double f = 1]) async {
    await seedMovie(db, id, 'Peli $id', tmdb: tmdb);
    h.clock.advance(const Duration(minutes: 10));
    await history.saveWatchHistory(historyRow(id, f, h.clock.value));
  }

  /// De todo: vistos, posición, deseos, avisos, marcar a mano y deshacer.
  Future<void> doEverything(String prefix, int tmdb) async {
    final s = h.service;
    await watch('$prefix-a', tmdb);
    await watch('$prefix-b', tmdb + 1, .4);
    await TmdbWishlistService.toggle(wish(tmdb + 2));
    await s.scrobbleStart(TraktRef.movie(tmdb + 3, title: 'x', year: 2000), 1);
    await s.scrobblePause(TraktRef.movie(tmdb + 3, title: 'x', year: 2000), 40,
        h.clock.value);
    await s.scrobbleWatched(
        TraktRef.movie(tmdb + 4, title: 'y', year: 2000), 99, h.clock.value);
    await s.setWatched(TraktRef.movie(tmdb + 5), true);
    await s.setWatched(TraktRef.movie(tmdb + 5), false);
    await s.syncNow(force: true);
    await s.flushOutbox();
    await s.undoLastUpload();
  }

  group('una sola compuerta', () {
    test('cerrada, ninguna escritura del cliente llega a salir', () async {
      final auth = TraktAuth(
        config: const TraktConfig(clientId: 'app'),
        httpClient: h.http.client,
        store: h.tokens,
        now: h.clock.call,
      );
      final code = await auth.requestDeviceCode();
      h.server.deviceState = 'approved';
      await auth.pollDevice(code);
      var open = false;
      final client = TraktClient(
        auth: auth,
        httpClient: h.http.client,
        mayWrite: () => open,
        delay: (d) async => h.clock.advance(d),
        elapsed: h.clock.elapsed,
        now: h.clock.call,
      );
      final calls = <String, Future<Object?> Function()>{
        for (final a in ['start', 'pause', 'stop'])
          'scrobble $a': () => client.scrobble(a, matrix, 50),
        'addHistory': () => client.addHistory([(matrix, h.clock.value)]),
        'removeHistory': () async {
          await client.removeHistory([matrix]);
          return null;
        },
        'removeHistoryIds': () async {
          await client.removeHistoryIds([1]);
          return null;
        },
        for (final add in [true, false])
          'changeWatchlist $add': () async {
            await client.changeWatchlist(
              [const TraktTitle(isShow: false, tmdb: 603, title: '')],
              add: add,
            );
            return null;
          },
      };
      for (final e in calls.entries) {
        await expectLater(
          e.value(),
          throwsA(isA<TraktException>()
              .having((x) => x.kind, 'kind', TraktErrorKind.receiveOnly)),
          reason: e.key,
        );
      }
      expect(writes(), isEmpty);
      // Las mismas llamadas, con la compuerta abierta, sí escriben: la lista de
      // arriba prueba algo.
      open = true;
      for (final call in calls.values) {
        await call();
      }
      expect(writes().length, calls.length);
    });

    test('nadie habla con la API de Trakt por otro camino', () {
      final src = File('lib/services/trakt/trakt_client.dart')
          .readAsStringSync();
      expect(RegExp(r'_http\s*\.').allMatches(src).length, 1,
          reason: 'solo TraktClient._send puede usar el cliente HTTP');
      expect(src, contains('required this.mayWrite'));
      // Toda escritura nombra su método en `_send`, y la compuerta mira a todo
      // lo que no sea GET.
      expect(src, contains("method == 'GET' ? null : await _awaitWriteSlot()"));
      expect(src, contains('if (release != null && !mayWrite())'));

      final others = [
        for (final f in Directory('lib').listSync(recursive: true))
          if (f is File &&
              f.path.endsWith('.dart') &&
              !f.path.contains('/l10n/') &&
              // Drive tiene su propia `apiBase`, la de Google.
              !f.path.startsWith('lib/services/drive/') &&
              RegExp(r'apiBase|https?://api\.trakt\.tv')
                  .hasMatch(f.readAsStringSync()))
            f.path,
      ]..sort();
      expect(others, [
        'lib/services/trakt/trakt_client.dart',
        'lib/services/trakt/trakt_endpoints.dart',
      ]);
      final auth =
          File('lib/services/trakt/trakt_auth.dart').readAsStringSync();
      expect(auth, isNot(matches(RegExp(r"'/(sync|scrobble|checkin|users)"))));
    });

    test('apagado: haga lo que haga el usuario, ni una escritura', () async {
      h.server.addPlay(278);
      h.server.addWish('movie', 13);
      await h.connect();
      await send(false);
      await doEverything('off', 7000);
      expect(writes(), isEmpty);
      expect(h.service.pendingCount, 0);
      expect(h.service.plan.isEmpty, isTrue);
      expect(h.service.lastError, isNull);
      expect(await TmdbWishlistService.getKeys(), {'13|movie', '7002|movie'},
          reason: 'recibir sí recibe');
      expect(h.service.stateOf(const TraktRef.movie(278)).watchedAt, isNotNull);
    });

    test('apagarlo a mitad de un envío corta lo que quedaba', () async {
      await h.connect();
      h.http.offline = true;
      await h.service.scrobbleWatched(matrix, 99, h.clock.value);
      h.clock.advance(const Duration(minutes: 1));
      await h.service.scrobblePause(gump, 40, h.clock.value);
      expect(h.service.pendingCount, 2);
      h.http.offline = false;
      await send(false);
      expect(h.service.pendingCount, 0);
      await h.service.syncNow();
      expect(writes(), isEmpty);
    });
  });

  group('encender no saca nada de antes', () {
    for (final (name, off, on) in [
      ('«Enviar»', () => send(false), () => send(true)),
      ('«Usar Trakt»', () => use(false), () => use(true)),
    ]) {
      test('$name apagado y encendido: solo sube lo de después', () async {
        await h.connect();
        await off();
        await doEverything('off', 7000);
        await on();
        await h.service.syncNow();
        h.clock.advance(const Duration(hours: 7));
        await h.service.syncNow();
        expect(writes(), isEmpty);
        expect(h.service.pendingCount, 0);
        expect(h.service.plan.isEmpty, isTrue,
            reason: 'ni siquiera se pregunta');

        await watch('nueva', 7100);
        await TmdbWishlistService.toggle(wish(7101));
        await h.service.syncNow();
        expect(plays(), {'m:7100'});
        expect(h.server.watchlist, [('movie', 7101)]);
      });
    }

    test('sobrevive a cerrar la app con el envío apagado', () async {
      await h.connect();
      await send(false);
      await watch('1', 7000);
      h.service.dispose();
      h.service = h.create();
      await send(true);
      await h.service.syncNow();
      expect(writes(), isEmpty);
    });

    test('un deseo quitado con el envío apagado no vuelve ni se quita allí',
        () async {
      h.server.addWish('movie', 13);
      await h.connect();
      await send(false);
      final item = (await TmdbWishlistService.getItems()).single;
      await TmdbWishlistService.remove(item);
      await h.service.syncNow();
      expect(await TmdbWishlistService.getKeys(), isEmpty);
      await send(true);
      await h.service.syncNow();
      expect(await TmdbWishlistService.getKeys(), isEmpty);
      expect(h.server.watchlist, [('movie', 13)]);
      // Añadido y quitado de nuevo, ya con el envío encendido: eso sí.
      await TmdbWishlistService.toggle(item);
      await h.service.syncNow();
      await TmdbWishlistService.remove(item);
      await h.service.syncNow();
      expect(h.server.watchlist, isEmpty);
    });

    test('seguir viendo algo empezado con el envío apagado sí se envía',
        () async {
      await h.connect();
      await send(false);
      await watch('1', 7000, .3);
      await send(true);
      h.clock.advance(const Duration(minutes: 5));
      await history.saveWatchHistory(historyRow('1', .6, h.clock.value));
      await h.service.syncNow();
      expect(h.server.playback['m:7000']!.$1, closeTo(60, .1));
    });

    test('restaurar una copia no vuelve a encender el envío', () async {
      await h.connect();
      await send(false);
      await UserPreferences.setTraktSend(true); // lo que traía la copia
      await h.service.reloadAfterRestore();
      expect(h.service.settings.send, isFalse);
      await watch('1', 7000);
      await h.service.syncNow();
      expect(writes(), isEmpty);
    });
  });

  group('dejar de enviar a mitad de un visionado', () {
    late _Playing playing;
    const item =
        PlaybackItem(playlistId: 'p1', streamId: '1', type: ContentType.vod);

    /// Conectado y con una película al 50 % como «viendo ahora».
    Future<void> watching() async {
      await seedMovie(db, '1', 'Matrix', tmdb: 603);
      await h.connect();
      playing = _Playing();
      await h.service.start(events: playing, delay: const Duration(hours: 1));
      for (var i = 0; i <= 15; i++) {
        playing.tell(PlaybackEventType.progress, item, 3000 + i, h.clock.value);
        h.clock.advance(const Duration(seconds: 1));
      }
      await _settle();
      expect(h.server.watchingNow['key'], 'm:603');
    }

    Future<void> close() async {
      playing.tell(PlaybackEventType.stopped, item, 3100, h.clock.value);
      await _settle();
    }

    test('apagar el envío, Trakt o los avisos retira «viendo ahora»', () async {
      await watching();
      for (final (off, on) in [
        (() => send(false), () => send(true)),
        (() => use(false), () => use(true)),
        (
          () => h.service.updateSettings(
              () => UserPreferences.setTraktSyncScrobble(false)),
          () => h.service.updateSettings(
              () => UserPreferences.setTraktSyncScrobble(true)),
        ),
      ]) {
        final before = writes().length;
        await off();
        expect(h.server.watchingNow, isEmpty);
        expect(writes().length, before + 1);
        expect(writes().last, contains('/scrobble/pause'));
        await close();
        expect(writes().length, before + 1, reason: 'y nada más');
        expect(plays(), isEmpty, reason: 'no cuenta como visto');
        await on();
        for (var i = 0; i <= 15; i++) {
          playing.tell(
              PlaybackEventType.progress, item, 3200 + i, h.clock.value);
          h.clock.advance(const Duration(seconds: 1));
        }
        await _settle();
        expect(h.server.watchingNow['key'], 'm:603');
      }
    });

    test('desvincular e incógnito también', () async {
      await watching();
      playing.tell(
          PlaybackEventType.progress,
          const PlaybackItem(
              playlistId: 'p1',
              streamId: '1',
              type: ContentType.vod,
              private: true),
          3020,
          h.clock.value);
      await _settle();
      expect(h.server.watchingNow, isEmpty);
      await close();
      for (var i = 0; i <= 15; i++) {
        playing.tell(PlaybackEventType.progress, item, 3200 + i, h.clock.value);
        h.clock.advance(const Duration(seconds: 1));
      }
      await _settle();
      expect(h.server.watchingNow, isNotEmpty);
      await h.service.disconnect();
      expect(h.server.watchingNow, isEmpty);
      expect(plays(), isEmpty);
    });

    test('sin red se apaga igual y no queda nada en cola', () async {
      await watching();
      final before = writes().length;
      h.http.offline = true;
      await send(false);
      h.http.offline = false;
      await close();
      await h.service.syncNow();
      expect(h.service.settings.send, isFalse);
      expect(h.service.store.outbox, isEmpty);
      expect(writes().length, before);
    });

    test('si Trakt no contesta, la compuerta se cierra sin esperarlo',
        () async {
      await watching();
      final was = TraktService.leaveTimeout;
      TraktService.leaveTimeout = const Duration(milliseconds: 30);
      addTearDown(() => TraktService.leaveTimeout = was);
      h.http.latency = const Duration(milliseconds: 300);
      final clock = Stopwatch()..start();
      await send(false);
      expect(clock.elapsedMilliseconds, lessThan(250));
      expect(h.service.client.mayWrite(), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
  });

  group('lo que se vio en otro aparato', () {
    Future<void> receive(String id, int tmdb, {double f = 1}) async {
      await seedMovie(db, id, 'Peli $id', tmdb: tmdb);
      h.clock.advance(const Duration(minutes: 10));
      // Como la sincronización y la copia: se avisa y luego se guarda.
      HistoryReceived([(playlistId: 'p1', at: h.clock.value)]).emit();
      await history.saveWatchHistory(historyRow(id, f, h.clock.value));
      await _settle();
    }

    test('no se reenvía, ni tras reabrir; si se vuelve a ver aquí, sí',
        () async {
      await h.connect();
      await h.service.start(delay: const Duration(hours: 1));
      await receive('1', 7001);
      await receive('2', 7002, f: .4);
      await watch('3', 7003);
      await h.service.syncNow();
      expect(plays(), {'m:7003'});
      expect(writes().where((w) => w.contains('/scrobble/')), isEmpty);
      expect(h.service.plan.isEmpty, isTrue);

      final reopened = h.create();
      addTearDown(reopened.dispose);
      await reopened.load();
      h.clock.advance(const Duration(hours: 7));
      await reopened.syncNow();
      expect(plays(), {'m:7003'});

      h.clock.advance(const Duration(days: 1));
      await history.saveWatchHistory(historyRow('1', 1, h.clock.value));
      await reopened.syncNow();
      expect(plays(), {'m:7003', 'm:7001'});
    });

    /// Lo que llega del otro extremo del casting.
    Future<void> cast(String id, double f, {String? to}) async {
      h.clock.advance(const Duration(minutes: 10));
      await mergeAndReplyHistorySync(
          history,
          'movil',
          [
            HistorySyncItem(
              streamId: id,
              posMs: (6000000 * f).round(),
              durMs: 6000000,
              contentTypeIndex: ContentType.vod.index,
              lastWatchedMs: h.clock.value.millisecondsSinceEpoch,
            ),
          ],
          playlistId: to);
      await _settle();
    }

    test('por casting tampoco: ni visto ni posición', () async {
      await h.connect();
      await h.service.start(delay: const Duration(hours: 1));
      await seedMovie(db, '1', 'Peli 1', tmdb: 7001);
      await seedMovie(db, '2', 'Peli 2', tmdb: 7002);
      await cast('1', 1, to: 'p1');
      await cast('2', .4, to: 'p1');
      await watch('3', 7003);
      await h.service.syncNow();
      expect(plays(), {'m:7003'});
      expect(writes().where((w) => w.contains('/scrobble/')), isEmpty);
      expect(h.service.plan.isEmpty, isTrue);
      h.clock.advance(const Duration(days: 1));
      await history.saveWatchHistory(historyRow('1', 1, h.clock.value));
      await h.service.syncNow();
      expect(plays(), {'m:7003', 'm:7001'}, reason: 'vista aquí después');
    });

    test('al pasar de la partición del casting a la lista real, igual',
        () async {
      await h.connect();
      await h.service.start(delay: const Duration(hours: 1));
      await seedMovie(db, '1', 'Peli 1', tmdb: 7001);
      await seedMovie(db, '2', 'Peli 2', tmdb: 7002);
      await cast('1', 1);
      // Esta sí se vio en este aparato, enviada por el teléfono.
      h.clock.advance(const Duration(minutes: 10));
      await history.saveWatchHistory(
          historyRow('2', 1, h.clock.value, playlist: '__cast__:movil'));
      await migrateCastPartition(history, 'movil', 'p1');
      await _settle();
      await h.service.syncNow();
      expect(plays(), {'m:7002'});
    });

    test('al vincular después tampoco se ofrece enviarlo', () async {
      await h.service.start(delay: const Duration(hours: 1));
      await receive('1', 7001);
      await watch('3', 7003);
      await h.connect();
      expect(h.service.plan.ops.map((o) => o.target), ['m:7003']);
    });
  });

  group('al actualizar desde una versión sin el ajuste', () {
    /// Reabre la app con el estado como lo dejaba la versión anterior.
    Future<void> reopenAsOld() async {
      await h.service.store.save();
      final old = (await h.disk.read('state'))!
        ..remove('sending')
        ..remove('sendFrom');
      await h.disk.write('state', old);
      h.service.dispose();
      h.service = h.create();
      await h.service.load();
    }

    Future<void> withQueue() async {
      await h.connect();
      h.http.offline = true;
      await watch('1', 603);
      await h.service.scrobbleWatched(matrix, 99, h.clock.value);
      await h.service.scrobbleWatched(gump, 99, h.clock.value);
      h.http.offline = false;
      await reopenAsOld();
    }

    // En la 2.24.0 el interruptor era «Registrar lo que veo», y `trakt_send`
    // no existía.
    for (final scrobble in [false, true]) {
      test('preferencias de la 2.24.0 con el registro '
          '${scrobble ? 'encendido: envía' : 'apagado: solo recibe'}',
          () async {
        await h.connect();
        SharedPreferences.setMockInitialValues({
          'trakt_enabled': true,
          'trakt_sync_scrobble': scrobble,
        });
        await reopenAsOld();
        expect(h.service.settings.send, scrobble);
        expect(await UserPreferences.getTraktSend(), scrobble);
        await h.service.start(delay: const Duration(hours: 1));
        h.server.log.clear();

        await seedMovie(db, 'f', 'Favorita', tmdb: 550);
        await db.insertFavorite(Favorite(
          id: 'f',
          playlistId: 'p1',
          contentType: ContentType.vod,
          streamId: 'f',
          name: 'Favorita',
          createdAt: h.clock.value,
          updatedAt: h.clock.value,
        ));
        h.clock.advance(const Duration(minutes: 1));
        await seedMovie(db, 'm', 'Marcada', tmdb: 603);
        final row = historyRow('m', 1, h.clock.value);
        await history.saveWatchHistory(row);
        WatchedMark(watched: [row]).emit();
        await _settle();
        await h.service.syncNow();
        if (scrobble) {
          expect(h.server.watchlist, [('movie', 550)]);
          expect(plays(), {'m:603'});
          return;
        }
        await doEverything('z', 700);
        expect(writes(), isEmpty);
        expect(h.service.pendingCount, 0);
        // Y sigue así al volver a abrir la app.
        h.service.dispose();
        h.service = h.create();
        await h.service.syncNow();
        expect(h.service.settings.send, isFalse);
        expect(writes(), isEmpty);
        // Encenderlo a mano se respeta, con el registro aún apagado.
        await send(true);
        h.service.dispose();
        h.service = h.create();
        await h.service.load();
        expect(h.service.settings.send, isTrue);
      });
    }

    test('instalación nueva: envía de fábrica', () async {
      await h.connect();
      expect(h.service.settings.send, isTrue);
      expect(h.service.settings.scrobble, isTrue);
    });

    test('la cola espera la respuesta: nada sale mientras tanto', () async {
      await withQueue();
      expect(h.service.heldCount, 2);
      h.clock.advance(const Duration(hours: 1));
      await h.service.syncNow();
      expect(writes(), isEmpty);
      // Tampoco se olvida al cerrar.
      h.service.dispose();
      h.service = h.create();
      await h.service.load();
      expect(h.service.heldCount, 2);
    });

    test('Enviar la envía', () async {
      await withQueue();
      await h.service.answerHeld(send: true);
      expect(plays(), {'m:603', 'm:13'});
      expect(h.service.heldCount, 0);
    });

    test('Descartar la olvida para siempre', () async {
      await withQueue();
      await h.service.answerHeld(send: false);
      h.clock.advance(const Duration(hours: 1));
      await h.service.syncNow();
      expect(writes(), isEmpty);
      expect(h.service.heldCount, 0);
      expect(await history.getWatchHistory('p1', '1'), isNotNull,
          reason: 'aquí sigue');
    });

    /// Vinculado en la 2.24.0 con algo ya en el aparato, y contestado.
    Future<void> linkedIn2240({
      required bool downloadOnly,
      required bool scrobble,
    }) async {
      await watch('viejo', 7000, .4);
      h.clock.advance(const Duration(minutes: 1));
      await h.connect();
      await h.service.decideUpload(send: !downloadOnly);
      SharedPreferences.setMockInitialValues({
        'trakt_enabled': true,
        'trakt_sync_scrobble': scrobble,
        'trakt_sync_history': true,
        'trakt_sync_progress': true,
        'trakt_sync_watchlist': true,
      });
    }

    for (final downloadOnly in [true, false]) {
      for (final scrobble in [true, false]) {
        test('«${downloadOnly ? 'Solo descargar' : 'Enviar'}» con el registro '
            '${scrobble ? 'encendido: envía lo nuevo' : 'apagado: solo recibe'}',
            () async {
          await linkedIn2240(downloadOnly: downloadOnly, scrobble: scrobble);
          await reopenAsOld();
          expect(h.service.settings.send, scrobble);
          expect(h.service.asksSendOff, isFalse);
          h.server.log.clear();
          await watch('nuevo', 7001);
          await h.service.syncNow();
          expect(plays(), scrobble ? {'m:7001'} : isEmpty);
          if (!scrobble) expect(writes(), isEmpty);
          expect(h.server.playback.containsKey('m:7000'), !downloadOnly,
              reason: 'lo que ya había, según lo elegido');
        });
      }
    }

    group('quien ya abrió la 2.24.1', () {
      Future<void> reopen() async {
        h.service.dispose();
        h.service = h.create();
        await h.service.load();
      }

      /// Lo que dejó: sin la marca nueva.
      Future<void> as2241() async {
        await h.service.store.save();
        await h.disk.write(
            'state', (await h.disk.read('state'))!..remove('askSendOff'));
        await reopen();
      }

      /// Su adopción apagaba el envío a quien eligió «Solo descargar».
      Future<void> turnedOff() async {
        await linkedIn2240(downloadOnly: true, scrobble: true);
        await UserPreferences.setTraktSend(false);
        h.service.store.sending = false;
        await as2241();
      }

      test('apagado por ella: no se enciende solo y se pregunta una vez',
          () async {
        await turnedOff();
        expect(h.service.settings.send, isFalse);
        expect(h.service.asksSendOff, isTrue);
        h.server.log.clear();
        await watch('entre', 7001);
        await h.service.syncNow();
        expect(writes(), isEmpty);
        await reopen();
        expect(h.service.asksSendOff, isTrue, reason: 'sin contestar, sigue');

        await h.service.answerSendOff(turnOn: true);
        expect(h.service.settings.send, isTrue);
        expect(h.service.asksSendOff, isFalse);
        await watch('nuevo', 7002);
        await h.service.syncNow();
        expect(plays(), {'m:7002'}, reason: 'nada de lo de antes');
      });

      test('«Dejarlo apagado» se respeta y no se repite', () async {
        await turnedOff();
        await h.service.answerSendOff(turnOn: false);
        await reopen();
        expect(h.service.settings.send, isFalse);
        expect(h.service.asksSendOff, isFalse);
      });

      test('encenderlo y apagarlo en Ajustes también contesta', () async {
        await turnedOff();
        await send(true);
        await send(false);
        await reopen();
        expect(h.service.asksSendOff, isFalse);
      });

      test('apagado a mano: nunca se enciende', () async {
        // Eligió enviar y luego lo apagó: no pudo ser la versión.
        await linkedIn2240(downloadOnly: false, scrobble: true);
        await send(false);
        await as2241();
        expect(h.service.settings.send, isFalse);
        expect(h.service.asksSendOff, isFalse);

        // Con «Solo descargar» su estado es igual al del fallo: se pregunta,
        // pero sigue apagado.
        h.service.store.decision = TraktUploadDecision.downloadOnly;
        await as2241();
        expect(h.service.asksSendOff, isTrue);
        h.server.log.clear();
        await doEverything('q', 7100);
        expect(h.service.settings.send, isFalse);
        expect(writes(), isEmpty);
      });

      test('con el registro apagado no se pregunta', () async {
        await linkedIn2240(downloadOnly: true, scrobble: false);
        await UserPreferences.setTraktSend(false);
        h.service.store.sending = false;
        await as2241();
        expect(h.service.settings.send, isFalse);
        expect(h.service.asksSendOff, isFalse);
      });
    });

    test('vinculado ya con esta versión, «Solo recibir» no se cuestiona',
        () async {
      await h.connect();
      await h.service.decideUpload(send: false, receiveOnly: true);
      h.service.dispose();
      h.service = h.create();
      await h.service.load();
      expect(h.service.settings.send, isFalse);
      expect(h.service.asksSendOff, isFalse);
    });

    test('sin cola ni «Solo descargar» todo sigue igual', () async {
      await h.connect();
      await reopenAsOld();
      expect(h.service.heldCount, 0);
      await watch('1', 7000);
      await h.service.syncNow();
      expect(plays(), {'m:7000'});
    });
  });

  group('la pregunta al vincular', () {
    Future<void> linked() async {
      await watch('1', 7000);
      h.clock.advance(const Duration(minutes: 1));
      await h.connect();
      expect(h.service.plan.watched, 1);
    }

    test('«Solo recibir» apaga el ajuste y no envía ni lo nuevo', () async {
      await linked();
      await h.service.decideUpload(send: false, receiveOnly: true);
      expect(await UserPreferences.getTraktSend(), isFalse);
      await watch('2', 7001);
      await h.service.syncNow();
      expect(writes(), isEmpty);
    });

    test('«Solo lo nuevo» lo deja encendido', () async {
      await linked();
      await h.service.decideUpload(send: false);
      expect(await UserPreferences.getTraktSend(), isTrue);
      await watch('2', 7001);
      await h.service.syncNow();
      expect(plays(), {'m:7001'});
    });

    test('«Enviar todo» lo deja encendido', () async {
      await linked();
      await h.service.decideUpload(send: true);
      await watch('2', 7001);
      await h.service.syncNow();
      expect(plays(), {'m:7000', 'm:7001'});
    });
  });

  test('incógnito: ni se guarda ni se envía, aun con el envío encendido',
      () async {
    AppState.currentPlaylist = Playlist(
      id: 'p1',
      name: 'Lista',
      type: PlaylistType.xtream,
      url: 'http://127.0.0.1',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );
    addTearDown(() => AppState.currentPlaylist = null);
    await seedMovie(db, '1', 'The Matrix (1999)', tmdb: 603);
    await h.connect();
    await h.service.start(
      delay: Duration.zero,
      events: LegacyPlaybackEvents(
        now: h.clock.call,
        elapsed: h.clock.elapsed,
        tick: const Duration(milliseconds: 20),
      ),
    );
    Future<void> play() async {
      final bus = EventBus();
      bus.emit(
          'player_content_item',
          ContentItem('1', 'The Matrix', '', ContentType.vod));
      for (var s = 5900; s <= 5920; s++) {
        bus.emit('cast_player_position',
            <String, dynamic>{'pos': s * 1000, 'dur': 6000 * 1000});
        await Future<void>.delayed(Duration.zero);
        h.clock.advance(const Duration(seconds: 1));
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      PlayerState.isPlayerActive = false;
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }

    PlayerState.incognito.value = true;
    PlayerState.isPlayerActive = true;
    await play();
    expect(writes(), isEmpty);
    expect(h.service.pendingCount, 0);
    expect(await history.getAllWatchHistory(), isEmpty);

    // Lo mismo sin incógnito sí sale: la prueba de arriba mira algo.
    PlayerState.incognito.value = false;
    PlayerState.isPlayerActive = true;
    await play();
    expect(writes(), isNotEmpty);
  });

  group('lo que se recibe casa con el catálogo', () {
    Future<double?> fraction(String id) async {
      final r = await history.getWatchHistory('p1', id);
      return r == null
          ? null
          : r.watchDuration!.inMilliseconds / r.totalDuration!.inMilliseconds;
    }

    setUp(() => SharedPreferences.setMockInitialValues({'trakt_send': false}));

    test('por id de TMDb y por título y año, solo recibiendo', () async {
      await seedMovie(db, '1', 'Otra cosa', tmdb: 603);
      await seedMovie(db, '2', 'Forrest Gump (1994) 4K');
      await seedSeries(db, 's', 'Dark', tmdb: 70523, episodes: 2);
      final at = h.clock.value.subtract(const Duration(days: 1));
      h.server
        ..addPlay(603, at: at)
        ..setPlayback(13, 40, at: at)
        ..addPlay(70523, season: 1, number: 2, at: at)
        ..addWish('movie', 278);
      await h.connect();
      expect(await fraction('1'), 1);
      expect(await fraction('2'), closeTo(.4, .001));
      expect(await fraction('s-e2'), 1);
      expect(await TmdbWishlistService.getKeys(), {'278|movie'});
      expect(h.service.received, 4);
      expect(h.service.matched, 3);
      expect(writes(), isEmpty);
    });

    test('catálogo cargado DESPUÉS de sincronizar: casa sin esperar', () async {
      final at = h.clock.value.subtract(const Duration(days: 1));
      h.server
        ..addPlay(603, at: at)
        ..addPlay(13, at: at)
        ..addWish('movie', 278);
      await h.connect();
      expect((h.service.received, h.service.matched), (3, 0));
      // Reabrir: lo buscado en balde no debe darse por hecho.
      h.service.dispose();
      h.service = h.create();
      await seedMovie(db, '1', 'Matrix', tmdb: 603);
      await seedMovie(db, '2', 'Forrest Gump (1994)');
      await seedMovie(db, '3', 'The Shawshank Redemption (1994)');
      // En Trakt no ha cambiado nada: aun así hay que volver a buscar.
      await h.service.syncNow();
      expect(await fraction('1'), 1);
      expect(await fraction('2'), 1);
      expect(h.service.matched, 3);
    });

    test('aviso de catálogo nuevo: se reaplica sin red', () async {
      final at = h.clock.value.subtract(const Duration(days: 1));
      h.server.addPlay(13, at: at);
      await h.connect();
      await h.service.start(delay: const Duration(days: 1));
      await seedMovie(db, '2', 'Forrest Gump (1994)');
      h.http.offline = true;
      EventBus().emit('catalogue_changed', null);
      await Future<void>.delayed(const Duration(milliseconds: 2600));
      expect(await fraction('2'), 1);
      expect(h.service.matched, 1);
    });

    test('lista M3U: películas y episodios por título y año', () async {
      Future<void> item(String id, String name, int type) =>
          db.customStatement(
            'INSERT INTO m3u_items (id, playlist_id, url, name, content_type) '
            "VALUES (?, 'p1', ?, ?, ?)",
            [id, 'http://m/$id', name, type],
          );
      await item('v1', 'Forrest Gump (1994)', ContentType.vod.index);
      await item('e1', 'Dark S01E01', ContentType.series.index);
      await db.customStatement(
          "INSERT INTO m3u_series (playlist_id, series_id, name) "
          "VALUES ('p1', 'sm', 'Dark (2017)')");
      await db.customStatement(
          'INSERT INTO m3u_episodes (playlist_id, series_id, season_number, '
          "episode_number, name, url) VALUES ('p1', 'sm', 1, 1, 'Uno', "
          "'http://m/e1')");
      final at = h.clock.value.subtract(const Duration(days: 1));
      h.server
        ..addPlay(13, at: at)
        ..addPlay(70523, season: 1, number: 1, at: at);
      await h.connect();
      expect(await fraction('v1'), 1);
      expect(await fraction('e1'), 1);
      expect((h.service.received, h.service.matched), (2, 2));
    });
  });

  test('la cola no admite nada anterior a encender, lo pida quien lo pida',
      () async {
    await h.connect();
    await send(false);
    final before = h.clock.value;
    h.clock.advance(const Duration(hours: 1));
    await send(true);
    TraktOp op(DateTime at) =>
        TraktOp(type: TraktOpType.history, target: 'm:603', at: at);
    h.service.outbox.add(op(before));
    expect(h.service.pendingCount, 0);
    h.clock.advance(const Duration(minutes: 1));
    h.service.outbox.add(op(h.clock.value));
    expect(h.service.pendingCount, 1);
  });
}
