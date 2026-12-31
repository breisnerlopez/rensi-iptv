// Defectos de la segunda revisión: cada test X es la reproducción de uno.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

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
  DateTime ago(Duration d) => h.clock.value.subtract(d);
  Future<void> old(int from, int to) async {
    for (var i = from; i <= to; i++) {
      await seedMovie(db, '$i', 'Peli $i', tmdb: 1000 + i);
      await history.saveWatchHistory(historyRow('$i', 1, ago(Duration(days: 40 + i))));
    }
  }

  test('X1 el reloj retrocede 3 h (NTP): la escritura no espera horas', () async {
    final waits = <Duration>[];
    final s = TraktService(
        httpClient: h.http.client, tokens: h.tokens, storage: h.disk, database: db,
        posterOf: (_) async => null,
        delay: (d) async { waits.add(d); h.clock.advance(d); },
        now: h.clock.call);
    addTearDown(s.dispose);
    await h.connect();
    await s.load();
    await s.scrobbleStart(const TraktRef.movie(603, title: 'M', year: 1999), 1);
    h.clock.advance(const Duration(hours: -3));
    await s.scrobbleStart(const TraktRef.movie(13, title: 'F', year: 1994), 1);
    expect(waits.where((w) => w > const Duration(seconds: 5)), isEmpty, reason: '$waits');
  });

  test('X2 sync con la vista previa abierta: no se envia lo que no se enseño', () async {
    await old(1, 2);
    await h.connect();
    final shown = {for (final o in h.service.plan.ops) o.target};
    await old(3, 30);
    await h.service.syncNow();
    await h.service.decideUpload(send: true);
    expect({for (final p in h.server.plays) p.key}, shown);
  });

  test('X3 marcar no visto no se deshace en la siguiente vuelta', () async {
    await old(1, 1);
    await h.connect();
    await h.service.decideUpload(send: true);
    expect(h.server.plays.length, 1);
    await h.service.setWatched(const TraktRef.movie(1001, title: 'Peli 1', year: 2000), false);
    expect(h.server.plays, isEmpty);
    h.clock.advance(const Duration(hours: 7));
    await h.service.syncNow();
    expect(h.server.plays, isEmpty);
  });

  test('X4 cinco invalidos al principio no bloquean la cola para siempre', () async {
    await h.connect();
    h.server.poison.addAll([for (var i = 1; i <= 5; i++) 1000 + i]);
    for (var i = 1; i <= 20; i++) {
      h.service.outbox.add(TraktOp(type: TraktOpType.history, target: 'm:${1000 + i}', at: ago(Duration(days: 30 - i))));
    }
    for (var n = 0; n < 6; n++) {
      await h.service.flushOutbox();
      h.clock.advance(const Duration(hours: 2));
    }
    expect(h.server.plays.length, 15, reason: 'pendientes ${h.service.pendingCount}');
  });

  test('X1 bis: esperas y bloqueo no crecen si la hora retrocede', () async {
    await h.connect();
    h.server
      ..failTimes = 1
      ..failStatus = 503;
    h.service.outbox.add(TraktOp(
        type: TraktOpType.history, target: 'm:603', at: h.clock.value));
    await h.service.flushOutbox();
    h.clock.advance(const Duration(hours: -3));
    h.clock.advance(const Duration(minutes: 1));
    await h.service.flushOutbox();
    expect(h.service.pendingCount, 0);

    h.server.unapproved = true;
    h.clock.advance(const Duration(minutes: 1));
    await h.service.syncNow();
    expect(h.service.lastError, TraktErrorKind.client);
    h.server.unapproved = false;
    h.clock.advance(const Duration(days: -2));
    final again = h.create(); // reabierta con la hora atrasada
    addTearDown(again.dispose);
    await again.load();
    h.clock.advance(const Duration(hours: 6, minutes: 1));
    for (final s in [h.service, again]) {
      await s.syncNow();
      expect(s.lastError, isNull);
    }
  });

  test('X2 bis: ni pocos ni muchos suben sin haberse enseñado', () async {
    await old(1, 2);
    await h.connect();
    final shown = h.service.plan;
    await old(3, 5);
    await h.service.syncNow();
    await h.service.decideUpload(send: true, shown: shown);
    await h.service.syncNow();
    expect(h.server.plays.length, 2);
    expect(h.service.plan.watched, 3, reason: 'se enseñan después');
    await h.service.decideUpload(send: true);
    expect(h.server.plays.length, 5);
  });

  test('X2 ter: lo aprobado que no cupo en la cola no vuelve a preguntar',
      () async {
    await old(1, 520);
    await h.connect();
    expect(h.service.plan.watched, 520);
    await h.service.decideUpload(send: true);
    h.clock.advance(const Duration(hours: 25));
    await h.service.syncNow();
    expect(h.service.plan.isEmpty, isTrue);
    expect(h.server.plays.length, 520);
  });

  test('X3 bis: tras «no visto», volver a verlo sí cuenta', () async {
    const ref = TraktRef.movie(1001, title: 'Peli 1', year: 2000);
    await old(1, 1);
    await h.connect();
    await h.service.decideUpload(send: true);
    await h.service.setWatched(ref, false);
    h.clock.advance(const Duration(days: 1));
    await history.saveWatchHistory(historyRow('1', 1, h.clock.value));
    await h.service.syncNow();
    expect(h.server.plays.length, 1);
  });

  test('X4 bis: inválidos repartidos entre los buenos', () async {
    await h.connect();
    h.server.poison.addAll([for (var i = 1; i <= 20; i += 2) 1000 + i]);
    for (var i = 1; i <= 20; i++) {
      h.service.outbox.add(TraktOp(
          type: TraktOpType.history,
          target: 'm:${1000 + i}',
          at: ago(Duration(days: 30 - i))));
    }
    for (var n = 0; n < 8; n++) {
      await h.service.flushOutbox();
      h.clock.advance(const Duration(hours: 2));
    }
    expect(h.server.plays.length, 10);
    expect(h.service.pendingCount, 0);
  });
}
