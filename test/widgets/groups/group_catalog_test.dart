import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/widgets/groups/group_catalog.dart';
import 'package:rensi_iptv/widgets/groups/group_parts.dart';
import 'package:rensi_iptv/widgets/groups/group_status.dart';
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

  group('hora de vuelta de la cuota', () {
    test('la medianoche del Pacífico, en invierno y en verano', () {
      // Invierno (UTC−8): medianoche = 08:00 UTC.
      expect(GroupStatus.nextPacificMidnight(DateTime.utc(2027, 1, 10, 20)),
          DateTime.utc(2027, 1, 11, 8));
      // Ya pasada la de hoy en UTC, pero no en el Pacífico.
      expect(GroupStatus.nextPacificMidnight(DateTime.utc(2027, 1, 11, 3)),
          DateTime.utc(2027, 1, 11, 8));
      // Verano (UTC−7): 07:00 UTC.
      expect(GroupStatus.nextPacificMidnight(DateTime.utc(2027, 7, 1, 12)),
          DateTime.utc(2027, 7, 2, 7));
      // El cambio de hora de 2027: 14 de marzo y 7 de noviembre.
      expect(GroupStatus.nextPacificMidnight(DateTime.utc(2027, 3, 14, 9)),
          DateTime.utc(2027, 3, 15, 7));
      expect(GroupStatus.nextPacificMidnight(DateTime.utc(2027, 11, 7, 10)),
          DateTime.utc(2027, 11, 8, 8));
    });
  });
}
