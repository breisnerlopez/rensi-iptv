import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../fakes/trakt_harness.dart';
import 'discovery_harness.dart';

/// La fusión con el cliente de Trakt de verdad contra su servidor simulado.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Discovery d;
  late TraktHarness h;
  late DiscoveryService service;

  setUp(() {
    TraktConfig.debugClientId = 'app';
    d = Discovery();
    h = TraktHarness(db: d.db);
    TraktService.instance = h.service;
    final disk = MemoryDiscoveryStorage();
    // Sin `trakt:`: usa el camino de producción.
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

  test('visto en otro aparato: avanza aquí, sin duplicar la serie', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {
      1: [1, 2, 3, 4, 5],
    });
    d.now = h.clock.value;
    await d.watch('g', 1, 1, ago: 50);
    h.server.addPlay(1399, season: 1, number: 2, at: ago(5));
    h.server.addPlay(1399, season: 1, number: 3, at: ago(4));
    await h.connect();
    expect(code((await upNext()).single), '1x4 next');
  });

  test('Trakt por detrás de lo local: manda lo más reciente', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {
      1: [1, 2, 3, 4, 5],
    });
    d.now = h.clock.value;
    await d.watch('g', 1, 4, ago: 1);
    h.server.addPlay(1399, season: 1, number: 2, at: ago(48));
    await h.connect();
    expect(code((await upNext()).single), '1x5 next');
  });

  test('serie que solo consta en Trakt y nunca se abrió aquí', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399);
    h.server.addPlay(1399, season: 1, number: 2, at: ago(4));
    await h.connect();
    final i = (await upNext()).single;
    expect(code(i), 'open 1x2');
    // Al abrir la ficha llegan los episodios y ya se puede proponer uno.
    await d.episodes('g', {1: [1, 2, 3]});
    expect(code((await upNext()).single), '1x3 next');
  });

  test('lo que Trakt conoce pero no está en ninguna fuente no se propone',
      () async {
    await d.series('g', 'Otra serie', tmdb: 5, seasons: {1: [1]});
    h.server.addPlay(1399, season: 1, number: 2, at: ago(4));
    await h.connect();
    expect(await upNext(), isEmpty);
  });

  test('el siguiente según Trakt no existe en la fuente: al día', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {1: [1, 2]});
    h.server.addPlay(1399, season: 1, number: 2, at: ago(4));
    await h.connect();
    expect(await upNext(), isEmpty);
  });

  test('a medias en otro aparato: se reanuda en esa posición', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {1: [1, 2]});
    await h.connect();
    // Llegó a la copia de Trakt pero todavía no se ha volcado al historial.
    h.service.store.remote.playback['e:1399:1:2'] = TraktPlayback(
      ref: const TraktRef.episode(1399, 1, 2),
      progress: 40,
      pausedAt: ago(2),
    );
    final i = (await upNext()).single;
    expect(code(i), '1x2 resume');
    expect(i.resumePosition, const Duration(seconds: 1200));
    expect(service.upNextRow(), hasLength(1),
        reason: '«Seguir viendo» no lo tiene: no hay fila local');
    await service.preparePlayback(i);
    final row = await WatchHistoryService().getWatchHistory('p1', 'g-1-2');
    expect(row!.watchDuration, const Duration(seconds: 1200));
  });

  test('a medias en Trakt un episodio que aquí no está: no destripa el que sigue',
      () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {1: [1, 3]});
    await h.connect();
    h.service.store.remote.playback['e:1399:1:2'] = TraktPlayback(
      ref: const TraktRef.episode(1399, 1, 2),
      progress: 40,
      pausedAt: ago(2),
    );
    expect(await upNext(), isEmpty);
  });

  test('lo borrado del historial no resucita por seguir en Trakt', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {1: [1, 2]});
    h.server.addPlay(1399, season: 1, number: 1, at: ago(4));
    await h.connect();
    expect(code((await upNext()).single), '1x2 next');
    await WatchHistoryService().deleteWatchHistory('p1', 'g-1-1');
    expect(await upNext(), isEmpty);
    await h.service.syncNow();
    expect(await upNext(), isEmpty);
  });

  test('ajustes: sin «historial», los vistos de Trakt no cuentan', () async {
    await UserPreferences.setTraktSyncHistory(false);
    await d.series('g', 'Game of Thrones', tmdb: 1399, seasons: {1: [1, 2]});
    h.server.addPlay(1399, season: 1, number: 1, at: ago(4));
    await h.connect();
    expect(await upNext(), isEmpty);
  });

  test('desconectar: queda lo de este aparato', () async {
    await d.series('g', 'Game of Thrones', tmdb: 1399);
    h.server.addPlay(1399, season: 1, number: 2, at: ago(4));
    await h.connect();
    expect(await upNext(), hasLength(1));
    await h.service.disconnect();
    expect(await upNext(), isEmpty);
  });

  test('emparejada a mano, sin id del proveedor', () async {
    await d.series('g', 'Juego de tronos', seasons: {1: [1, 2, 3]});
    await h.connect();
    h.service.store
      ..links[traktLinkKey(isShow: true, playlistId: 'p1', id: 'g')] =
          const TraktLink(1399, 'Game of Thrones', 2011)
      ..remote.watched['e:1399:1:2'] = ago(3);
    expect(code((await upNext()).single), '1x3 next');
  });

  group('regla por episodio', () {
    final t0 = DateTime(2026, 6, 1, 12);
    EpisodeEvidence local(double f, DateTime at) => EpisodeEvidence.local(
          position: Duration(seconds: (3000 * f).round()),
          total: const Duration(seconds: 3000),
          at: at,
        );
    EpisodeEvidence trakt(double f, DateTime at) => EpisodeEvidence(
          status: f >= .95 ? EpisodeStatus.watched : EpisodeStatus.inProgress,
          fraction: f,
          at: at,
          origin: EvidenceOrigin.trakt,
        );
    final later = t0.add(const Duration(hours: 3));

    // (qué, local, Trakt, estado, avance, origen)
    final table = <(
      String,
      EpisodeEvidence,
      EpisodeEvidence,
      EpisodeStatus,
      double,
      EvidenceOrigin
    )>[
      ('visto aquí, a medias allí antes', local(1, later), trakt(.3, t0),
          EpisodeStatus.watched, 1, EvidenceOrigin.local),
      ('visto aquí, vuelto a empezar allí', local(1, t0), trakt(.3, later),
          EpisodeStatus.inProgress, .3, EvidenceOrigin.trakt),
      ('a medias aquí, visto allí después', local(.4, t0), trakt(1, later),
          EpisodeStatus.watched, 1, EvidenceOrigin.trakt),
      ('a medias aquí después de verlo allí', local(.4, later), trakt(1, t0),
          EpisodeStatus.inProgress, .4, EvidenceOrigin.local),
      ('a medias en los dos: la más reciente', local(.6, t0),
          trakt(.4, later), EpisodeStatus.inProgress, .4,
          EvidenceOrigin.trakt),
      ('a la vez: la más avanzada', local(.4, t0),
          trakt(.6, t0.add(const Duration(seconds: 40))),
          EpisodeStatus.inProgress, .6, EvidenceOrigin.trakt),
      ('a la vez, visto gana', local(.4, t0.add(const Duration(seconds: 40))),
          trakt(1, t0), EpisodeStatus.watched, 1, EvidenceOrigin.trakt),
      ('abierto sin querer aquí no borra lo de allí', local(.001, later),
          trakt(1, t0), EpisodeStatus.watched, 1, EvidenceOrigin.trakt),
      ('iguales: la local', local(1, t0), trakt(1, t0),
          EpisodeStatus.watched, 1, EvidenceOrigin.local),
    ];
    for (final (name, l, t, status, fraction, origin) in table) {
      test(name, () {
        for (final m in [
          EpisodeEvidence.merge(l, t),
          EpisodeEvidence.merge(t, l),
        ]) {
          expect(m.status, status);
          expect(m.fraction, closeTo(fraction, .001));
          expect(m.origin, origin);
        }
      });
    }
  });
}
