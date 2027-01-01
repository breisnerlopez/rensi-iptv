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
}
