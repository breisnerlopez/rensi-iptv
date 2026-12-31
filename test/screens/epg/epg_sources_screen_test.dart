import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/epg/epg_assign_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_sources_screen.dart';
import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/epg/epg_settings.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';

import '../../design/design_harness.dart';
import '../../services/epg/epg_test_support.dart';
import 'guide_support.dart';

void main() {
  setUpAll(loadDesignFonts);

  late Directory dir;
  late EpgRepository repo;
  late EpgRefreshService service;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> prepare(WidgetTester tester) async {
    await tester.runAsync(() async {
      await setUpGuide(channels: 5);
      loadTestSqlite();
      dir = Directory.systemTemp.createTempSync('epg_fuentes');
      final guide = File('${dir.path}/g.xml');
      writeXmltv(guide,
          channels: 5, from: epgSeconds(DateTime.now()) - 3600, hours: 24);
      repo = EpgRepository(path: '${dir.path}/epg.db', setup: loadTestSqlite);
      service = EpgRefreshService(guideDb,
          repository: repo, playlistById: (_) async => null);
      await repo.statuses();
      final source = EpgSourceConfig(
          id: EpgSourceConfig.panelId(guidePlaylist.id),
          playlistId: guidePlaylist.id);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        await r.response.addStream(guide.openRead());
        await r.response.close();
      });
      await EpgIngestJob.start(EpgIngestRequest(
        databasePath: '${dir.path}/epg.db',
        source: source,
        url: 'http://127.0.0.1:${server.port}/g.xml',
        sources: [source],
        playlists: [
          EpgIngestPlaylist(
              guidePlaylist.id, [for (var i = 1; i <= 5; i++) channel(i)], {}),
        ],
        retentionDays: 1,
        futureDays: 7,
        setup: loadTestSqlite,
      )).result;
      await server.close(force: true);
    });
    addTearDown(() => tester.runAsync(() async {
          await repo.dispose();
          await tearDownGuide();
          dir.deleteSync(recursive: true);
        }));
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  for (final (name, surface) in [('TV', tvSurface), ('móvil', phoneSurface)]) {
    testWidgets('$name: fuentes con su estado; el foco baja hasta el final',
        (tester) async {
      await prepare(tester);
      await pumpDesign(
          tester, EpgSourcesScreen(repository: repo, service: service),
          surface: surface, raw: true);
      await settle(tester);
      expect(find.textContaining('Guía del proveedor'), findsOneWidget);
      expect(find.textContaining('5 canales'), findsOneWidget);
      for (var i = 0; i < 12; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(find.text('Limpiar la guía'), findsOneWidget);
      if (surface == tvSurface) {
        expect(
            focusedRect(tester)
                .overlaps(tester.getRect(find.text('Limpiar la guía'))),
            isTrue);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('el desfase se cambia con derecha', (tester) async {
    await prepare(tester);
    await pumpDesign(
        tester, EpgSourcesScreen(repository: repo, service: service),
        raw: true);
    await settle(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    await settle(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await settle(tester);
    expect(find.text('+0:30 h'), findsOneWidget);
    final all = await tester.runAsync(service.sources);
    expect(all!.single.shiftMinutes, 30);
  });

  testWidgets('asignar: propone por el nombre y guarda', (tester) async {
    await prepare(tester);
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EpgAssignScreen(
                    playlist: guidePlaylist,
                    channel: channel(1),
                    repository: repo,
                    service: service,
                  ))),
          child: const Text('abrir'),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await settle(tester);
    expect(find.text('canal3.es'), findsOneWidget);
    // Automático → Sin guía → Canal 1 → Canal 2.
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.byType(EpgAssignScreen), findsNothing);
    await tester.pump(const Duration(seconds: 6)); // se va el aviso
    expect(await tester.runAsync(() => EpgSettings.manual(guidePlaylist.id)),
        {'1': 'canal2.es'});
  });
}
