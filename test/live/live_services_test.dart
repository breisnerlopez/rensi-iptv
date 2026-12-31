import 'dart:async';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/models/user_info.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/vivo_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/live/live_archive.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:rensi_iptv/services/live/live_favorites.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/live/m3u_catchup.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';
import 'package:rensi_iptv/widgets/live/live_multi_source.dart';

import '../integration/harness.dart';
import 'live_support.dart';

void main() {
  final p = xtreamList();
  setUp(() async {
    await setUpHarness();
    ParentalService.instance.relock();
    AppState.currentPlaylist = p;
    await harnessDb.insertPlaylist(p);
    await seedXtream(harnessDb);
  });
  tearDown(() async {
    LiveZapQueue.current = null;
    LiveZapQueue.openingFrom(null);
    PlayerState.isPlayerActive = false;
    await tearDownHarness();
  });

  group('orden', () {
    test('proveedor, nombre (sin tildes ni mayúsculas) y número', () async {
      final source = LiveChannelSource(p);
      expect(await names(source, 'c:p1n'), ['Zeta', 'Ábaco', 'mango']);
      await LiveRules.setChannelOrder('p1', LiveChannelOrder.name);
      expect(await names(source, 'c:p1n'), ['Ábaco', 'mango', 'Zeta']);
      await LiveRules.setChannelOrder('p1', LiveChannelOrder.number);
      expect(await names(source, 'c:p1n'), ['Ábaco', 'mango', 'Zeta']);
      final g = await groupOf(source, 'c:p1n');
      expect(await source.indexOfNumber(g, 20), 1);
      expect(await source.indexOfNumber(g, 21), 2, reason: 'el siguiente');
      expect(await source.indexOfNumber(g, 99), isNull);
      expect(await source.indexOfId(g, 'n1'), 2);
      expect(await source.indexOfId(g, 'd1'), isNull);
    });

    test('grupos por nombre y fijados arriba', () async {
      final source = LiveChannelSource(p);
      Future<List<String>> cats() async => [
            for (final g in await source.groups())
              if (g.kind == LiveGroupKind.category) g.name,
          ];
      expect(await cats(), ['Noticias', 'Deportes']);
      await LiveRules.setGroupOrder('p1', LiveGroupOrder.name);
      expect(await cats(), ['Deportes', 'Noticias']);
      await LiveRules.setPinned('p1', 'p1n', true);
      expect(await cats(), ['Noticias', 'Deportes']);
      await LiveRules.setPinned('p1', 'p1n', false);
      expect(await cats(), ['Deportes', 'Noticias']);
    });

    test('dos cambios a la vez no se pisan', () async {
      await Future.wait([
        LiveRules.setHidden('p1', ['a'], true),
        LiveRules.setHidden('p1', ['b'], true),
        LiveRules.setHidden('p2', ['c'], true),
        LiveRules.setPinned('p1', 'x', true),
        LiveRules.setChannelOrder('p1', LiveChannelOrder.name),
      ]);
      final r = await LiveRules.load('p1');
      expect(r.hidden, {'a', 'b'});
      expect(r.pinned, ['x']);
      expect(r.channelOrder, LiveChannelOrder.name);
      expect((await LiveRules.load('p2')).hidden, {'c'});
    });

    test('una preferencia dañada no deja sin canales', () async {
      await liveHiddenChannels.write('no es json');
      await liveListOrder.write('[1]');
      expect((await groupOf(LiveChannelSource(p), 'all')).count, 33);
    });
  });

  group('ocultos y bloqueados', () {
    test('un canal oculto no sale en grupos, recuentos, filtro ni favoritos',
        () async {
      final source = LiveChannelSource(p);
      final item =
          (await source.page(await groupOf(source, 'c:p1n'), 0)).first;
      await source.toggleFavorite(item);
      await LiveRules.setHidden('p1', ['n1'], true);
      final groups = {for (final g in await source.groups()) g.id: g};
      expect(groups['c:p1n']!.count, 2);
      expect(groups['all']!.count, 32);
      expect(groups['favorites']!.count, 0);
      expect(await names(source, 'all'), isNot(contains('Zeta')));
      expect((await source.search('zeta')).count, 0);
      expect([for (final i in await source.hiddenChannels()) i.name], ['Zeta']);
      await LiveRules.setHidden('p1', ['n1'], false);
      expect((await groupOf(source, 'favorites')).count, 1,
          reason: 'el favorito no se perdió');
    });

    test('un canal bloqueado se ve, pide PIN y el zapping se lo salta',
        () async {
      await LiveRules.setLocked('p1', ['n2'], true);
      final source = LiveChannelSource(p);
      final g = await groupOf(source, 'c:p1n');
      final items = await source.page(g, 0);
      expect(items, hasLength(3));
      expect(source.rulesOf(items[1]).asksPin(items[1]), isTrue);
      expect(await LiveRules.asksPinFor('p1', items[1]), isTrue);
      expect(await LiveRules.asksPinFor('p1', items[0]), isFalse);

      LiveZapQueue.openingFrom(source, g);
      final zap = (await LiveZapQueue.open(items[0]))!;
      expect([for (final i in zap.items) i.id], ['n1', 'n3']);
      expect(await zap.reach(10), isNull, reason: 'el número tampoco lo abre');

      await ParentalService.instance.setPin('1234');
      expect(source.rulesOf(items[1]).asksPin(items[1]), isFalse);
      LiveZapQueue.openingFrom(source, g);
      expect((await LiveZapQueue.open(items[0]))!.items, hasLength(3));
    });
  });

  group('favoritos', () {
    test('el orden se guarda sin mover películas ni otras listas', () async {
      final source = LiveChannelSource(p);
      final all = await source.page(await groupOf(source, 'c:p1n'), 0);
      Favorite other(String id, int day) => Favorite(
          id: id,
          playlistId: 'p1',
          contentType: ContentType.vod,
          streamId: id,
          name: id,
          createdAt: DateTime(2030, 1, day),
          updatedAt: DateTime(2030, 1, day));
      for (final i in all) {
        await source.toggleFavorite(i);
      }
      await harnessDb.restoreFavorite(other('peli', 1));
      List<String> order(List<Favorite> f) => [for (final x in f) x.streamId];
      final before = order(await harnessDb.getAllFavoritesAcrossPlaylists());
      expect(before.first, 'peli');
      await LiveFavorites(harnessDb, p).reorder(['n3', 'n1', 'n2']);
      expect((await groupOf(source, 'favorites')).ids, ['n3', 'n1', 'n2']);
      expect(order(await harnessDb.getAllFavoritesAcrossPlaylists()),
          ['peli', 'n3', 'n1', 'n2']);
    });

    test('M3U: favoritos y recientes sobreviven a recargar la lista', () async {
      final m = m3uList();
      AppState.currentPlaylist = m;
      await harnessDb.insertPlaylist(m);
      await harnessDb.insertCategories([liveCategory('m1', 'c', 'C')]);
      await harnessDb.insertM3uItems(
          [m3uChannel('a1', 'Uno', tvgId: 'uno'), m3uChannel('a2', 'Dos')]);
      final source = LiveChannelSource(m);
      final items = await source.page(await groupOf(source, 'c:c'), 0);
      await source.toggleFavorite(items[1]);
      await LiveRecents.add('m1', items[0]);
      await LiveRules.setHidden('m1', [LiveRules.keyOf(items[0])], true);

      await harnessDb.deleteAllM3uItems('m1');
      await harnessDb.insertM3uItems(
          [m3uChannel('b1', 'Uno', tvgId: 'uno'), m3uChannel('b2', 'Dos')]);
      expect((await groupOf(source, 'favorites')).ids, ['b2']);
      expect(await names(source, 'all'), ['Dos'], reason: 'sigue oculto');
      await LiveRules.setHidden('m1', [LiveRules.keyOf(items[0])], false);
      expect((await groupOf(source, 'recents')).ids, ['b1']);
      // Quitarlo con el id nuevo quita la fila antigua.
      final now = await source.page(await groupOf(source, 'c:c'), 0);
      expect(await source.toggleFavorite(now[1]), isFalse);
      expect((await groupOf(source, 'favorites')).count, 0);
    });
  });

  group('recientes', () {
    test('sin registro propio manda el historial; después, lo visto de verdad',
        () async {
      await WatchHistoryService().saveWatchHistory(WatchHistory(
          playlistId: 'p1',
          contentType: ContentType.liveStream,
          streamId: 'd7',
          title: 'x',
          lastWatched: DateTime(2026, 7, 1)));
      final source = LiveChannelSource(p);
      expect((await groupOf(source, 'recents')).ids, ['d7']);
      final all = await source.page(await groupOf(source, 'c:p1n'), 0);
      await LiveRecents.add('p1', all[0]);
      await LiveRecents.add('p1', all[2]);
      await LiveRecents.add('p1', all[0]);
      expect((await groupOf(source, 'recents')).ids, ['n1', 'n3']);
      expect(await LiveRecents.previous('p1', current: 'n1'), 'n3');
      await WatchHistoryService().clearAllHistory();
      expect((await source.groups()).map((g) => g.id),
          isNot(contains('recents')));
    });

    test('en la copia viajan recientes, órdenes, ocultos y bloqueados; el '
        'último canal se queda', () async {
      final item =
          (await LiveChannelSource(p).search('zeta').then((g) =>
                  LiveChannelSource(p).page(g, 0)))
              .single;
      await LiveRecents.add('p1', item);
      await LiveRules.setChannelOrder('p1', LiveChannelOrder.name);
      await LiveRules.setGroupOrder('p1', LiveGroupOrder.name);
      await LiveRules.setHidden('p1', ['h'], true);
      await LiveRules.setLocked('p1', ['l'], true);
      final all = await UserPreferences.exportSettings();
      for (final k in [
        liveRecentChannels.name,
        liveListOrder.name,
        liveHiddenChannels.name,
        liveLockedChannels.name,
      ]) {
        expect(all, contains(k));
      }
      expect(all, isNot(contains(liveLastChannel.name)));
      expect(await LiveRecents.last(), ('p1', 'n1'));
      // Otro aparato, recién restaurado: el primero de los que llegaron.
      await liveLastChannel.write('[]');
      await liveRecentChannels.write('[["p1","n3"],["p1","n1"]]');
      expect(await LiveRecents.last(), ('p1', 'n3'));
    });

    test('quitar el último reciente no lo devuelve ni trae los del historial',
        () async {
      final source = LiveChannelSource(p);
      final all = await source.page(await groupOf(source, 'c:p1d'), 0);
      Future<void> crossed(String id) => WatchHistoryService().saveWatchHistory(
          WatchHistory(
              playlistId: 'p1',
              contentType: ContentType.liveStream,
              streamId: id,
              lastWatched: DateTime(2026),
              title: id));
      await crossed('d5');
      expect((await groupOf(source, 'recents')).ids, ['d5'],
          reason: 'sin estrenar: el historial');
      await LiveRecents.add('p1', all[0]);
      await LiveRecents.remove('p1', LiveRules.keyOf(all[0]));
      expect(await LiveRecents.read('p1'), isEmpty);
      expect(await LiveRecents.readAll(), isEmpty);
      expect([for (final g in await source.groups()) g.id],
          isNot(contains('recents')));
      expect(await LiveRecents.read('p2'), isNull, reason: 'cada lista, lo suyo');
      await LiveRecents.add('p1', all[1]);
      expect(await LiveRecents.read('p1'), [all[1].id]);
    });

    test('se respeta el máximo elegido', () async {
      final source = LiveChannelSource(p);
      final all = await source.page(await groupOf(source, 'c:p1d'), 0);
      await liveRecentsCount.write(10);
      for (final i in all) {
        await LiveRecents.add('p1', i);
      }
      expect((await groupOf(source, 'recents')).count, 10);
    });
  });

  group('CH± recorre la lista desde la que se abrió', () {
    test('todos, categoría, favoritos, recientes y filtro', () async {
      final source = LiveChannelSource(p);
      final sport = await source.page(await groupOf(source, 'c:p1d'), 0);
      final news = await source.page(await groupOf(source, 'c:p1n'), 0);
      for (final i in [sport[7], news[1], sport[2]]) {
        await source.toggleFavorite(i);
        await LiveRecents.add('p1', i);
      }
      final groups = [
        for (final id in ['all', 'c:p1n', 'favorites', 'recents'])
          await groupOf(source, id),
        await source.search('a'),
      ];
      for (final g in groups) {
        final expected = [for (final i in await source.page(g, 0)) i.id];
        expect(expected, contains('n2'));
        LiveZapQueue.openingFrom(source, g);
        final zap = (await LiveZapQueue.open(news[1]))!;
        // La primera ventana: 30 canales a cada lado.
        expect([for (final i in zap.items) i.id], expected.take(32),
            reason: g.id);
      }
      // Desde fuera de una lista (Inicio, Google TV, un enlace): su categoría.
      final outside = (await LiveZapQueue.open(news[1]))!;
      expect([for (final i in outside.items) i.id], ['n1', 'n2', 'n3']);
    });

    test('resultados de la búsqueda, también de varias listas, sin los ocultos',
        () async {
      final q = xtreamList('p2', 'Otra');
      await harnessDb.insertPlaylist(q);
      await seedXtream(harnessDb, playlistId: 'p2');
      await LiveRules.setHidden('p1', ['d4'], true);
      final own = LiveChannelSource(p);
      final zeta = (await own.page(await own.search('zeta'), 0)).single;
      LiveZapQueue.openingFromChannels([(p, 'd3'), (p, 'd4'), (p, 'n1')]);
      var zap = (await LiveZapQueue.open(zeta))!;
      expect([for (final i in zap.items) i.id], ['d3', 'n1']);
      expect(zap.isWhole, isTrue);

      LiveZapQueue.openingFromChannels([(q, 'n1'), (p, 'n1'), (q, 'd2')]);
      zap = (await LiveZapQueue.open(zeta))!;
      expect([for (final i in zap.items) zap.playlistOf(i).id],
          ['p1', 'p2'],
          reason: 'el `n1` de p2 no puede ir junto al que se ve');
      expect(zap.items.last.url, startsWith('http://p2.test/'));
      expect(zap.reaches(q), isTrue);

      LiveZapQueue.openingFromChannels([(p, 'd3')]);
      LiveZapQueue.openingFrom(null);
      zap = (await LiveZapQueue.open(zeta))!;
      expect(zap.items, hasLength(3), reason: 'cancelada: la categoría');
    });
  });

  group('todas las fuentes', () {
    test('mezcla favoritos y filtro, y cada canal sigue siendo de su lista',
        () async {
      final q = xtreamList('p2', 'Otra');
      await harnessDb.insertPlaylist(q);
      await seedXtream(harnessDb, playlistId: 'p2');
      final source = LiveMultiSource(p, [q, p]);
      final groups = await source.groups();
      expect([for (final g in groups) g.id], [
        'favorites', 'p1/all', 'p1/c:p1n', 'p1/c:p1d', //
        'p2/all', 'p2/c:p2n', 'p2/c:p2d',
      ]);
      expect(groups[4].name, 'Otra');
      final other = (await source.page(groups[5], 0)).first;
      expect(other.url, startsWith('http://p2.test/'));
      expect(AppState.currentPlaylist!.id, 'p1', reason: 'se repone');
      expect(source.playlistOf(other).id, 'p2');
      expect(await source.indexOfId(groups[5], source.idOf(other)), 0);

      // El mismo id en las dos listas: son canales distintos.
      final own = (await source.page(groups[2], 0)).first;
      expect(own.id, other.id);
      expect(source.idOf(own), isNot(source.idOf(other)));
      expect(await source.toggleFavorite(other), isTrue);
      final fav = await groupOf(source, 'favorites');
      expect(fav.ids, [source.idOf(other)]);
      expect((await source.page(fav, 0)).single.url, other.url);

      final found = await source.search('zeta');
      expect(found.count, 2);
      expect([for (final i in await source.page(found, 0)) i.url],
          [own.url, other.url]);

      await LiveRecents.add('p1', own);
      await LiveRecents.add('p2', other);
      expect((await groupOf(source, 'recents')).ids,
          [source.idOf(other), source.idOf(own)]);
    });
  });

  group('cola de zapping', () {
    test('es la del grupo de origen; sin él, la de la categoría', () async {
      final source = LiveChannelSource(p);
      final all = await groupOf(source, 'all');
      final item = (await source.page(all, 5, limit: 1)).single;
      LiveZapQueue.openingFrom(source, all);
      expect((await LiveZapQueue.open(item))!.items, hasLength(33));
      final alone = (await LiveZapQueue.open(item))!;
      expect(alone.group.id, 'c:p1d');
      expect(alone.items, hasLength(30));
      LiveZapQueue.openingFrom(source, await groupOf(source, 'c:p1n'));
      expect((await LiveZapQueue.open(item))!.group.id, 'c:p1d',
          reason: 'un grupo en el que no está no sirve');
    });

    test('M3U: el número es el puesto en el grupo, no en la ventana', () async {
      final m = m3uList();
      AppState.currentPlaylist = m;
      await harnessDb.insertPlaylist(m);
      await harnessDb.insertCategories([liveCategory('m1', 'c', 'C')]);
      await harnessDb.insertM3uItems(
          [for (var i = 0; i < 300; i++) m3uChannel('i$i', 'Canal $i')]);
      final source = LiveChannelSource(m);
      final g = await groupOf(source, 'c:c');
      final item = (await source.page(g, 200, limit: 1)).single;
      LiveZapQueue.openingFrom(source, g);
      final zap = (await LiveZapQueue.open(item))!;
      expect(zap.items.length, 61);
      expect(zap.numberOf(item), 201);
      expect(zap.numberOf(zap.items.first), 171);
      expect((await zap.reach(5))!.name, 'Canal 4');
      expect(zap.numberOf((await zap.reach(5))!), 5);
    });

    test('un grupo enorme se da por ventanas y se corre al acercarse', () async {
      await harnessDb.insertLiveStreams([
        for (var i = 0; i < 5000; i++)
          channel('g$i', 'G $i', 'p1n', number: 1000 + i),
      ]);
      final source = LiveChannelSource(p);
      final g = await groupOf(source, 'c:p1n');
      Future<dynamic> at(int i) async =>
          (await source.page(g, i, limit: 1)).single;
      final item = await at(3000);
      LiveZapQueue.openingFrom(source, g);
      final zap = (await LiveZapQueue.open(item))!;
      expect(zap.items.length, 61, reason: 'pequeña para arrancar');
      expect(zap.numberOf(item), item.liveStream!.number);
      final wide = await zap.follow(item);
      expect(wide!.length, LiveZapQueue.maxItems);
      expect(wide.any((i) => i.id == item.id), isTrue);
      expect(await zap.follow(item), isNull, reason: 'ya está en el centro');
      final far = await zap.reach(1000 + 4990);
      expect(far!.name, 'G 4990');
      expect(zap.items.last.name, 'G 4999');
      expect(zap.items.length, LiveZapQueue.maxItems);
      expect(await zap.follow(far), isNull, reason: 'no hay más por ese lado');
    });
  });

  group('archivo', () {
    test('M3U: todos los dialectos acaban en días, tipo y plantilla', () async {
      Future<String?> rec(String attributes, {String header = '#EXTM3U'}) async =>
          M3uParser.parseM3u('m1',
                  '$header\n#EXTINF:-1 $attributes,Canal\nhttp://x/live/u/p/1.ts')
              .single
              .tvgRec;
      expect(await rec('tvg-rec="7"'), '7');
      expect(await rec('timeshift="3" tvg-rec="0"'), '3');
      expect(await rec('catchup="shift" catchup-days="5"'), '5;shift;');
      expect(
          await rec('catchup="default" catchup-days="2" '
              'catchup-source="http://a/{utc}?x=1,2"'),
          '2;default;http://a/{utc}?x=1,2');
      expect(await rec('catchup-type="flussonic"'), '3;flussonic;');
      expect(await rec('tvg-id="x"'), isNull);
      expect(await rec('catchup="none" catchup-days="3"'), isNull);
      expect(await rec('tvg-id="x"', header: '#EXTM3U catchup="xc" catchup-days="4"'),
          '4;xc;');
      expect(
          await rec('catchup="shift" catchup-days="1"',
              header: '#EXTM3U catchup="xc" catchup-days="4"'),
          '1;shift;',
          reason: 'lo del canal manda');
    });

    // Lista, guía, zapeo (y con él, el rótulo) en los dos tipos de lista.
    for (final xtream in [true, false]) {
      test('un canal tiene UN número en toda la app (${xtream ? 'Xtream' : 'M3U'})',
          () async {
        final l = xtream ? xtreamList('u') : m3uList('u');
        AppState.currentPlaylist = l;
        await harnessDb.insertPlaylist(l);
        await harnessDb.insertCategories([
          for (final c in ['a', 'b', 'oculta']) liveCategory('u', c, c),
        ]);
        // Los tres primeros, ocultos; los pares, sin número del proveedor.
        String cat(int i) => i < 3 ? 'oculta' : (i.isEven ? 'a' : 'b');
        // Y uno con un 0, que es lo mismo que nada.
        int? own(int i) => i == 7 ? 0 : (i.isEven ? null : 500 + i);
        if (xtream) {
          await harnessDb.insertLiveStreams([
            for (var i = 0; i < 12; i++)
              channel('i$i', 'N${99 - i}', cat(i),
                  playlistId: 'u', number: own(i)),
          ]);
        } else {
          await harnessDb.insertM3uItems([
            for (var i = 0; i < 12; i++)
              m3uChannel('i$i', 'N${99 - i}',
                  playlistId: 'u',
                  category: cat(i),
                  rec: (own(i) ?? 0) == 0 ? null : '0;;;#${own(i)}'),
          ]);
        }
        await UserPreferences.setHiddenCategories(['oculta']);
        final guide = {
          for (final r in await EpgChannels(harnessDb).load('u', l.type))
            r.id: r.number,
        };
        expect(guide['i3'], 503);
        expect(guide['i4'], 5);
        expect(guide['i7'], 8);
        for (final order in LiveChannelOrder.values) {
          await LiveRules.setChannelOrder('u', order);
          final source = LiveChannelSource(l);
          await source.toggleFavorite((await source.page(
                  await groupOf(source, 'all'), 0))
              .firstWhere((i) => source.idOf(i) == 'i8'));
          for (final id in ['all', 'c:a', 'c:b', 'favorites']) {
            final g = await groupOf(source, id);
            final items = await source.page(g, 0);
            if (items.isEmpty) continue;
            LiveZapQueue.openingFrom(source, g);
            final zap = (await LiveZapQueue.open(items.first))!;
            expect(zap.items, hasLength(items.length));
            for (final (at, i) in items.indexed) {
              final n = guide[source.idOf(i)];
              expect(source.numberOf(i), n, reason: '$order $id $at');
              expect(zap.numberOf(i), n, reason: '$order $id $at');
              expect(await source.indexOfNumber(g, n!), at,
                  reason: 'escribirlo lleva a él: $order $id');
              expect((await zap.reach(n))!.id, i.id);
            }
          }
        }
      });
    }

    test('M3U: el número va en el cuarto campo y lo guardado antes se lee igual',
        () async {
      String? rec(String attributes) => M3uParser.parseM3u('m1',
              '#EXTM3U\n#EXTINF:-1 $attributes,Canal\nhttp://x/1.ts')
          .single
          .tvgRec;
      expect(rec('tvg-chno="12"'), '0;;;#12');
      expect(rec('tvg-chno="12" tvg-rec="7"'), '7;;;#12');
      expect(rec('channel-number="5" catchup="shift" catchup-days="2"'),
          '2;shift;;#5');
      expect(rec('tvg-chno="x"'), isNull);
      expect(rec('tvg-rec="7"'), '7', reason: 'sin número, como siempre');
      final full = rec('tvg-chno="9" catchup="default" catchup-days="2" '
          'catchup-source="http://a/{utc};b"')!;
      expect(M3uCatchup.numberOf(full), 9);
      expect(M3uCatchup.decode(full)!.source, 'http://a/{utc};b');
      expect(M3uCatchup.decode('0;;;#12'), isNull, reason: 'no tiene archivo');

      // Filas de versiones anteriores.
      for (final (old, days, type, source) in [
        ('7', 7, '', ''),
        ('5;shift;', 5, 'shift', ''),
        ('2;default;http://a/{utc}?x=1;y=2', 2, 'default',
            'http://a/{utc}?x=1;y=2'),
      ]) {
        final c = M3uCatchup.decode(old)!;
        expect((c.days, c.type, c.source), (days, type, source));
        expect(M3uCatchup.numberOf(old), isNull);
      }
      for (final old in [null, '', '0', 'no']) {
        expect(M3uCatchup.decode(old), isNull);
        expect(M3uCatchup.numberOf(old), isNull);
      }
    });

    test('M3U con números: orden, salto y zapeo; las filas viejas, por puesto',
        () async {
      final m = m3uList();
      AppState.currentPlaylist = m;
      await harnessDb.insertPlaylist(m);
      await harnessDb.insertCategories(
          [liveCategory('m1', 'c', 'C'), liveCategory('m1', 'v', 'Viejas')]);
      await harnessDb.insertM3uItems([
        m3uChannel('a', 'A', rec: '0;;;#30'),
        m3uChannel('b', 'B', rec: '7;shift;;#4'),
        m3uChannel('x', 'Sin número', rec: '7'),
        m3uChannel('c', 'C', rec: '2;default;http://a/1;#100'),
        m3uChannel('v1', 'V1', category: 'v', rec: '3;shift;'),
        m3uChannel('v2', 'V2', category: 'v'),
      ]);
      final source = LiveChannelSource(m);
      expect(await source.hasNumbers(), isTrue);
      expect(await names(source, 'c:c'), ['A', 'B', 'Sin número', 'C']);
      var g = await groupOf(source, 'c:c');
      expect(await source.indexOfNumber(g, 4), 1);
      expect(await source.indexOfNumber(g, 5), 0, reason: 'el siguiente: 30');
      expect(await source.indexOfNumber(g, 101), isNull);
      // Las viejas son la 5.ª y la 6.ª de la lista: ese es su número.
      final old = await groupOf(source, 'c:v');
      expect(await source.indexOfNumber(old, 6), 1);
      expect(await source.indexOfNumber(old, 2), 0, reason: 'el siguiente: 5');
      expect(await source.indexOfNumber(old, 7), isNull);

      final items = await source.page(g, 0);
      LiveZapQueue.openingFrom(source, g);
      final zap = (await LiveZapQueue.open(items[0]))!;
      expect([for (final i in items) zap.numberOf(i)], [30, 4, 3, 100]);
      final refs = await EpgChannels(harnessDb).load('m1', m.type);
      expect([for (final r in refs.take(4)) r.number], [30, 4, 3, 100]);
      expect(refs[1].archiveDays, 7);

      await source.toggleFavorite(items[1]);
      await LiveRules.setChannelOrder('m1', LiveChannelOrder.number);
      expect(await names(source, 'c:c'), ['B', 'A', 'C', 'Sin número']);
      g = await groupOf(source, 'c:c');
      expect(await source.indexOfNumber(g, 100), 2);
      expect(
          await source.indexOfNumber(await groupOf(source, 'favorites'), 4), 0);
    });

    test('M3U: cada tipo pide el archivo a su manera', () async {
      final start = DateTime(2026, 5, 4, 21, 30);
      final utc = start.millisecondsSinceEpoch ~/ 1000;
      final now = start.add(const Duration(hours: 2));
      Future<String?> url(String? rec, [String live = 'http://h/ch/1']) async {
        final m = m3uList();
        return LiveArchive.url(m, 'x',
            start: start,
            minutes: 60,
            m3uItem: m3uChannel('x', 'X', url: live, rec: rec));
      }

      expect(await url(null), isNull);
      expect(await url('3', 'http://h:80/live/u/p/77.ts'),
          'http://h:80/timeshift/u/p/60/2026-05-04:21-30/77.ts');
      expect(await url('3', 'http://h:80/u/p/77'),
          'http://h:80/timeshift/u/p/60/2026-05-04:21-30/77.ts');
      expect(await url('3'), startsWith('http://h/ch/1?utc=$utc&lutc='));
      expect(await url('3;shift;', 'http://h/1?t=2'),
          startsWith('http://h/1?t=2&utc=$utc&lutc='));
      expect(await url(r'3;append;?from=${start}&len={duration}&to=${end}'),
          'http://h/ch/1?from=$utc&len=3600&to=${utc + 3600}');
      expect(await url(r'3;append;?utc=${start}', 'http://h/1.ts?t=1'),
          'http://h/1.ts?t=1&utc=$utc',
          reason: 'la dirección ya traía parámetros');
      expect(await url('3;default;http://a/{Y}{m}{d}/{H}{M}{S}-{duration:60}.ts'),
          'http://a/20260504/213000-60.ts');
      expect(await url('3;flussonic;', 'http://h/151/mpegts?token=a'),
          'http://h/151/timeshift_abs-$utc.ts?token=a');
      final hls = await url('3;flussonic;', 'http://h/325/index.m3u8?token=a');
      expect(hls, startsWith('http://h/325/timeshift_rel-'));
      expect(hls, endsWith('.m3u8?token=a'));
      expect(now.isAfter(start), isTrue);
    });

    test('Xtream: la hora es la del panel, no la del aparato', () async {
      expect(LiveArchive.offsetFrom('2026-07-01 14:00:03', 1782907200),
          const Duration(hours: 2));
      expect(LiveArchive.offsetFrom('2026-07-01 17:30:00', 1782907200),
          const Duration(hours: 5, minutes: 30));
      expect(LiveArchive.offsetFrom('', 1782907200), isNull);
      expect(LiveArchive.offsetFrom('2026-07-01 14:00:00', 0), isNull);
      await harnessDb.into(harnessDb.serverInfos).insert(
          ServerInfosCompanion.insert(
              playlistId: 'p1',
              url: 'x',
              port: '80',
              httpsPort: '',
              serverProtocol: 'http',
              rtmpPort: '',
              timezone: 'Europe/Madrid',
              timestampNow: 1782907200,
              timeNow: '2026-07-01 14:00:00'));
      expect(
          await LiveArchive.url(p, 'n1',
              start: DateTime.utc(2026, 7, 1, 10), minutes: 45),
          'http://p1.test/timeshift/u/p/45/2026-07-01:12-00/n1.ts');
    });

    test('la sincronización guarda el archivo del canal', () async {
      final source = LiveChannelSource(p);
      final items = await source.page(await groupOf(source, 'c:p1n'), 0);
      expect([for (final i in items) LiveArchive.daysOf(i)], [3, 0, 0]);
    });
  });

  group('conexiones de la cuenta', () {
    Future<void> account(String max) =>
        harnessDb.insertOrUpdateUserInfo(UserInfo(
            playlistId: 'p1',
            username: 'u',
            password: 'p',
            message: '',
            auth: 1,
            status: 'Active',
            expDate: '',
            isTrial: '0',
            activeCons: '0',
            createdAt: '',
            maxConnections: max,
            allowedOutputFormats: const []));
    Future<void> download() => harnessDb.into(harnessDb.downloads).insert(
        DownloadsCompanion.insert(
            contentId: '1',
            contentType: 'vod',
            title: 't',
            addedAt: 1,
            playlistId: 'p1',
            status: const Value('downloading')));

    test('una sola: vista previa solo si la app no usa ninguna', () async {
      await account('1');
      expect(await LiveConnections.max(p), 1);
      expect(await LiveConnections.mayPreview(p), isTrue);
      await download();
      expect(await LiveConnections.mayPreview(p), isFalse);
      await account('2');
      expect(await LiveConnections.mayPreview(p), isTrue);
      PlayerState.isPlayerActive = true;
      expect(await LiveConnections.mayPreview(p), isFalse,
          reason: 'nunca junto al reproductor');
    });

    test('sin dato se supone una', () async {
      await account('');
      expect(await LiveConnections.max(p), isNull);
      expect(await LiveConnections.max(m3uList()), isNull);
      await download();
      expect(await LiveConnections.mayPreview(p), isFalse);
    });
  });

  test('30.000 canales: páginas, orden y filtro sin cargar la lista', () async {
    final big = xtreamList('big');
    await harnessDb.insertPlaylist(big);
    await harnessDb.insertCategories([liveCategory('big', 'x', 'X')]);
    await harnessDb.insertLiveStreams([
      for (var i = 0; i < 30000; i++)
        channel('$i', 'Canal ${(i * 7919) % 30000}', 'x',
            playlistId: 'big', number: 30000 - i),
    ]);
    AppState.currentPlaylist = big;
    final source = LiveChannelSource(big);
    Future<(T, int)> timed<T>(Future<T> Function() run) async {
      final w = Stopwatch()..start();
      return (await run(), w.elapsedMilliseconds);
    }

    final (groups, a) = await timed(source.groups);
    final all = groups.firstWhere((g) => g.id == 'all');
    final (last, b) = await timed(() => source.page(all, 29900));
    expect(last, hasLength(100));
    await LiveRules.setChannelOrder('big', LiveChannelOrder.name);
    await source.groups();
    final (sorted, c) = await timed(() => source.page(all, 15000));
    final folded = [for (final i in sorted) i.name.toLowerCase()];
    expect(folded, [...folded]..sort());
    final (_, d) = await timed(() => source.page(all, 20000));
    // La interfaz tiene que poder pintar mientras tanto.
    var longest = 0;
    final beat = Stopwatch()..start();
    void tick() {
      final ms = beat.elapsedMilliseconds;
      if (ms > longest) longest = ms;
      beat.reset();
    }

    final beating =
        Timer.periodic(const Duration(milliseconds: 1), (_) => tick());
    final (found, e) = await timed(() => source.search('canal 1234'));
    tick();
    beating.cancel();
    expect(longest, lessThan(e ~/ 3), reason: 'por tandas, no de una vez');
    await source.groups();
    final (_, again) = await timed(() => source.search('canal 12'));
    expect(again, lessThan(e ~/ 3), reason: 'el índice se conserva');
    await LiveRules.setHidden('big', ['1'], true);
    await source.groups();
    expect((await source.search('canal 7919')).count, 2,
        reason: 'lo oculto lo rehace: quedan 17919 y 27919');
    // 1234, 11234, 21234 y del 12340 al 12349.
    expect(found.count, 13);
    // ignore: avoid_print
    print('30.000: grupos $a ms, última página $b ms, '
        'ordenar $c ms, página ordenada $d ms, filtrar $e ms '
        '(parada más larga $longest ms), otra vez $again ms');
    expect(d, lessThan(500));
  });
}
