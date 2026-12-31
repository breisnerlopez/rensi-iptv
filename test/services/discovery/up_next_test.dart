import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import 'discovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Discovery d;
  Future<String> only() async {
    final l = await d.upNext();
    expect(l.length, lessThanOrEqualTo(1));
    return code(l.firstOrNull);
  }

  tearDown(() => d.close());

  group('siguiente episodio', () {
    setUp(() => d = Discovery());

    test('T1 E3 al 96 % → T1 E4 (criterio del plan)', () async {
      await d.series('s', 'Dark (2017)', seasons: {1: [1, 2, 3, 4, 5]});
      await d.watch('s', 1, 1, ago: 30);
      await d.watch('s', 1, 2, ago: 20);
      await d.watch('s', 1, 3);
      final i = (await d.upNext()).single;
      expect(code(i), '1x4 next');
      expect(i.title, 'Dark');
      expect(i.remaining, 1);
      expect(i.toWatchHistory()!.streamId, 's-1-4');
      expect(i.toWatchHistory()!.seriesId, 's');
    });

    test('a medias → ese mismo, con su posición', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      await d.watch('s', 1, 1, ago: 9);
      await d.watch('s', 1, 2, pct: 40);
      final i = (await d.upNext()).single;
      expect(code(i), '1x2 resume');
      expect(i.progress, closeTo(.4, .001));
      expect(i.resumePosition, const Duration(seconds: 1200));
    });

    test('abierto sin querer no cuenta', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      await d.watch('s', 1, 1, ago: 9);
      await d.watch('s', 1, 3, pct: .5);
      expect(await only(), '1x2 next');
      await d.series('o', 'Otra', seasons: {1: [1]});
      await d.watch('o', 1, 1, pct: .5);
      expect(await only(), '1x2 next', reason: 'Otra no está empezada');
    });

    test('menos de un minuto por ver es visto, igual que en la ficha',
        () async {
      await d.series('s', 'Corta', seasons: {1: [1, 2]});
      await d.db.customStatement(
          "UPDATE episodes SET duration_secs = 600 WHERE series_id = 's'");
      await d.watch('s', 1, 1);
      await d.db.customStatement('UPDATE watch_histories '
          'SET watch_duration = 550000, total_duration = 600000');
      expect(await only(), '1x2 next');
    });

    test('cruza de temporada', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2], 2: [1, 2]});
      await d.watch('s', 1, 2);
      expect(await only(), '2x1 next');
    });

    test('cruza aunque falte una temporada entera', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2], 4: [3, 4]});
      await d.watch('s', 1, 2);
      expect(await only(), '4x3 next');
    });

    test('un hueco del proveedor no la detiene', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 5]});
      await d.watch('s', 1, 2);
      expect(await only(), '1x5 next');
    });

    test('terminada: no se propone', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2], 2: [1]});
      await d.watch('s', 2, 1);
      expect(await only(), '—');
    });

    test('un capítulo saltado al principio no la revive', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      await d.watch('s', 1, 2, ago: 5);
      await d.watch('s', 1, 3);
      expect(await only(), '—');
    });

    test('manda lo último visto, no el número más alto', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3], 2: [1, 2, 3]});
      await d.watch('s', 2, 1, ago: 50);
      await d.watch('s', 1, 1);
      expect(await only(), '1x2 next');
    });

    test('se salta los que ya vio por delante', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3, 4]});
      await d.watch('s', 1, 2, ago: 9);
      await d.watch('s', 1, 3, ago: 8);
      await d.watch('s', 1, 1);
      expect(await only(), '1x4 next');
    });

    test('temporada marcada de golpe: desde el final', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3], 2: [1]});
      for (final n in [3, 1, 2]) {
        await d.watch('s', 1, n);
      }
      expect(await only(), '2x1 next');
    });

    test('la está viendo otra vez', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      for (final n in [1, 2, 3]) {
        await d.watch('s', 1, n, ago: 1000 - n);
      }
      expect(await only(), '—');
      await d.watch('s', 1, 1);
      expect(await only(), '1x2 rewatch');
    });

    test('panel sin numerar: por orden de llegada', () async {
      await d.series('s', 'Dark');
      for (final id in ['a', 'b', 'c']) {
        await d.db.customStatement(
          'INSERT INTO episodes (series_id, episode_id, episode_num, title, '
          "season, playlist_id) VALUES ('s', ?, 0, ?, 1, 'p1')",
          [id, 'Ep $id'],
        );
      }
      await d.watch('s', 1, 1, stream: 'a');
      final i = (await d.upNext()).single;
      expect(i.episode!.streamId, 'b');
      expect(code(i), '1x2 next');
    });
  });

  group('especiales', () {
    setUp(() => d = Discovery());

    test('no se encadenan al terminar la serie', () async {
      await d.series('s', 'Dark', seasons: {0: [1, 2], 1: [1, 2]});
      await d.watch('s', 1, 2);
      expect(await only(), '—');
    });

    test('ver uno no cambia por dónde se iba', () async {
      await d.series('s', 'Dark', seasons: {0: [1, 2], 1: [1, 2, 3, 4]});
      await d.watch('s', 1, 2, ago: 9);
      await d.watch('s', 0, 1);
      expect(await only(), '1x3 next');
    });

    test('a medias, se puede reanudar', () async {
      await d.series('s', 'Dark', seasons: {0: [1], 1: [1, 2]});
      await d.watch('s', 0, 1, pct: 30);
      expect(await only(), '0x1 resume');
    });

    test('si solo vio especiales, empieza por el principio', () async {
      await d.series('s', 'Dark', seasons: {0: [1], 1: [1, 2]});
      await d.watch('s', 0, 1);
      expect(await only(), '1x1 next');
    });
  });

  group('varias fuentes y versiones', () {
    test('una tarjeta por obra, en la versión que venía usando', () async {
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.series('a', 'ES | Dark (2017) 4K', seasons: {1: [1, 2, 3]});
      await d.series('b', 'Dark (2017) LATINO', seasons: {1: [1, 2, 3]});
      await d.series('c', 'Dark (2017)', p: 'p2', seasons: {1: [1, 2, 3]});
      await d.watch('c', 1, 1, p: 'p2');
      await d.watch('a', 1, 1, ago: 30);
      final i = (await d.upNext()).single;
      expect(code(i), '1x2 next');
      expect(i.version.key, 'p2|c');
      expect(i.work.versions, hasLength(3));
    });

    test('lo visto en una cuenta en todas', () async {
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.series('a', 'Dark (2017)', seasons: {1: [1, 2, 3, 4]});
      await d.series('b', 'Dark (2017)', p: 'p2', seasons: {1: [1, 2, 3, 4]});
      await d.watch('a', 1, 1, ago: 30);
      await d.watch('b', 1, 2, ago: 20, p: 'p2');
      await d.watch('b', 1, 3, ago: 10, p: 'p2');
      await d.watch('a', 1, 2, ago: 5);
      final i = (await d.upNext()).single;
      expect(code(i), '1x4 next');
      expect(i.version.key, 'p1|a');
    });

    test('si a la suya le falta el siguiente, lo da otra', () async {
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.series('a', 'Dark (2017)', seasons: {1: [1, 2, 4]});
      await d.series('b', 'Dark (2017)', p: 'p2', seasons: {1: [1, 2, 3, 4]});
      await d.watch('a', 1, 2);
      final i = (await d.upNext()).single;
      expect(code(i), '1x3 next');
      expect(i.version.key, 'p2|b');
    });

    test('dos numeraciones distintas no se mezclan', () async {
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.series('a', 'Anime (2017)',
          seasons: {1: List.generate(24, (i) => i + 1)});
      await d.series('b', 'Anime (2017)', p: 'p2', seasons: {
        1: List.generate(12, (i) => i + 1),
        2: List.generate(12, (i) => i + 1),
      });
      await d.watch('a', 1, 24);
      expect(await only(), '—', reason: 'el T2 E1 de la otra ya lo vio');
    });

    test('el id de TMDb junta títulos traducidos y separa los que no son',
        () async {
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.series('a', 'La casa de papel', tmdb: 71446, seasons: {1: [1]});
      await d.series('b', 'Money Heist',
          p: 'p2', tmdb: 71446, seasons: {1: [1, 2]});
      await d.series('c', 'La casa de papel', p: 'p2', tmdb: 9, seasons: {
        1: [1, 2, 3],
      });
      await d.watch('a', 1, 1);
      final i = (await d.upNext()).single;
      expect(code(i), '1x2 next');
      expect(i.version.key, 'p2|b');
    });

    test('sin año, dos series distintas con el mismo nombre no se juntan',
        () async {
      d = Discovery();
      await d.series('a', 'Galactica', seasons: {1: [1]});
      await d.series('b', 'Galactica (1978)', seasons: {1: [1, 2]});
      await d.series('c', 'Galactica (2004)', seasons: {1: [1, 2]});
      await d.watch('a', 1, 1);
      expect(await only(), '—');
    });

    test('M3U: aunque los ids cambien al actualizar la lista', () async {
      d = Discovery(playlists: [m3u('m')]);
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      await d.watch('Dark#1', 1, 1, p: 'm', stream: 'Dark-1-1');
      expect(await only(), '1x2 next');
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      final i = (await d.upNext()).single;
      expect(code(i), '1x2 next');
      expect(i.episode!.streamId, 'Dark-1-2');
    });

    test('M3U: lo que ya no está en la lista no se propone', () async {
      d = Discovery(playlists: [m3u('m')]);
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      await d.watch('Dark#1', 1, 1, p: 'm', stream: 'Dark-1-1');
      await d.loadM3u('m', {'Dark': {1: [1, 3]}});
      expect(await only(), '1x3 next');
    });

    test('la fuente borrada no deja tarjetas', () async {
      d = Discovery();
      await d.series('z', 'Dark', p: 'gone', seasons: {1: [1, 2]});
      await d.watch('z', 1, 1, p: 'gone');
      expect(await only(), '—');
    });

    test('lo recibido por casting cuenta para su lista', () async {
      d = Discovery();
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      await d.watch('s', 1, 1, p: '__cast__:movil');
      await d.db.customStatement(
          "UPDATE watch_histories SET provider_id = 'p1'");
      expect(await only(), '1x2 next');
    });

    test('historial antiguo sin enlace a la serie', () async {
      d = Discovery();
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      await d.watch('s', 1, 2, linked: false);
      expect(await only(), '1x3 next');
    });
  });

  group('sin episodios descargados', () {
    setUp(() => d = Discovery());

    test('reciente: se ofrece la ficha, con el último que se sabe', () async {
      await d.series('s', 'Dark');
      await d.watch('s', 1, 3, title: 'Dark · T1 E3 · Título');
      final i = (await d.upNext()).single;
      expect(code(i), 'open 1x3');
      expect(i.toWatchHistory(), isNull);
    });

    test('ni siquiera se sabe el número', () async {
      await d.series('s', 'Dark');
      await d.watch('s', 1, 3, title: 'Algo');
      expect(await only(), 'open');
    });

    test('de hace meses no se propone: puede estar terminada', () async {
      await d.series('s', 'Dark');
      await d.watch('s', 1, 3, title: 'T1 E3', ago: 24 * 60);
      expect(await only(), '—');
    });

    test('número escrito en el título', () {
      const f = DiscoveryLibrary.keyFromTitle;
      expect(f('Dark S01 E03'), (1, 3));
      expect(f('Dark · T2 E11 · Final'), (2, 11));
      expect(f('Dark 3x04'), (3, 4));
      expect(f('Dark Season 2 Episode 5'), (2, 5));
      expect(f('Dark S1E3'), (1, 3));
      expect(f('1899'), isNull);
      expect(f('Episodio 3'), isNull);
    });
  });

  group('visibilidad', () {
    setUp(() async {
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.category('c1', 'Drama');
      await d.series('s', 'Dark (2017)', seasons: {1: [1, 2]});
      await d.watch('s', 1, 1);
    });

    test('categoría oculta', () async {
      expect(await only(), '1x2 next');
      await UserPreferences.setHiddenCategories(['c1']);
      expect(await only(), '—');
    });

    test('categoría bloqueada con PIN', () async {
      await UserPreferences.setLockedCategories(['c1']);
      expect(await only(), '—');
    });

    test('copia oculta: se propone la visible, con lo visto en la otra',
        () async {
      await d.series('x', 'Dark (2017)',
          p: 'p2', category: 'c9', seasons: {1: [1, 2, 3]});
      await UserPreferences.setHiddenCategories(['c1']);
      final i = (await d.upNext()).single;
      expect(i.version.key, 'p2|x');
      expect(code(i), '1x2 next');
    });

    test('categorías de adultos: nunca', () async {
      await d.category('c7', 'XXX | Series');
      await d.series('x', 'Cosas', category: 'c7', seasons: {1: [1, 2]});
      await d.watch('x', 1, 1);
      final l = await d.upNext();
      expect(l.map((i) => i.title), ['Dark']);
    });

    test('qué nombres de categoría son de adultos', () {
      const f = DiscoveryScope.isAdultCategory;
      for (final n in [
        'XXX', 'ADULTOS', 'Adultos +18', 'For Adults', '18+ Movies', //
        'Series Eróticas', 'VOD | PORN', 'Hentai', '+ 18',
      ]) {
        expect(f(n), isTrue, reason: n);
      }
      for (final n in [
        'Adult Swim', 'Drama', 'Acción 2018', 'Canal 18', 'Juvenil', //
        'Series 2018+', 'Young Adulthood',
      ]) {
        expect(f(n), isFalse, reason: n);
      }
    });
  });

  group('fila', () {
    setUp(() => d = Discovery());

    test('orden por última actividad y tope', () async {
      for (var i = 0; i < 40; i++) {
        await d.series('s$i', 'Serie $i', seasons: {1: [1, 2]});
        await d.watch('s$i', 1, 1, ago: i + 1);
      }
      final l = await d.upNext();
      expect(l, hasLength(DiscoveryService.limit));
      expect(l.first.title, 'Serie 0');
      expect(l.last.title, 'Serie 19');
    });

    test('las terminadas no vacían la fila', () async {
      for (var i = 0; i < 60; i++) {
        await d.series('s$i', 'Serie $i', seasons: {1: [1, if (i >= 55) 2]});
        await d.watch('s$i', 1, 1, ago: i + 1);
      }
      expect((await d.upNext()).map((i) => i.title),
          ['Serie 55', 'Serie 56', 'Serie 57', 'Serie 58', 'Serie 59']);
    });

    test('quitar, deshacer y volver a verla', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3]});
      await d.watch('s', 1, 1);
      final i = (await d.upNext()).single;
      await d.service.dismiss(i);
      expect(d.service.upNext, isEmpty);
      // Tras reiniciar la app.
      d.service.dispose();
      d.service = d.create();
      expect(await d.upNext(), isEmpty);
      await d.service.undoDismiss(i);
      expect(d.service.upNext, hasLength(1));
      await d.service.dismiss(d.service.upNext.single);
      d.now = d.now.add(const Duration(days: 1));
      await d.watch('s', 1, 2, ago: 0);
      expect(await only(), '1x3 next');
    });

    test('se rehace sola mientras alguien mira; si no, al volver', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2, 3, 4]});
      await d.watch('s', 1, 1);
      void listener() {}
      d.service.addListener(listener);
      await d.service.start();
      expect(code(d.service.upNext.single), '1x2 next');
      await d.watch('s', 1, 2, ago: 0);
      EventBus().emit('history_changed', null);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(code(d.service.upNext.single), '1x3 next');

      d.service.removeListener(listener);
      d.now = d.now.add(const Duration(hours: 1));
      await d.watch('s', 1, 3, ago: 0);
      EventBus().emit('history_changed', null);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(code(d.service.upNext.single), '1x3 next');
      await d.service.start();
      expect(code(d.service.upNext.single), '1x4 next');
    });

    test('no repite lo que ya está en «Seguir viendo»', () async {
      await d.series('s', 'Dark', seasons: {1: [1, 2]});
      await d.series('o', 'Otra', seasons: {1: [1, 2]});
      await d.watch('s', 1, 1, pct: 40);
      await d.watch('o', 1, 1);
      await d.upNext();
      expect(d.service.upNextRow().map((i) => i.title), ['Otra']);
      expect(d.service.upNextRow(besideContinueWatching: false), hasLength(2));
    });

    test('a medias en otra copia: se deja la posición lista en la que se abre',
        () async {
      d.trakt = TraktKnowledge.none;
      await d.series('a', 'Dark (2017)', seasons: {1: [1, 2]});
      await d.series('b', 'Dark (2017) 4K',
          category: 'c2', seasons: {1: [1, 2]});
      await d.watch('b', 1, 1, pct: 50);
      await UserPreferences.setHiddenCategories(['c2']);
      final i = (await d.upNext()).single;
      expect(i.version.id, 'a');
      expect(code(i), '1x1 resume');
      await d.service.preparePlayback(i);
      final h = await WatchHistoryService().getWatchHistory('p1', 'a-1-1');
      expect(h!.watchDuration, const Duration(seconds: 1500));
      expect(h.seriesId, 'a');
    });
  });
}
