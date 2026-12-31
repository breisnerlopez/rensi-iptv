// Lo que la TV responde a un teléfono emparejado no lleva nada de categorías
// ocultas, bloqueadas o de adultos; con la app cerrada con PIN, nada en absoluto.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/cast/cast_history_link.dart';
import 'package:rensi_iptv/services/cast/cast_privacy.dart';
import 'package:rensi_iptv/services/cast/cast_protocol.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  WatchHistoryService svc() => WatchHistoryService();

  Future<void> category(String id, String name, String type) =>
      db.customStatement(
          'INSERT INTO categories (category_id, category_name, parent_id, '
          "playlist_id, type) VALUES ('$id', '$name', 0, 'p', '$type')");
  Future<void> movie(String id, String cat) => db.customStatement(
      'INSERT INTO vod_streams (stream_id, name, stream_icon, category_id, '
      'rating, rating5based, container_extension, playlist_id) VALUES '
      "('$id', 'Peli $id', '', '$cat', '', 0, 'mkv', 'p')");
  Future<void> seen(String id, {String list = 'p', String? title}) =>
      svc().saveWatchHistory(WatchHistory(
        playlistId: list,
        contentType: ContentType.vod,
        streamId: id,
        title: title ?? 'Peli $id',
        watchDuration: const Duration(minutes: 10),
        totalDuration: const Duration(minutes: 90),
        lastWatched: DateTime(2026),
      ));
  Future<Set<String>> reply({String? list = 'p'}) async => {
        for (final i in (await mergeAndReplyHistorySync(svc(), 'movil', [],
                playlistId: list))
            .reply)
          i.streamId,
      };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    await category('normal', 'Acción', 'vod');
    await category('oculta', 'Otras', 'vod');
    await category('candado', 'Más', 'vod');
    await category('xxx', 'XXX Adultos', 'vod');
    for (final (id, cat) in [
      ('1', 'normal'),
      ('2', 'oculta'),
      ('3', 'candado'),
      ('4', 'xxx'),
    ]) {
      await movie(id, cat);
      await seen(id);
    }
    await seen('5'); // ya no está en el catálogo: no se sabe de qué es
    await UserPreferences.setHiddenCategories(['oculta']);
    await UserPreferences.setLockedCategories(['candado']);
  });
  tearDown(() async {
    AppLock.detach();
    await getIt.reset();
    await db.close();
  });

  test('la sincronización solo lleva lo que está a la vista', () async {
    expect(await reply(), {'1'});
  });

  test('con la app cerrada con PIN no sale nada', () async {
    AppLock.set(true);
    expect(await reply(), isEmpty);
    AppLock.set(false);
    expect(await reply(), {'1'});
  });

  test('lo que envió ese teléfono de otra lista sigue volviendo, sin adultos',
      () async {
    await seen('9', list: '__cast__:movil');
    await seen('8', list: '__cast__:movil', title: 'XXX algo');
    expect(await reply(list: null), {'9'});
  });

  group('de un aparato a otro', () {
    HistorySyncItem item(String id, {ContentType type = ContentType.vod}) =>
        HistorySyncItem(
          streamId: id,
          posMs: 1800000,
          durMs: 5400000,
          contentTypeIndex: type.index,
          lastWatchedMs: 4000,
        );
    Future<int> minutes(String id, [String list = 'p']) async =>
        (await svc().getWatchHistory(list, id))?.watchDuration?.inMinutes ?? 0;

    for (final pin in [false, true]) {
      final how = pin ? 'con PIN' : 'sin PIN';

      test('$how: lo que se cuenta al otro', () async {
        FlutterSecureStorage.setMockInitialValues({});
        if (pin) await ParentalService.instance.setPin('4321');
        // setPin deja la sesión abierta: ni así sale.
        expect([for (final i in await historyToShare(svc(), 'p')) i.streamId],
            ['1']);
        ParentalService.instance.relock();
        expect([for (final i in await historyToShare(svc(), 'p')) i.streamId],
            ['1']);
      });

      test('$how: lo que se guarda del otro', () async {
        FlutterSecureStorage.setMockInitialValues({});
        if (pin) await ParentalService.instance.setPin('4321');
        final n = await receiveHistory(
            svc(), 'p', [for (final id in ['1', '2', '3', '4']) item(id)]);
        expect(n, 1);
        expect([for (final id in ['1', '2', '3', '4']) await minutes(id)],
            [30, 10, 10, 10]);
      });
    }

    test('una fila nueva privada no se crea; la que no se conoce, sin título',
        () async {
      for (final id in ['1', '4']) {
        await svc().deleteWatchHistory('p', id);
      }
      await receiveHistory(svc(), 'p', [item('1'), item('4'), item('99')]);
      expect(await svc().getWatchHistory('p', '4'), isNull);
      expect((await svc().getWatchHistory('p', '1'))!.title, 'Peli 1');
      expect((await svc().getWatchHistory('p', '99'))!.title, isEmpty);
    });

    test('un episodio, por la categoría de su serie', () async {
      await category('xs', 'Adultos +18', 'series');
      await category('ok', 'Series', 'series');
      await db.customStatement(
          'INSERT INTO series_streams (series_id, name, category_id, '
          "playlist_id) VALUES ('s1', 'Una', 'ok', 'p'), "
          "('s2', 'Otra', 'xs', 'p')");
      for (final (e, s) in [('e1', 's1'), ('e2', 's2')]) {
        await db.into(db.episodes).insert(EpisodesCompanion.insert(
              seriesId: s,
              playlistId: 'p',
              episodeId: e,
              episodeNum: 1,
              title: 'Ep $e',
              season: 1,
            ));
      }
      await receiveHistory(svc(), 'p', [
        item('e1', type: ContentType.series),
        item('e2', type: ContentType.series),
      ]);
      expect((await minutes('e1'), await minutes('e2')), (30, 0));
      expect(
          [for (final i in await historyToShare(svc(), 'p')) i.streamId]..sort(),
          ['1', 'e1']);
    });

    test('la partición del móvil, al pasar a la lista real, deja lo privado',
        () async {
      const cast = '__cast__:movil';
      for (final id in ['1', '4']) {
        await svc().deleteWatchHistory('p', id);
      }
      // Sin la lista no se sabe qué son: se guardan sin título.
      await receiveHistory(svc(), cast, [item('1'), item('4')]);
      expect(await minutes('4', cast), 30);
      await migrateCastPartition(svc(), 'movil', 'p');
      expect((await minutes('1'), await minutes('4')), (30, 0));
      expect(await svc().getContinueWatching(cast), isEmpty);
    });
  });

  test('lo que suena: película, serie sin episodios cargados y canal', () async {
    await category('oculta', 'Otras', 'series');
    await db.customStatement(
        'INSERT INTO series_streams (series_id, name, category_id, playlist_id) '
        "VALUES ('s1', 'Una', 'normal', 'p'), ('s2', 'Otra', 'oculta', 'p')");
    await db.customStatement(
        'INSERT INTO live_streams (stream_id, name, stream_icon, category_id, '
        "epg_channel_id, playlist_id) VALUES ('c1', 'Uno', '', 'normal', '', 'p'), "
        "('c2', 'Dos', '', 'candado', '', 'p')");
    Future<bool> hides(String type, String id, [String series = '']) =>
        CastPrivacy.hides(
            playlistId: 'p', contentType: type, streamId: id, seriesId: series);
    expect(await hides('vod', '1'), isFalse);
    expect(await hides('vod', '3'), isTrue);
    expect(await hides('series', 'e1', 's1'), isFalse);
    expect(await hides('series', 'e1', 's2'), isTrue);
    expect(await hides('live', 'c1'), isFalse);
    expect(await hides('live', 'c2'), isTrue);
    expect(await hides('live', 'c3'), isTrue, reason: 'no se sabe');
  });

  test('el saludo a un teléfono ajeno no dice qué suena ni quién lo envió', () {
    const hello = CastHello(
        name: 'TV',
        session: CastSessionInfo(
            id: 's', ownerDeviceId: 'otro', contentType: 'vod', itemId: '3'));
    final s = CastHello.fromJson(hello.withoutDetails().toJson()).session!;
    expect((s.id, s.ownerDeviceId, s.contentType, s.itemId), ('s', '', '', ''));
  });
}
