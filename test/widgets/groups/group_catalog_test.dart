import 'package:rensi_iptv/widgets/groups/group_shelf.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/widgets/groups/group_catalog.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import 'group_world.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GroupWorld w;
  late GroupDevice ana, beto;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    w = GroupWorld();
    ana = await w.device('Ana');
    beto = await w.device('Beto');
  });
  tearDown(() => w.close());

  /// Ana recomienda y Beto lo recibe.
  Future<void> recommend(List<(bool show, int tmdb, String title)> titles) async {
    await w.use(ana);
    for (final (show, tmdb, title) in titles) {
      await ana.service
          .addToList(isShow: show, tmdb: tmdb, title: title, year: 1999);
      w.clock.advance(const Duration(seconds: 1));
    }
    await w.settle();
    await w.use(beto);
  }

  group('la lista del grupo contra MI catálogo', () {
    test('lo que tengo se abre; lo que no, queda fuera; cada uno su proveedor',
        () async {
      await ana.movie('a-1', 'Matrix (1999)', tmdb: 603);
      await beto.movie('b-77', 'The Matrix [4K]', tmdb: 603);
      await beto.series('b-s', 'Juego de tronos', tmdb: 1399);
      await w.together(ana, [beto]);
      await recommend([
        (false, 603, 'Matrix'),
        (true, 1399, 'Juego de tronos'),
        (false, 13, 'Forrest Gump'),
      ]);

      final cross = await GroupCatalog(beto.service)
          .crossList(beto.service.list);
      expect(cross.open.keys.toSet(), {'movie|603', 'tv|1399'});
      expect(cross.hidden, isEmpty);
      // Lo mío: el id y la lista de MI proveedor, no los de Ana.
      final movie = cross.open['movie|603']!;
      expect(movie.id, 'b-77');
      expect(movie.playlistId, beto.playlist);
      expect(movie.type, ContentType.vod);
      expect(cross.open['tv|1399']!.type, ContentType.series);
      expect(cross.open['tv|1399']!.id, 'b-s');
    });

    test('la tarjeta se pinta sin componer ninguna dirección del proveedor',
        () async {
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      await w.together(ana, [beto]);
      await recommend([(false, 603, 'Matrix')]);
      final target = (await GroupCatalog(beto.service)
              .crossList(beto.service.list))
          .open['movie|603']!;
      expect(target.card.url, isEmpty);
      // Para abrirlo sí: con su lista activa.
      final item = target.item();
      expect(item.url, contains('proveedor-de-Beto'));
      expect(item.vodStream!.streamId, 'b-77');
    });

    test('lo de una categoría oculta no asoma ni se cuenta como «no está»',
        () async {
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      await w.together(ana, [beto]);
      await recommend([(false, 603, 'Matrix'), (false, 13, 'Forrest Gump')]);
      await UserPreferences.setHiddenCategories(['1']);

      final cross = await GroupCatalog(beto.service)
          .crossList(beto.service.list);
      expect(cross.open, isEmpty);
      expect(cross.hidden, {'movie|603'});
      expect(cross.shows('movie|13'), isTrue);
    });

    test('un título de adultos que llega del grupo no se enseña', () async {
      await w.together(ana, [beto]);
      await recommend([(false, 999, 'XXX Adult Movie'), (false, 13, 'Forrest')]);
      final cross = await GroupCatalog(beto.service)
          .crossList(beto.service.list);
      expect(cross.hidden, {'movie|999'});
    });

    test('abrir un título apunta a su lista y devuelve la activa al cerrar',
        () async {
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      await w.together(ana, [beto]);
      await recommend([(false, 603, 'Matrix')]);
      final target = (await GroupCatalog(beto.service)
              .crossList(beto.service.list))
          .open['movie|603']!;
      final active = AppState.currentPlaylist;
      ContentItem? opened;
      expect(await GroupCatalog.open(target, (it) => opened = it), isTrue);
      expect(opened!.id, 'b-77');
      expect(AppState.currentPlaylist, same(active));
    });
  });

  group('la actividad contra MI catálogo', () {
    test('película y episodio se localizan; del episodio, su serie', () async {
      await ana.movie('a-1', 'Matrix (1999)', tmdb: 603);
      await ana.series('a-s', 'Tronos', tmdb: 1399);
      await ana.movie('a-2', 'Solo de Ana (2001)', tmdb: 77);
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      await beto.series('b-s', 'Juego de tronos', tmdb: 1399);
      await w.together(ana, [beto]);
      await ana.watch('a-1', 0.4, title: 'Matrix (1999)');
      await ana.watch('a-s-e2', 0.5, episode: true, title: 'Episodio 2');
      await ana.watch('a-2', 0.2, title: 'Solo de Ana (2001)');
      await w.settle();
      await w.use(beto);

      final items = beto.service.activityOf(beto.idOf(ana));
      expect({for (final a in items) a.key}, {'m:603', 'e:1399:1:2', 'm:77'});
      final cross = await GroupCatalog(beto.service).crossActivity(items);
      expect(cross.open.keys.toSet(), {'m:603', 'e:1399:1:2'});
      expect(cross.open['e:1399:1:2']!.type, ContentType.series);
      expect(cross.open['e:1399:1:2']!.id, 'b-s');
    });
  });

  group('lo emparejado a mano en la ficha', () {
    Future<void> match(GroupDevice d, String kind, String id, int? tmdb) =>
        UserPreferences.setTmdbMatch('${d.playlist}|$kind|$id', tmdb);

    test('una serie que mi catálogo trae sin identidad y até yo, se abre',
        () async {
      await beto.series('b-s', 'GoT (Latino)');
      await beto.movie('b-9', 'Matrix Recargado');
      await w.together(ana, [beto]);
      await recommend([(true, 1399, 'Juego de tronos'), (false, 604, 'Matrix 2')]);
      var cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open, isEmpty, reason: 'sin emparejar, no la tengo');

      await match(beto, 'tv', 'b-s', 1399);
      await match(beto, 'movie', 'b-9', 604);
      cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open['tv|1399']!.id, 'b-s');
      expect(cross.open['tv|1399']!.type, ContentType.series);
      expect(cross.open['tv|1399']!.playlistId, beto.playlist);
      expect(cross.open['movie|604']!.id, 'b-9');
    });

    test('lo que el catálogo ata mal y yo corregí, deja de ser ese título',
        () async {
      // El proveedor dice que «Otra serie» es 1399; Beto lo corrigió a 55, y
      // de «Documental» dijo que ninguna coincidencia es correcta.
      await beto.series('b-mal', 'Otra serie', tmdb: 1399);
      await beto.series('b-doc', 'Documental', tmdb: 2000);
      await w.together(ana, [beto]);
      await recommend([
        (true, 1399, 'Juego de tronos'),
        (true, 55, 'Otra serie'),
        (true, 2000, 'Serie dos mil'),
      ]);
      await match(beto, 'tv', 'b-mal', 55);
      await match(beto, 'tv', 'b-doc', 0);
      final cross =
          await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open.keys.toSet(), {'tv|55'});
      expect(cross.open['tv|55']!.id, 'b-mal');
    });

    test('una corrección de otra lista o de algo que ya no existe no abre nada',
        () async {
      await beto.series('b-s', 'GoT (Latino)');
      await w.together(ana, [beto]);
      await recommend([(true, 1399, 'Juego de tronos')]);
      await UserPreferences.setTmdbMatch('otra-lista|tv|b-s', 1399);
      await match(beto, 'tv', 'retirada', 1399);
      final cross =
          await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open, isEmpty);
    });

    test('lo emparejado a mano respeta igual el control parental', () async {
      await beto.movie('b-9', 'Matrix Recargado');
      await w.together(ana, [beto]);
      await recommend([(false, 604, 'Matrix 2')]);
      await match(beto, 'movie', 'b-9', 604);
      await UserPreferences.setHiddenCategories(['1']);
      final cross =
          await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open, isEmpty);
      expect(cross.shows('movie|604'), isFalse);
      await UserPreferences.setHiddenCategories([]);
    });

    test('en la actividad, el episodio de una serie atada a mano se abre por '
        'su serie, pero no se ofrece seguir', () async {
      await ana.series('a-s', 'Tronos', tmdb: 1399);
      await beto.series('b-s', 'GoT (Latino)');
      await w.together(ana, [beto]);
      await ana.watch('a-s-e2', 0.5, episode: true, title: 'Episodio 2');
      await w.settle();
      await w.use(beto);
      final items = beto.service.activityOf(beto.idOf(ana));
      expect({for (final a in items) a.key}, {'e:1399:1:2'});
      var cross = await GroupCatalog(beto.service).crossActivity(items);
      expect(cross.open, isEmpty);

      await match(beto, 'tv', 'b-s', 1399);
      cross = await GroupCatalog(beto.service).crossActivity(items);
      final t = cross.open['e:1399:1:2']!;
      expect(t.id, 'b-s');
      expect(t.followable, isFalse);
    });
  });

  group('qué se puede recomendar', () {
    test('lo oculto, lo bloqueado y lo de adultos no sale del aparato',
        () async {
      await w.use(beto);
      await seedMovie(beto.db, 'b-1', 'Normal', tmdb: 1, playlist: beto.playlist);
      final row = (await beto.db.findMovieById('b-1', beto.playlist))!;
      final item = ContentItem('b-1', 'Normal', '', ContentType.vod,
          vodStream: row, overrideUrl: '');
      expect(await GroupCatalog.canRecommend(item, beto.playlist), isTrue);
      expect(await GroupCatalog.canRecommend(item, null), isFalse);

      await UserPreferences.setLockedCategories(['1']);
      expect(await GroupCatalog.canRecommend(item, beto.playlist), isFalse);
      await UserPreferences.setLockedCategories([]);
      await UserPreferences.setHiddenCategories(['1']);
      expect(await GroupCatalog.canRecommend(item, beto.playlist), isFalse);
      await UserPreferences.setHiddenCategories([]);

      final adult = ContentItem('b-2', 'XXX Adult', '', ContentType.vod,
          overrideUrl: '');
      expect(await GroupCatalog.canRecommend(adult, beto.playlist), isFalse);
    });
  });

  group('textos recibidos', () {
    test('se sanean: sin saltos, sin marcas de dirección y con tope', () {
      expect(groupSafe('Ana\n\u202Eevil\u0007  x'), 'Ana evil x');
      expect(groupNick('A' * 50), '${'A' * 24}…');
      expect(groupSafe('  '), '');
    });

    test('solo una ruta de póster de TMDb se convierte en dirección', () {
      expect(GroupThumb.urlOf('/abc_1-Z.jpg'),
          'https://image.tmdb.org/t/p/w342/abc_1-Z.jpg');
      for (final bad in [
        'http://proveedor.example/a.jpg',
        '//evil.example/a.jpg',
        '/../a.jpg',
        '/a.jpg?x=1',
        '',
      ]) {
        expect(GroupThumb.urlOf(bad), isNull, reason: bad);
      }
    });
  });

  group('sin poder saber la categoría, no sale', () {
    test('una ficha abierta sin su fila del catálogo la busca en la base; si '
        'tampoco está, no se puede recomendar', () async {
      await w.use(beto);
      await seedMovie(beto.db, 'b-1', 'Normal', tmdb: 1, playlist: beto.playlist);
      final bare = ContentItem('b-1', 'Normal', '', ContentType.vod,
          overrideUrl: '');
      expect(await GroupCatalog.canRecommend(bare, beto.playlist), isTrue);
      await UserPreferences.setLockedCategories(['1']);
      expect(await GroupCatalog.canRecommend(bare, beto.playlist), isFalse);
      await UserPreferences.setLockedCategories([]);

      final unknown = ContentItem('no-existe', 'Fantasma', '', ContentType.vod,
          overrideUrl: '');
      expect(await GroupCatalog.canRecommend(unknown, beto.playlist), isFalse);
      final show = ContentItem('no-existe', 'Serie', '', ContentType.series);
      expect(await GroupCatalog.canRecommend(show, beto.playlist), isFalse);
    });
  });

  group('series de una lista M3U', () {
    test('no llevan identidad: se abren si las até a mano, como serie',
        () async {
      await beto.db.into(beto.db.m3uSeries).insert(M3uSeriesCompanion.insert(
          playlistId: beto.playlist,
          seriesId: 'serie-m3u',
          name: 'Tronos (lista)',
          categoryId: const Value('grupo-series')));
      await w.together(ana, [beto]);
      await recommend([(true, 1399, 'Juego de tronos')]);
      var cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open, isEmpty);
      expect(cross.known, isTrue);

      await UserPreferences.setTmdbMatch(
          '${beto.playlist}|tv|serie-m3u', 1399);
      cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      final t = cross.open['tv|1399']!;
      expect(t.type, ContentType.series);
      expect(t.id, 'serie-m3u');
      expect(t.name, 'Tronos (lista)');
      final item = t.item();
      expect(item.id, 'serie-m3u');
      expect(item.contentType, ContentType.series);

      // Y su categoría oculta la esconde igual.
      await UserPreferences.setHiddenCategories(['grupo-series']);
      cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.open, isEmpty);
      expect(cross.shows('tv|1399'), isFalse);
      await UserPreferences.setHiddenCategories([]);
    });
  });

  group('catálogo sin cargar', () {
    test('sin nada de cine ni series en la base, no se sabe qué falta',
        () async {
      await w.together(ana, [beto]);
      await recommend([(false, 603, 'Matrix')]);
      var cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.known, isFalse);
      await beto.movie('b-otra', 'Otra cosa', tmdb: 9);
      cross = await GroupCatalog(beto.service).crossList(beto.service.list);
      expect(cross.known, isTrue);
      expect(cross.open, isEmpty);
    });
  });

  group('la fila de Inicio avisa solo si cambia lo que pinta', () {
    test('diez recargas sin cambios: un aviso; sin grupo: ninguno', () async {
      await beto.movie('b-77', 'The Matrix', tmdb: 603);
      await w.together(ana, [beto]);
      await recommend([(false, 603, 'Matrix')]);
      final shelf = GroupShelf(service: beto.service);
      var told = 0;
      shelf.addListener(() => told++);
      for (var i = 0; i < 10; i++) {
        await shelf.refresh();
      }
      expect(shelf.cards.single.item.key, 'movie|603');
      expect(told, 1);
      shelf.dispose();

      // Quien no usa grupos: volver al Inicio no repinta nada.
      final nobody = await w.device('Nadie');
      await nobody.use();
      final empty = GroupShelf(service: nobody.service);
      var noise = 0;
      empty.addListener(() => noise++);
      for (var i = 0; i < 10; i++) {
        await empty.refresh();
      }
      expect(empty.visible, isFalse);
      expect(noise, 0);
      empty.dispose();
    });
  });

  group('texto hostil', () {
    test('lo invisible se va: ancho cero, marcas árabes, «tags»', () {
      expect(groupSafe('Ma\u200Btr\u200Cix\u200D'), 'Matrix');
      expect(groupSafe('A\u061CB\u2060C\uFEFF'), 'A BC');
      expect(groupSafe('Hola\u{E0041}\u{E0042}\u{E007F}'), 'Hola');
    });
    test('el corte no parte un emoji ni una letra con su acento', () {
      final flags = '🇪🇸' * 10;
      final cut = groupSafe(flags, 3);
      expect(cut, '🇪🇸🇪🇸🇪🇸…');
      expect(groupSafe('e\u0301' * 5, 2), 'e\u0301e\u0301…');
    });
    test('las marcas combinadas apiladas se limitan', () {
      final zalgo = 'a${'\u0301' * 60}b';
      final clean = groupSafe(zalgo);
      expect(clean.runes.length, lessThanOrEqualTo(6));
      expect(clean, startsWith('a'));
      expect(clean, endsWith('b'));
      // Un idioma de verdad no se toca.
      expect(groupSafe('हिन्दी की फ़िल्में'), 'हिन्दी की फ़िल्में');
      expect(groupSafe('Tiếng Việt'), 'Tiếng Việt');
    });
  });
}
