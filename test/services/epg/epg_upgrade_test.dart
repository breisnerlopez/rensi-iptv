import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/epg/epg_mini_guide.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg/epg_settings.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';

import '../../screens/epg/guide_support.dart';
import 'epg_test_support.dart';

/// Quien ya tenía guía no la pierde al actualizar (revisión, 3 y 10).
void main() {
  late Directory dir;
  late EpgRepository repo;
  late EpgRefreshService service;
  late HttpServer server;
  late File xml;
  var requests = 0;
  final now = DateTime.now();

  setUp(() async {
    requests = 0;
    await setUpGuide(channels: 5);
    loadTestSqlite();
    dir = Directory.systemTemp.createTempSync('epg_upgrade');
    repo = EpgRepository(path: '${dir.path}/epg.db', setup: loadTestSqlite);
    service = EpgRefreshService(guideDb,
        repository: repo,
        playlistById: (_) async => null,
        isPlaying: () => false,
        isUnmetered: () async => true);
    xml = File('${dir.path}/g.xml');
    writeXmltv(xml,
        channels: 5,
        from: epgSeconds(DateTime(now.year, now.month, now.day, now.hour)),
        hours: 6);
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      requests++;
      await r.response.addStream(xml.openRead());
      await r.response.close();
    });
    await UserPreferences.setXmltvUrl('http://127.0.0.1:${server.port}/g.xml');
    await guideDb.replaceEpgForPlaylist(guidePlaylist.id, [
      for (var i = 1; i <= 5; i++)
        for (var h = 0; h < 5; h++)
          EpgProgramsCompanion.insert(
            channelId: 'canal$i.es',
            playlistId: guidePlaylist.id,
            start: now.subtract(const Duration(minutes: 5)).add(Duration(hours: h)),
            stop: now.add(Duration(minutes: 55 + h * 60)),
            title: 'Antiguo $i-$h',
            description: const Value('Sinopsis vieja'),
          ),
    ]);
  });
  tearDown(() async {
    service.stopSchedule();
    await service.cancel();
    await repo.dispose();
    await server.close(force: true);
    await tearDownGuide();
    dir.deleteSync(recursive: true);
  });

  Future<List<EpgProgramme>> schedule() => EpgChannelSchedule(
          playlist: null, channelKey: '1', store: repo)
      .store
      .range(guidePlaylist.id, ['1'], now, now.add(const Duration(days: 1)))
      .then((m) => m['1'] ?? const []);

  test('la guía antigua se ve en cuanto se prepara la lista, sin red', () async {
    await service.ensureLinked(guidePlaylist);
    expect(requests, 0);
    final list = await schedule();
    expect(list, hasLength(5));
    expect(list.first.title, 'Antiguo 1-0');
    expect((await repo.details(list.first)).description, 'Sinopsis vieja');
    // Y queda pendiente de descargar.
    final s = (await repo.statuses()).single;
    expect(s.lastSuccess, isNull);
    expect(EpgRefreshService.isDue(s, DateTime.now(), 12), isTrue);
    // Lo que usan las demás pantallas.
    final item = ContentItem('1', 'Canal 1', '', ContentType.liveStream,
        liveStream: LiveStream(
            streamId: '1',
            name: 'Canal 1',
            streamIcon: '',
            categoryId: 'a',
            epgChannelId: 'canal1.es'));
    expect(await repo.upcoming(guidePlaylist.id, item), hasLength(5));
  });

  test('el arranque la migra y descarga la nueva solo', () async {
    service.startSchedule(() => guidePlaylist,
        initialDelay: const Duration(milliseconds: 300),
        settle: Duration.zero);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final until = DateTime.now().add(const Duration(seconds: 20));
    var seen = await schedule();
    while (DateTime.now().isBefore(until) &&
        !(seen.isNotEmpty && seen.first.title.startsWith('Programa'))) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      seen = await schedule();
    }
    expect(seen.first.title, startsWith('Programa'));
    expect(requests, 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await guideDb.getEpgForChannel('canal1.es', guidePlaylist.id),
        isEmpty, reason: 'las filas antiguas ya no hacen falta');
  });

  test('si el servidor falla, sigue la antigua', () async {
    xml.writeAsStringSync('<tv></tv>');
    await service.ensureLinked(guidePlaylist);
    expect(await service.refreshDue(guidePlaylist), 'empty');
    expect((await schedule()).first.title, 'Antiguo 1-0');
    expect(await guideDb.getEpgForChannel('canal1.es', guidePlaylist.id),
        isNotEmpty);
  });

  test('la primera descarga no puede borrar casi toda la guía migrada',
      () async {
    await guideDb.replaceEpgForPlaylist(guidePlaylist.id, [
      for (var i = 1; i <= 5; i++)
        for (var h = 0; h < 18; h++)
          EpgProgramsCompanion.insert(
            channelId: 'canal$i.es',
            playlistId: guidePlaylist.id,
            start: now.add(Duration(hours: h)),
            stop: now.add(Duration(hours: h + 1)),
            title: 'Antiguo $i-$h',
          ),
    ]);
    String prog(String ch) =>
        '<programme channel="$ch" start="${xmltvTime(epgSeconds(now))}" '
        'stop="${xmltvTime(epgSeconds(now) + 3600)}"><title>x</title></programme>';
    for (final bad in [
      '<tv>${prog('ajeno.fr')}</tv>',
      '<tv>${prog('canal1.es')}</tv>',
    ]) {
      xml.writeAsStringSync(bad);
      await expectLater(
          service.refreshAll(guidePlaylist),
          throwsA(isA<EpgRefreshException>()));
      expect(await schedule(), hasLength(18), reason: bad);
    }
    // Otra dirección es lo que el usuario ha pedido: manda.
    await service.refreshFromXmltv(
        'http://127.0.0.1:${server.port}/otra.xml', guidePlaylist.id);
    expect((await schedule()).single.title, 'x');
  });

  test('«Limpiar guía» no la resucita', () async {
    await service.ensureLinked(guidePlaylist);
    await service.clear();
    await EpgRefreshService(guideDb, repository: repo)
        .ensureLinked(guidePlaylist);
    expect(await schedule(), isEmpty);
  });

  test('una asignación restaurada de una copia se aplica con la app abierta',
      () async {
    await service.refreshDue(guidePlaylist);
    await service.ensureLinked(guidePlaylist);
    await EpgSettings.setManual(guidePlaylist.id, '1', 'canal4.es');
    await service.ensureLinked(guidePlaylist);
    expect((await repo.linkOf(guidePlaylist.id, '1'))!.$1.guideId, 'canal4.es');
  });

  test('de una copia solo se aceptan fuentes http(s)', () async {
    await UserPreferences.importSettings({
      'epg_sources': '[{"id":"x:1","url":"file:///etc/passwd"},'
          '{"id":"x:2","url":"https://h/g.xml"}]',
    });
    final ids = [for (final s in await EpgSettings.sources(const [])) s.id];
    expect(ids, contains('x:2'));
    expect(ids, isNot(contains('x:1')));
  });

  test('tras fallos seguidos espera cada vez más, hasta 16 horas', () {
    bool due(int fails, Duration ago) => EpgRefreshService.isDue(
        EpgSourceStatus(
            sourceId: 's',
            error: 'empty',
            failures: fails,
            lastAttempt: now.subtract(ago)),
        now,
        12);
    expect(due(1, const Duration(minutes: 61)), isTrue);
    expect(due(3, const Duration(hours: 3)), isFalse);
    expect(due(3, const Duration(hours: 5)), isTrue);
    expect(due(50, const Duration(hours: 15)), isFalse);
    expect(due(50, const Duration(hours: 17)), isTrue);
  });
}
