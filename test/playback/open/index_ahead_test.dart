import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/playback/open/index_ahead.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/connectivity_helper.dart';

import '../../helpers/download_harness.dart';

void main() {
  late DownloadHarness downloads;
  late List<String> log;
  late Completer<void> finished;

  setUp(() {
    downloads = DownloadHarness()..install();
    log = [];
    finished = Completer<void>();
    IndexAhead.isTv = () => true;
    IndexAhead.fetch = (url) {
      log.add('baja $url');
      return finished.future;
    };
    IndexAhead.cut = () async => log.add('corta');
    ConnectivityHelper.debugIsCellularOnly = () async => false;
  });
  tearDown(() async {
    PlayerState.isPlayerActive = false;
    CastEvents.sessionActive = false;
    sideConnections.clear();
    ConnectivityHelper.debugIsCellularOnly = null;
    await downloads.close();
  });

  testWidgets('solo con el foco quieto en «Reproducir»; al irse, se corta',
      (t) async {
    final play = FocusNode(), other = FocusNode();
    final ahead = IndexAhead(play, () => 'u');
    await t.pumpWidget(Column(children: [
      Focus(focusNode: play, child: const SizedBox(width: 9, height: 9)),
      Focus(focusNode: other, child: const SizedBox(width: 9, height: 9)),
    ]));
    Future<void> wait(int ms) async {
      await t.pump(Duration(milliseconds: ms));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump();
    }

    // De paso: nada.
    play.requestFocus();
    await wait(400);
    other.requestFocus();
    await wait(2000);
    expect(log, isEmpty);

    play.requestFocus();
    await wait(720);
    expect(log, ['baja u']);
    expect(sideConnections.values, ['u'], reason: 'las descargas esperan');
    other.requestFocus();
    await wait(10);
    expect(log, ['baja u', 'corta']);
    expect(sideConnections, isEmpty);

    // Terminada, deja de contar como conexión.
    play.requestFocus();
    await wait(720);
    finished.complete();
    await wait(10);
    expect(sideConnections, isEmpty);

    // Al dejar la app también se corta.
    ahead.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(log.last, 'corta');
    ahead.dispose();
    play.dispose();
    other.dispose();
  });

  test('cuándo no se pide nada', () async {
    expect(await IndexAhead.allowed(), isTrue);

    IndexAhead.isTv = () => false;
    expect(await IndexAhead.allowed(), isFalse, reason: 'fuera de la TV');
    IndexAhead.isTv = () => true;

    PlayerState.isPlayerActive = true;
    expect(await IndexAhead.allowed(), isFalse, reason: 'algo sonando o en ventana');
    PlayerState.isPlayerActive = false;

    CastEvents.sessionActive = true;
    expect(await IndexAhead.allowed(), isFalse, reason: 'recibiendo un envío');
    CastEvents.sessionActive = false;

    sideConnections['guía'] = 'x';
    expect(await IndexAhead.allowed(), isFalse, reason: 'vista previa de la guía');
    sideConnections.clear();

    ConnectivityHelper.debugIsCellularOnly = () async => true;
    expect(await IndexAhead.allowed(), isFalse, reason: 'datos móviles');
    ConnectivityHelper.debugIsCellularOnly = () async => false;

    QuickOpen.refused();
    expect(await IndexAhead.allowed(), isFalse, reason: 'rechazo reciente');
    await QuickOpen.stop();
    expect(await IndexAhead.allowed(), isTrue);

    for (final (key, value) in [
      ('index_ahead', false),
      ('external_player_default', true),
    ]) {
      downloads.install(prefs: {key: value});
      expect(await IndexAhead.allowed(), isFalse, reason: key);
    }
    downloads.install();
    expect(await IndexAhead.allowed(), isTrue);
  });

  test('con una descarga en marcha, tampoco', () async {
    await downloads.db.into(downloads.db.downloads).insert(DownloadsCompanion.insert(
        contentId: '1', contentType: 'vod', title: 't', addedAt: 0, playlistId: 'p',
        status: const Value('downloading')));
    expect(await IndexAhead.allowed(), isFalse);
  });
}
