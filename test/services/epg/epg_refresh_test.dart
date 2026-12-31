import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg/epg_settings.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/services/epg_service.dart';

import '../../screens/epg/guide_support.dart';
import 'epg_test_support.dart';

void main() {
  group('¿toca actualizar?', () {
    final now = DateTime(2026, 8, 15, 12);
    EpgSourceStatus status({
      Duration? ok,
      Duration? tried,
      Duration? retry,
      String? error,
      int matched = 5,
    }) =>
        EpgSourceStatus(
          sourceId: 's',
          lastSuccess: ok == null ? null : now.subtract(ok),
          lastAttempt: tried == null ? null : now.subtract(tried),
          retryAfter: retry == null ? null : now.add(retry),
          error: error,
          channels: 9,
          matched: matched,
          programmes: 1,
        );
    bool due(EpgSourceStatus? s, [int hours = 12]) =>
        EpgRefreshService.isDue(s, now, hours);

    test('nunca descargada: sí; con «solo a mano»: no', () {
      expect(due(null), isTrue);
      expect(due(null, 0), isFalse);
    });
    test('según su edad', () {
      expect(due(status(ok: const Duration(hours: 11))), isFalse);
      expect(due(status(ok: const Duration(hours: 13))), isTrue);
    });
    test('tras un fallo espera una hora, y lo que pida el servidor', () {
      expect(due(status(tried: const Duration(minutes: 30), error: 'http')),
          isFalse);
      expect(due(status(tried: const Duration(minutes: 61), error: 'http')),
          isTrue);
      expect(
          due(status(
              tried: const Duration(hours: 5),
              error: 'http',
              retry: const Duration(minutes: 5))),
          isFalse);
    });
    test('cortes seguidos: espera doble y, al tercero, solo en reposo', () {
      bool cut(int n, Duration ago, {Duration? played}) =>
          EpgRefreshService.isDue(
              EpgSourceStatus(
                  sourceId: 's', cancels: n, lastAttempt: now.subtract(ago)),
              now,
              12,
              playedAt: played == null ? null : now.subtract(played));
      expect(cut(1, const Duration(minutes: 11)), isTrue);
      expect(cut(2, const Duration(minutes: 11)), isFalse);
      expect(cut(2, const Duration(minutes: 21)), isTrue);
      expect(cut(9, const Duration(minutes: 161)), isTrue);
      const hour = Duration(hours: 1);
      expect(cut(3, hour, played: const Duration(minutes: 5)), isFalse);
      expect(cut(3, hour, played: const Duration(minutes: 31)), isTrue);
    });
    test('un reloj que retrocede no la deja parada', () {
      expect(due(status(ok: const Duration(hours: -100))), isTrue);
    });
  });

  group('servicio', () {
    late HttpServer server;
    late Directory dir;
    late EpgRepository repo;
    late EpgRefreshService service;
    late File guide;
    var requests = 0, playing = false, wifi = true;
    Completer<void>? stall;

    setUp(() async {
      requests = 0;
      playing = false;
      wifi = true;
      stall = null;
      await setUpGuide(channels: 5);
      loadTestSqlite();
      dir = Directory.systemTemp.createTempSync('epg_refresh');
      guide = File('${dir.path}/guia.xml');
      final now = DateTime.now();
      writeXmltv(guide,
          channels: 5,
          from: epgSeconds(DateTime(now.year, now.month, now.day, now.hour)),
          hours: 24);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        requests++;
        try {
          if (stall != null) {
            r.response.write('<tv>');
            await r.response.flush();
            await stall!.future;
          } else {
            await r.response.addStream(guide.openRead());
          }
          await r.response.close();
        } catch (_) {}
      });
      repo = EpgRepository(path: '${dir.path}/epg.db', setup: loadTestSqlite);
      service = EpgRefreshService(guideDb,
          repository: repo,
          playlistById: (_) async => guidePlaylist,
          isPlaying: () => playing,
          isUnmetered: () async => wifi);
      // La del panel no tiene dirección en estos tests.
      for (final s in await service.sources()) {
        await service.updateSource(s.copyWith(enabled: false));
      }
    });
    tearDown(() async {
      if (!(stall?.isCompleted ?? true)) stall!.complete();
      await service.cancel();
      await repo.dispose();
      await server.close(force: true);
      await tearDownGuide();
      dir.deleteSync(recursive: true);
    });

    String url() => 'http://127.0.0.1:${server.port}/guia.xml';

    test('el ajuste de siempre baja la guía y la enlaza', () async {
      final n = await service.refreshFromXmltv(url(), guidePlaylist.id);
      expect(n, 5 * 24);
      expect(await UserPreferences.getXmltvUrl(), url());
      final now = DateTime.now();
      final found = await repo.nowNext(guidePlaylist.id, null, now);
      expect(found, hasLength(5));
      expect(found['1']!.now!.isLiveAt(epgSeconds(now)), isTrue);
      expect(EpgRefreshService.state.value.running, isFalse);
    });

    test('no se actualiza sola durante la reproducción, ni dos veces', () async {
      await service.addSource(url());
      playing = true;
      await service.refreshDue(guidePlaylist);
      expect(requests, 0);
      playing = false;
      await service.refreshDue(guidePlaylist);
      expect(requests, 1);
      await service.refreshDue(guidePlaylist);
      expect(requests, 1);
    });

    test('sola, solo por Wi-Fi o cable; a mano o con permiso, siempre',
        () async {
      final source = await service.addSource(url());
      wifi = false;
      await service.refreshDue(guidePlaylist);
      expect(requests, 0);
      expect(await UserPreferences.getEpgMobileData(), isFalse);
      await UserPreferences.setEpgMobileData(true);
      await service.refreshDue(guidePlaylist);
      expect(requests, 1);
      await UserPreferences.setEpgMobileData(false);
      await service.refreshSource(source!);
      expect(requests, 2);
    });

    test('qué red vale', () {
      bool ok(List<ConnectivityResult> on, {bool tv = false}) =>
          EpgRefreshService.unmetered(on, tv: tv);
      expect(ok([ConnectivityResult.wifi]), isTrue);
      expect(ok([ConnectivityResult.vpn, ConnectivityResult.wifi]), isTrue);
      expect(ok([ConnectivityResult.ethernet]), isTrue);
      expect(ok([ConnectivityResult.mobile]), isFalse);
      expect(ok([ConnectivityResult.mobile, ConnectivityResult.vpn]), isFalse);
      expect(ok([ConnectivityResult.vpn]), isFalse);
      expect(ok([ConnectivityResult.other], tv: true), isTrue);
      expect(ok([ConnectivityResult.mobile], tv: true), isFalse);
    });

    test('si empieza la reproducción a mitad, se retira', () async {
      stall = Completer();
      await service.addSource(url());
      final run = service.refreshDue(guidePlaylist);
      while (requests == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      playing = true;
      await run.timeout(const Duration(seconds: 20));
      expect(EpgRefreshService.state.value.running, isFalse);
      final s = (await repo.statuses()).singleWhere((s) => s.lastAttempt != null);
      expect(s.cancels, 1);
      expect(s.error, isNull);
    });

    test('asignar a mano cambia lo que se emite, y quitarlo lo devuelve',
        () async {
      await service.refreshFromXmltv(url(), guidePlaylist.id);
      final all = await repo.guideChannels('Canal 4');
      final link = all.firstWhere((g) => g.guideId == 'canal4.es');
      final ref = channel(1);
      await service.assign(guidePlaylist, ref, link);
      expect((await repo.linkOf(guidePlaylist.id, '1'))!.$1.guideId,
          'canal4.es');
      await service.assign(guidePlaylist, ref, null, none: true);
      expect(await repo.linkOf(guidePlaylist.id, '1'), isNull);
      await service.assign(guidePlaylist, ref, null);
      expect((await repo.linkOf(guidePlaylist.id, '1'))!.$1.guideId,
          'canal1.es');
    });

    test('vaciar conserva fuentes y asignaciones', () async {
      await service.refreshFromXmltv(url(), guidePlaylist.id);
      await EpgSettings.setManual(guidePlaylist.id, '2', 'canal3.es');
      await service.clear();
      expect(await repo.nowNext(guidePlaylist.id, null, DateTime.now()),
          isEmpty);
      expect((await service.sources()).map((s) => s.url), contains(url()));
      expect(await EpgSettings.manual(guidePlaylist.id), {'2': 'canal3.es'});
    });

    test('la misma URL no se añade dos veces', () async {
      expect(await service.addSource(url()), isNotNull);
      expect(await service.addSource(' ${url()} '), isNull);
      expect(await service.addSource('ftp://x/y'), isNull);
    });
  });

  group('límites del panel', () {
    test('cuatro a la vez, y no se gasta en filas que ya pasaron', () async {
      var running = 0, peak = 0, asked = 0;
      final gate = Completer<void>();
      final s = EpgService((id) async {
        asked++;
        running++;
        if (running > peak) peak = running;
        await gate.future;
        running--;
        return <EpgEntry>[];
      });
      final all = [
        for (var i = 0; i < 40; i++) s.entriesFor('$i', wanted: () => i < 10),
      ];
      await Future<void>.delayed(Duration.zero);
      expect(asked, 4);
      gate.complete();
      await Future.wait(all);
      expect(peak, 4);
      expect(asked, 10);
    });

    test('tras cinco fallos seguidos deja de preguntar', () async {
      var asked = 0;
      final s = EpgService((id) async {
        asked++;
        return null;
      }, maxFailures: 5);
      for (var i = 0; i < 30; i++) {
        await s.entriesFor('$i');
      }
      expect(asked, 5);
      expect(s.isPaused, isTrue);
    });
  });
}
