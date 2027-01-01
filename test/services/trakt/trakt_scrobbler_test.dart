import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/playback_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_scrobbler.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

class _Events implements PlaybackEvents {
  final out = StreamController<PlaybackEvent>.broadcast(sync: true);
  @override
  Stream<PlaybackEvent> get events => out.stream;
  @override
  void dispose() => out.close();
}

class _Sink implements TraktScrobbleSink {
  final log = <String>[];
  @override
  Future<TraktRef?> identify(PlaybackItem item) async =>
      item.streamId == 'raro' ? null : const TraktRef.movie(603);
  @override
  Future<void> scrobbleStart(TraktRef r, double p) async =>
      log.add('start ${p.round()}');
  @override
  Future<void> scrobblePause(TraktRef r, double p, DateTime at) async =>
      log.add('pause ${p.round()}');
  @override
  Future<void> scrobbleWatched(TraktRef r, double p, DateTime at) async =>
      log.add('watched ${p.round()}');
  @override
  Future<void> scrobbleLeave(TraktRef r, double p) async =>
      log.add('leave ${p.round()}');
}

/// Guion de reproducción de un título de 100 minutos, con reloj falso.
class _Player {
  _Player(this.async, this.events);
  final FakeAsync async;
  final _Events events;
  final t0 = DateTime(2026);
  PlaybackItem item = const PlaybackItem(
      playlistId: 'p', streamId: '1', type: ContentType.vod);
  Duration pos = Duration.zero;

  void emit(PlaybackEventType type) {
    events.out.add(PlaybackEvent(
      type,
      item,
      position: pos,
      duration: const Duration(minutes: 100),
      at: t0.add(async.elapsed),
    ));
    async.flushMicrotasks();
  }

  void open([double fraction = 0]) {
    pos = const Duration(minutes: 100) * fraction;
    emit(PlaybackEventType.started);
  }

  void play(int seconds) {
    for (var i = 0; i <= seconds; i++) {
      emit(PlaybackEventType.progress);
      if (i == seconds) break;
      async.elapse(const Duration(seconds: 1));
      pos += const Duration(seconds: 1);
    }
  }

  void seek(double fraction) {
    pos = const Duration(minutes: 100) * fraction;
    emit(PlaybackEventType.progress);
  }
}

void main() {
  void script(String name, List<String> want, void Function(_Player) run) {
    test(name, () {
      fakeAsync((async) {
        final events = _Events();
        final sink = _Sink();
        final s = TraktScrobbler(events: events, sink: sink);
        run(_Player(async, events));
        async.flushMicrotasks();
        expect(sink.log, want);
        s.dispose();
      });
    });
  }

  group('registro', () {
    script('menos de 10 s no cuenta', [], (p) {
      p
        ..open()
        ..play(8)
        ..emit(PlaybackEventType.stopped);
    });

    script('saltar con el mando no es ver', [], (p) {
      p
        ..open()
        ..play(2)
        ..seek(.5)
        ..seek(.96)
        ..emit(PlaybackEventType.stopped);
    });

    script('salir a medias envía pausa, no visto', ['start 50', 'pause 50'],
        (p) {
      p
        ..open(.5)
        ..play(20)
        ..emit(PlaybackEventType.stopped);
    });

    script('el 85 % es pausa: Trakt lo daría por visto con stop',
        ['start 85', 'pause 85'], (p) {
      p
        ..open(.85)
        ..play(20)
        ..emit(PlaybackEventType.stopped);
    });

    script('salir con el 95 % o más es visto', ['start 95', 'watched 95'], (p) {
      p
        ..open(.95)
        ..play(20)
        ..emit(PlaybackEventType.stopped);
    });

    script('terminar solo cuenta una vez', ['start 99', 'watched 100'], (p) {
      p
        ..open(.99)
        ..play(30)
        ..emit(PlaybackEventType.completed)
        ..emit(PlaybackEventType.progress)
        ..emit(PlaybackEventType.stopped);
    });

    script('un corte del servidor no es el final', ['start 30', 'pause 30'],
        (p) {
      p
        ..open(.3)
        ..play(20);
      // El motor puede saltar al final antes de decir «fin».
      p
        ..seek(1)
        ..emit(PlaybackEventType.completed);
    });

    // Lo que recibía Trakt cuando un corte hacía pasar al episodio siguiente.
    script('un corte seguido del episodio siguiente: pausa, nunca visto',
        ['start 55', 'pause 55', 'start 0'], (p) {
      p
        ..open(.55)
        ..play(20)
        ..emit(PlaybackEventType.completed);
      p.item = const PlaybackItem(
          playlistId: 'p', streamId: '2', type: ContentType.vod);
      p
        ..open()
        ..play(20);
    });

    script('saltar casi al final y salir tampoco es verlo',
        ['start 30', 'pause 30'], (p) {
      p
        ..open(.3)
        ..play(20)
        ..seek(.97)
        ..emit(PlaybackEventType.stopped);
    });

    script('pausa corta no avisa', ['start 30', 'pause 31'], (p) {
      p
        ..open(.3)
        ..play(20)
        ..emit(PlaybackEventType.paused);
      p.async.elapse(const Duration(seconds: 20));
      p
        ..play(30)
        ..emit(PlaybackEventType.stopped);
    });

    script('pausa larga avisa, reanudar también, y salir en pausa no repite',
        ['start 30', 'pause 30', 'start 30', 'pause 31'], (p) {
      p
        ..open(.3)
        ..play(12)
        ..emit(PlaybackEventType.paused);
      p.async.elapse(const Duration(minutes: 5));
      p
        ..play(30)
        ..emit(PlaybackEventType.paused);
      p.async.elapse(const Duration(minutes: 5));
      p.emit(PlaybackEventType.stopped);
    });

    script('siguiente episodio: cierra uno y abre otro',
        ['start 97', 'watched 97', 'start 0'], (p) {
      p
        ..open(.97)
        ..play(15);
      p.item = const PlaybackItem(
          playlistId: 'p', streamId: '2', type: ContentType.series);
      p
        ..open()
        ..play(15);
    });

    script('incógnito a mitad: se retira el aviso y no se cuenta más',
        ['start 50', 'leave 50'], (p) {
      p
        ..open(.5)
        ..play(15);
      p.item = const PlaybackItem(
          playlistId: 'p',
          streamId: '1',
          type: ContentType.vod,
          private: true);
      p
        ..emit(PlaybackEventType.progress)
        ..play(20)
        ..seek(.99)
        ..play(20)
        ..emit(PlaybackEventType.stopped);
    });

    script('ni directo, ni privado, ni sin identificar', [], (p) {
      for (final i in const [
        PlaybackItem(
            playlistId: 'p', streamId: '1', type: ContentType.liveStream),
        PlaybackItem(
            playlistId: 'p',
            streamId: '2',
            type: ContentType.vod,
            private: true),
        PlaybackItem(playlistId: 'p', streamId: 'raro', type: ContentType.vod),
      ]) {
        p.item = i;
        p
          ..open(.5)
          ..play(20)
          ..emit(PlaybackEventType.stopped);
      }
    });
  });

  group('adaptador del reproductor actual', () {
    late AppDatabase db;
    late TraktHarness h;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      TraktConfig.debugClientId = 'app';
      db = createTestDatabase();
      getIt.registerSingleton<AppDatabase>(db);
      AppState.currentPlaylist = Playlist(
        id: 'p1',
        name: 'Lista',
        type: PlaylistType.xtream,
        url: 'http://127.0.0.1',
        username: 'u',
        password: 'p',
        createdAt: DateTime(2026),
      );
      h = TraktHarness(db: db);
      await seedSeries(db, 's1', 'Juego de tronos', tmdb: 1399, episodes: 3);
      await h.connect();
      PlayerState.isPlayerActive = true;
    });

    tearDown(() async {
      PlayerState.isPlayerActive = false;
      AppState.currentPlaylist = null;
      TraktConfig.debugClientId = null;
      h.service.dispose();
      await getIt.reset();
      await db.close();
    });

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 80));

    ContentItem episode(int n) => ContentItem(
          's1-e$n',
          'Episodio $n',
          '',
          ContentType.series,
          season: 1,
          seriesId: 's1',
        );

    test('TV: ver un episodio llega a Trakt una sola vez', () async {
      await h.service.start(
        delay: Duration.zero,
        events: LegacyPlaybackEvents(
          now: h.clock.call,
          elapsed: h.clock.elapsed,
          tick: const Duration(milliseconds: 20),
        ),
      );
      final bus = EventBus();
      bus.emit('player_content_item', episode(1));
      Future<void> play(int from, int to) async {
        for (var s = from; s <= to; s++) {
          bus.emit('cast_player_position',
              <String, dynamic>{'pos': s * 1000, 'dur': 3000 * 1000});
          // Que llegue antes de mover el reloj, como en la realidad.
          await Future<void>.delayed(Duration.zero);
          h.clock.advance(const Duration(seconds: 1));
        }
        await settle();
      }

      await play(2900, 2920);
      expect(h.server.watchingNow['key'], 'e:1399:1:1');
      PlayerState.isPlayerActive = false; // se cierra el reproductor
      await settle();
      expect(h.server.plays.map((p) => p.key), ['e:1399:1:1']);

      // El historial local también lo tiene; sincronizar no lo repite.
      await WatchHistoryService().saveWatchHistory(
          historyRow('s1-e1', .98, h.clock.value, episode: true));
      await h.service.syncNow();
      await h.service.decideUpload(send: true);
      await h.service.syncNow();
      expect(h.server.plays.length, 1);
    });

    test('móvil: la posición sale del historial', () async {
      await h.service.start(
        delay: Duration.zero,
        events: LegacyPlaybackEvents(
          now: h.clock.call,
          elapsed: h.clock.elapsed,
          tick: const Duration(milliseconds: 20),
        ),
      );
      final bus = EventBus();
      bus.emit('player_content_item', episode(2));
      for (final f in [.40, .41, .42]) {
        await WatchHistoryService().saveWatchHistory(
          historyRow('s1-e2', f, h.clock.value,
              episode: true, total: const Duration(minutes: 50)),
        );
        bus.emit('history_changed', null);
        await settle();
        h.clock.advance(const Duration(seconds: 30));
      }
      expect(h.server.watchingNow['key'], 'e:1399:1:2');
      PlayerState.isPlayerActive = false;
      await settle();
      expect(h.server.playback['e:1399:1:2']!.$1, closeTo(42, .1));
      expect(h.server.plays, isEmpty);
    });

    test('con el registro apagado no se envía nada', () async {
      SharedPreferences.setMockInitialValues({'trakt_sync_scrobble': false});
      await h.service.updateSettings(() async {});
      expect(
        await h.service.identify(const PlaybackItem(
            playlistId: 'p1', streamId: 's1-e1', type: ContentType.series)),
        isNull,
      );
    });
  });
}
