import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/favorite.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/new_episodes.dart';

import 'discovery_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Discovery d;
  tearDown(() => d.close());

  int secs({int daysAgo = 0}) =>
      d.now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch ~/ 1000;

  Future<void> favorite(String id, {String p = 'p1'}) =>
      d.db.insertFavorite(Favorite(
        id: 'f-$p-$id',
        playlistId: p,
        contentType: ContentType.series,
        streamId: id,
        name: id,
        createdAt: d.now,
        updatedAt: d.now,
      ));

  /// Lo que hace una actualización del catálogo de Xtream.
  Future<void> syncXtream(Map<String, int> modified, {String p = 'p1'}) =>
      d.db.replaceSeriesStreams(p, [
        for (final e in modified.entries)
          d.seriesRow(e.key, 'Serie ${e.key}', p: p, modified: e.value),
      ]);

  test('huella compacta de ida y vuelta', () {
    final keys = {(1, 1), (1, 2), (1, 3), (1, 7), (2, 1), (0, 4)};
    expect(encodeKeys(keys), '0:4;1:1-3,7;2:1');
    expect(decodeKeys(encodeKeys(keys)), keys);
    expect(decodeKeys(''), isEmpty);
    expect(decodeKeys('basura;1:x;2:3'), {(2, 3)});
    d = Discovery();
  });

  group('M3U: exacta entre dos actualizaciones', () {
    setUp(() async {
      d = Discovery(playlists: [m3u('m')]);
      await d.loadM3u('m', {'Dark': {1: [1, 2]}, 'Otra': {1: [1]}});
      await favorite('Dark#1', p: 'm');
      expect(await d.afterCatalogueChange(), isEmpty,
          reason: 'la primera vez solo se toma nota');
    });

    test('llega un episodio de una serie de Mi lista', () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}, 'Otra': {1: [1, 2]}});
      final i = (await d.afterCatalogueChange()).single;
      expect(i.title, 'Dark', reason: 'Otra no la sigue');
      expect(i.episodes, [(1, 3)]);
      expect(i.known!.streamId, 'Dark-1-3');
    });

    test('actualizar sin cambios no inventa nada', () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2]}});
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('un episodio que desaparece y vuelve no es nuevo', () async {
      await d.loadM3u('m', {'Dark': {1: [1]}});
      await d.afterCatalogueChange();
      await d.loadM3u('m', {'Dark': {1: [1, 2]}});
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('se acumulan y se van al verlos', () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      await d.afterCatalogueChange();
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3], 2: [1]}});
      expect((await d.afterCatalogueChange()).single.episodes,
          [(1, 3), (2, 1)]);
      await d.watch('Dark#1', 1, 3, p: 'm', stream: 'Dark-1-3');
      await d.service.refresh();
      expect(d.service.newEpisodes.single.episodes, [(2, 1)]);
      await d.watch('Dark#1', 2, 1, p: 'm', stream: 'Dark-2-1');
      await d.service.refresh();
      expect(d.service.newEpisodes, isEmpty);
    });

    test('sobrevive a cerrar la app, y quitarla es definitivo', () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      await d.afterCatalogueChange();
      d.service.dispose();
      d.service = d.create();
      await d.service.refresh();
      await d.service.dismissNew(d.service.newEpisodes.single);
      expect(d.service.newEpisodes, isEmpty);
      d.service.dispose();
      d.service = d.create();
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('caduca al mes', () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      await d.afterCatalogueChange();
      d.now = d.now.add(const Duration(days: 31));
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('categoría bloqueada: ni en la fila ni en los avisos', () async {
      await d.service.setNotifications(true);
      await UserPreferences.setLockedCategories(['c1']);
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      expect(await d.afterCatalogueChange(), isEmpty);
      expect(d.notifier.shown, isEmpty);
    });

    test('mirar con la lista a medio descargar no lo vuelve todo nuevo',
        () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3, 4, 5, 6]}});
      await d.afterCatalogueChange();
      await d.service.dismissNew(d.service.newEpisodes.single);
      await d.loadM3u('m', {'Dark': {1: [6]}});
      expect(await d.afterCatalogueChange(), isEmpty);
      await d.loadM3u('m', {});
      expect(await d.afterCatalogueChange(), isEmpty);
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3, 4, 5, 6]}});
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('la lista cambió de numeración: se empieza de nuevo', () async {
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3, 4]}});
      await d.afterCatalogueChange();
      await d.service.dismissNew(d.service.newEpisodes.single);
      await d.db.customStatement('DELETE FROM m3u_episodes');
      await d.loadM3u('m', {'Dark': {7: [1, 2, 3, 4]}});
      expect(await d.afterCatalogueChange(), isEmpty);
    });
  });

  group('Xtream', () {
    setUp(() async {
      d = Discovery();
      await syncXtream({'a': secs(daysAgo: 9), 'b': secs(daysAgo: 9)});
      await d.openDetail('a', {1: [1, 2]}, modified: secs(daysAgo: 9));
      await d.watch('a', 1, 2);
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('el panel cambia la fecha: «Actualizada», y al abrirla, qué episodio',
        () async {
      await syncXtream({'a': secs(), 'b': secs()});
      final hint = (await d.afterCatalogueChange()).single;
      expect(hint.title, 'Serie a', reason: 'b ni la sigue');
      expect(hint.episodes, isEmpty);
      // La fila de siguiente aún no puede saberlo.
      expect(d.service.upNext, isEmpty);

      await d.openDetail('a', {1: [1, 2, 3]}, modified: secs());
      final exact = (await d.afterCatalogueChange()).single;
      expect(exact.episodes, [(1, 3)]);
      expect(exact.known!.streamId, 'a-1-3');
      expect(code(d.service.upNext.single), '1x3 next');
    });

    test('se abrió y no había episodios: el aviso se retira', () async {
      await syncXtream({'a': secs()});
      expect(await d.afterCatalogueChange(), hasLength(1));
      await d.openDetail('a', {1: [1, 2]}, modified: secs());
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('misma fecha, o más antigua: nada', () async {
      await syncXtream({'a': secs(daysAgo: 9)});
      expect(await d.afterCatalogueChange(), isEmpty);
      await syncXtream({'a': secs(daysAgo: 20)});
      expect(await d.afterCatalogueChange(), isEmpty);
    });

    test('el panel reordena todo su catálogo: no son novedades', () async {
      final ids = [for (var i = 0; i < 10; i++) 's$i'];
      await syncXtream({for (final i in ids) i: secs(daysAgo: 9)});
      for (final i in ids) {
        await favorite(i);
      }
      await d.afterCatalogueChange();
      await syncXtream({for (final i in ids) i: secs()});
      expect(await d.afterCatalogueChange(), isEmpty);
      // La siguiente, de verdad, sí.
      d.now = d.now.add(const Duration(days: 1));
      await syncXtream({
        for (final i in ids) i: i == 's3' ? secs() : secs(daysAgo: 1),
      });
      expect((await d.afterCatalogueChange()).single.title, 'Serie s3');
    });

    test('un episodio que ya tenía otra fuente no es nuevo', () async {
      await d.close();
      d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
      await d.series('a', 'Dark (2017)', seasons: {1: [1, 2, 3]});
      await d.series('b', 'Dark (2017)', p: 'p2', seasons: {1: [1, 2]});
      await favorite('a');
      await d.afterCatalogueChange();
      await d.episodes('b', {1: [3]}, p: 'p2');
      expect(await d.afterCatalogueChange(), isEmpty);
      await d.episodes('b', {1: [4]}, p: 'p2');
      final i = (await d.afterCatalogueChange()).single;
      expect(i.version.key, 'p2|b');
      expect(i.episodes, [(1, 4)]);
    });

    test('los especiales no se anuncian', () async {
      await d.episodes('a', {0: [1]});
      expect(await d.afterCatalogueChange(), isEmpty);
    });
  });

  group('notificación', () {
    setUp(() async {
      d = Discovery(playlists: [m3u('m')]);
      await d.loadM3u('m', {'Dark': {1: [1]}});
      await favorite('Dark#1', p: 'm');
      await d.afterCatalogueChange();
    });

    test('sin responder no avisa; ofrece activarla solo con novedades',
        () async {
      expect(d.service.canOfferNotifications, isFalse);
      await d.loadM3u('m', {'Dark': {1: [1, 2]}});
      await d.afterCatalogueChange();
      expect(d.notifier.asked, 0, reason: 'el permiso no se pide solo');
      expect(d.notifier.shown, isEmpty);
      expect(d.service.canOfferNotifications, isTrue);
      expect(await d.service.setNotifications(true), isTrue);
      expect(d.service.canOfferNotifications, isFalse);
    });

    test('una por novedad, sin repetir', () async {
      await UserPreferences.setLocale('es');
      await d.service.setNotifications(true);
      await d.loadM3u('m', {'Dark': {1: [1, 2]}});
      await d.afterCatalogueChange();
      expect(d.notifier.shown,
          [('Nuevo episodio de Dark', 'Ya está T1 E2')]);
      await d.afterCatalogueChange();
      await d.loadM3u('m', {'Dark': {1: [1, 2]}});
      await d.afterCatalogueChange();
      expect(d.notifier.shown, hasLength(1));
      await d.loadM3u('m', {'Dark': {1: [1, 2, 3]}});
      await d.afterCatalogueChange();
      expect(d.notifier.shown.last.$2, '2 episodios, desde T1 E2');
    });

    test('permiso denegado: ni avisos ni insistir', () async {
      d.notifier.grant = false;
      expect(await d.service.setNotifications(true), isFalse);
      expect(d.service.notificationsEnabled, isNull,
          reason: 'no es un «no quiero»: se ofrecerá otro día');
      expect(d.service.canOfferNotifications, isFalse);
    });

    test('en la TV no se avisa ni se ofrece', () async {
      await d.service.setNotifications(true);
      d.television = true;
      await d.loadM3u('m', {'Dark': {1: [1, 2]}});
      expect(await d.afterCatalogueChange(), hasLength(1));
      expect(d.notifier.shown, isEmpty);
      expect(d.service.canOfferNotifications, isFalse);
    });
  });

  test('una fila de NewEpisodes no repite la obra por tener dos copias',
      () async {
    d = Discovery(playlists: [xtream('p1'), xtream('p2')]);
    await d.series('a', 'Dark (2017)', modified: 1000, seasons: {1: [1]});
    await d.series('b', 'Dark (2017)', p: 'p2', seasons: {1: [1]});
    await favorite('a');
    await d.afterCatalogueChange();
    await d.episodes('a', {1: [2]});
    await d.episodes('b', {1: [2, 3]}, p: 'p2');
    final List<NewEpisodesItem> l = await d.afterCatalogueChange();
    expect(l.single.episodes, [(1, 2), (1, 3)]);
  });
}
