import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/playback_events.dart';
import 'package:rensi_iptv/services/trakt/trakt_cast.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

class _Local implements PlaybackEvents {
  final out = StreamController<PlaybackEvent>.broadcast(sync: true);
  @override
  Stream<PlaybackEvent> get events => out.stream;
  @override
  void dispose() => out.close();
}

class _Cast implements TraktCastSource {
  final out = StreamController<TraktCastEvent>.broadcast(sync: true);
  @override
  Stream<TraktCastEvent> get events => out.stream;
  @override
  bool receiving = false;
  @override
  bool Function() isConnected = () => false;
}

void main() {
  late AppDatabase db;
  late TraktHarness h;
  late _Local local;
  late _Cast cast;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    TraktConfig.debugClientId = 'app';
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    await seedMovie(db, '1', 'The Matrix (1999)', tmdb: 603);
    h = TraktHarness(db: db);
    await h.connect();
    local = _Local();
    cast = _Cast();
    await h.service.start(events: local, cast: cast, delay: Duration.zero);
  });

  tearDown(() async {
    TraktConfig.debugClientId = null;
    h.service.dispose();
    await getIt.reset();
    await db.close();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  void send(
    TraktCastEventType type,
    int percent, {
    bool reports = true,
    bool here = false,
    String contentType = 'vod',
    Duration ago = Duration.zero,
  }) =>
      cast.out.add(TraktCastEvent(
        type: type,
        streamId: '1',
        contentType: contentType,
        playlistId: 'p1',
        position: Duration(minutes: percent),
        duration: const Duration(minutes: 100),
        at: h.clock.value.subtract(ago),
        reports: reports,
        onThisDevice: here,
      ));

  /// Los avisos genéricos del reproductor sobre el mismo título.
  void watchLocally(int fromPercent) {
    for (var i = 0; i <= 15; i++) {
      local.out.add(PlaybackEvent(
        i == 0 ? PlaybackEventType.started : PlaybackEventType.progress,
        const PlaybackItem(
            playlistId: 'p1', streamId: '1', type: ContentType.vod),
        position: Duration(minutes: fromPercent, seconds: i),
        duration: const Duration(minutes: 100),
        at: h.clock.value.add(Duration(seconds: i)),
      ));
    }
  }

  test('anuncia si puede registrar', () async {
    expect(cast.isConnected(), isTrue);
    await h.service.disconnect();
    expect(cast.isConnected(), isFalse);
  });

  test('TV: solo cuenta el casting, no el reproductor que lo muestra',
      () async {
    cast.receiving = true;
    watchLocally(30);
    await settle();
    expect(h.server.watchingNow, isEmpty);
    send(TraktCastEventType.started, 96, here: true);
    for (var i = 0; i < 4; i++) {
      send(TraktCastEventType.playing, 96 + i, here: true);
      h.clock.advance(const Duration(minutes: 1));
    }
    send(TraktCastEventType.completed, 99, here: true);
    await settle();
    expect(h.server.plays.map((p) => p.key), ['m:603']);
  });

  test('TV: el aviso del reproductor que llega tras cerrar no cuenta otra vez',
      () async {
    PlaybackEvent aviso(PlaybackEventType type) => PlaybackEvent(
          type,
          const PlaybackItem(
              playlistId: 'p1', streamId: '1', type: ContentType.vod),
          position: const Duration(minutes: 40),
          duration: const Duration(minutes: 100),
          at: h.clock.value,
        );
    final got = <PlaybackEventType>[];
    final inner = _Local();
    final both = CastAwarePlaybackEvents(inner, cast);
    both.events.listen((e) => got.add(e.type));
    addTearDown(both.dispose);
    cast.receiving = true;
    inner.out.add(aviso(PlaybackEventType.started));
    cast.receiving = false;
    inner.out.add(aviso(PlaybackEventType.progress));
    inner.out.add(aviso(PlaybackEventType.stopped));
    expect(got, isEmpty);
    inner.out.add(aviso(PlaybackEventType.started)); // abierto a mano después
    expect(got, [PlaybackEventType.started]);
  });

  test('teléfono: el final que contó la TV hace horas lleva su hora', () async {
    send(TraktCastEventType.completed, 98, ago: const Duration(hours: 3));
    send(TraktCastEventType.completed, 98, ago: const Duration(hours: 3));
    await settle();
    final p = h.server.plays.single;
    expect(p.at.toLocal(), h.clock.value.subtract(const Duration(hours: 3)));
  });

  test('teléfono: un corte a medias no es visto, y no pisa lo más nuevo',
      () async {
    h.server.setPlayback(603, 70,
        at: h.clock.value.subtract(const Duration(hours: 1)));
    send(TraktCastEventType.completed, 30, ago: const Duration(hours: 3));
    await settle();
    expect(h.server.plays, isEmpty);
    expect(h.server.playback['m:603']!.$1, 70);
  });

  test('teléfono con una TV antigua: su «terminó» no convierte un corte en visto',
      () async {
    send(TraktCastEventType.started, 30);
    for (var i = 0; i < 3; i++) {
      send(TraktCastEventType.playing, 30 + i);
      h.clock.advance(const Duration(minutes: 1));
    }
    send(TraktCastEventType.completed, 100); // posición = duración
    await settle();
    expect(h.server.plays, isEmpty);
    expect(h.server.playback['m:603']!.$1, 32);
  });

  test('si registra el otro aparato, aquí no se manda nada', () async {
    send(TraktCastEventType.started, 30, reports: false);
    watchLocally(30); // el historial que escribe el mando del teléfono
    send(TraktCastEventType.completed, 98, reports: false);
    await settle();
    expect(h.server.log.where((l) => l.contains('scrobble')), isEmpty);
    expect(h.server.plays, isEmpty);
  });

  test('si la TV desaparece y se sigue viendo aquí, vuelve a contar', () async {
    send(TraktCastEventType.started, 30, reports: false);
    h.clock.advance(const Duration(minutes: 5));
    watchLocally(40);
    await settle();
    expect(h.server.watchingNow['key'], 'm:603');
  });

  test('directo y archivos sueltos, nunca', () async {
    for (final t in ['live', 'file']) {
      send(TraktCastEventType.completed, 98, contentType: t);
    }
    await settle();
    expect(h.server.plays, isEmpty);
  });
}
