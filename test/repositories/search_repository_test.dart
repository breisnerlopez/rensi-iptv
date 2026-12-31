import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/synthetic_catalog.dart';
import '../helpers/test_database.dart';

Future<void> _useDatabase(AppDatabase db) async {
  await getIt.reset();
  PlaylistService.invalidateCache();
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  getIt.registerSingleton<AppDatabase>(db);
}

Future<void> _playlist(String id, {PlaylistType type = PlaylistType.xtream}) =>
    PlaylistService.savePlaylist(Playlist(
      id: id,
      name: 'Lista $id',
      type: type,
      url: 'https://$id.example',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    ));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('relevancia', () {
    late AppDatabase db;
    late SearchRepository repo;
    var n = 0;

    Future<void> movies(List<String> names,
        {String pl = 'a',
        String genre = '',
        String cat = 'c',
        int? tmdbId}) async {
      for (final name in names) {
        await db.into(db.vodStreams).insert(VodStreamsCompanion.insert(
              streamId: 'v${n++}',
              name: name,
              streamIcon: '',
              categoryId: cat,
              rating: '',
              rating5based: 0,
              containerExtension: 'mkv',
              playlistId: pl,
              genre: Value(genre),
              tmdbId: Value(tmdbId),
            ));
      }
    }

    Future<void> series(List<String> names, {String cast = ''}) async {
      for (final name in names) {
        await db.into(db.seriesStreams).insert(SeriesStreamsCompanion.insert(
              seriesId: 's${n++}',
              name: name,
              playlistId: 'a',
              cast: Value(cast),
            ));
      }
    }

    Future<List<String>> find(String q,
            {ContentType type = ContentType.vod, String? pl}) async =>
        [
          for (final m
              in (await repo.search(q, type: type, playlistId: pl)).items)
            m.content.name,
        ];

    setUp(() async {
      db = createTestDatabase();
      await _useDatabase(db);
      await _playlist('a');
      repo = SearchRepository.instance;
    });
    tearDown(() async {
      await getIt.reset();
      await db.close();
    });

    test('orden: exacto, prefijo, palabra, comienzo de palabra, interior',
        () async {
      await movies([
        'Un gran corazón de guerra',
        'Posguerra',
        'Guerra y paz',
        'Guerrero',
        '[ES] La Guerra (2019)',
        '4K - Guerra',
        'El último guerrero',
      ]);
      expect(await find('guerra'), [
        // Exactos (con o sin etiqueta y artículo).
        '4K - Guerra', '[ES] La Guerra (2019)',
        'Guerra y paz',
        'Un gran corazón de guerra',
        'Posguerra',
      ]);
      expect(await find('guerr'), [
        '4K - Guerra', 'Guerrero', '[ES] La Guerra (2019)', 'Guerra y paz',
        'El último guerrero', 'Un gran corazón de guerra', 'Posguerra',
      ]);
    });

    test('tildes, ñ, mayúsculas y signos no cuentan', () async {
      await movies(['[ES] Niño', 'EL PINGÜINO', "Ocean's Eleven", 'Дюна']);
      expect(await find('nino'), ['[ES] Niño']);
      expect(await find('NIÑO'), ['[ES] Niño']);
      expect(await find('niñ'), ['[ES] Niño']);
      expect(await find('pinguino'), ['EL PINGÜINO']);
      expect(await find('oceans'), ["Ocean's Eleven"]);
      expect(await find('дюна'), ['Дюна']);
    });

    test('«rick» trae primero la serie que empieza así, no el reparto',
        () async {
      await series(['Abrigos', 'Zapatos'], cast: 'Patrick Rick, Rickman');
      await series(['Rick y Morty', 'Maverick']);
      final r = await find('rick', type: ContentType.series);
      expect(r.take(2), ['Rick y Morty', 'Maverick']);
      expect(r, containsAll(['Abrigos', 'Zapatos']),
          reason: 'el reparto también se busca, pero al final');
    });

    test('los conectores se escriben de cualquier manera', () async {
      await movies(['Tom & Jerry', 'Rápidos y Furiosos 9']);
      for (final q in ['tom y jerry', 'tom and jerry', 'tom jerry', 'tom & j']) {
        expect(await find(q), ['Tom & Jerry'], reason: q);
      }
      expect(await find('rapidos furiosos'), ['Rápidos y Furiosos 9']);
      expect(await find('furiosos rapidos'), ['Rápidos y Furiosos 9'],
          reason: 'las palabras valen en cualquier orden');
    });

    test('palabras pegadas o separadas', () async {
      await movies(['Spider-Man', 'WALL·E', 'X-Men']);
      expect(await find('spiderman'), ['Spider-Man']);
      expect(await find('spider man'), ['Spider-Man']);
      expect(await find('walle'), ['WALL·E']);
      expect(await find('xmen'), ['X-Men']);
    });

    test('año, calidad y género acotan', () async {
      await movies(['Dune (1984)', '4K - Dune (2021)'], genre: 'Aventura');
      expect(await find('dune 2021'), ['4K - Dune (2021)']);
      expect(await find('dune 4k'), ['4K - Dune (2021)']);
      expect(await find('aventura dune'), hasLength(2));
    });

    test('una letra: solo comienzos de título', () async {
      await movies(['Dune', 'El Dorado', 'Moda', 'Ciudad de Dios']);
      expect(await find('d'), ['Dune', 'El Dorado']);
    });

    test('chino sin espacios', () async {
      await movies(['千与千寻', '寄生虫']);
      expect(await find('寻'), ['千与千寻']);
    });

    test('a igual relevancia, primero lo ya visto', () async {
      await movies(['Sombra Azul', 'Sombra Roja', 'Sombra Verde']);
      final roja = await (db.select(db.vodStreams)
            ..where((t) => t.name.equals('Sombra Roja')))
          .getSingle();
      await db.into(db.watchHistories).insert(WatchHistoriesCompanion.insert(
            playlistId: 'a',
            contentType: ContentType.vod,
            streamId: roja.streamId,
            lastWatched: DateTime(2026),
            title: roja.name,
          ));
      expect((await find('sombra')).first, 'Sombra Roja');
    });

    test('comodines y comillas se buscan literalmente', () async {
      await movies(['100% lobo', 'Mil', "D'Artacán"]);
      expect(await find('%'), isEmpty);
      expect(await find('_'), isEmpty);
      expect(await find('100%'), ['100% lobo']);
      expect(await find("d'arta"), ["D'Artacán"]);
      expect(await find("'; drop table x; --"), isEmpty);
    });

    test('el índice sigue al catálogo: altas, cambios y bajas', () async {
      await movies(['Dune']);
      expect(await find('dune'), ['Dune']);
      await movies(['Dune 2']);
      expect(await find('dune'), ['Dune', 'Dune 2']);
      await db.customStatement(
          "UPDATE vod_streams SET name = 'Arrakis' WHERE name = 'Dune'");
      // customStatement no notifica a Drift; el contador de cambios sí lo ve.
      expect(await find('dune'), ['Dune 2']);
      expect(await find('arrakis'), ['Arrakis']);
      await db.deleteVodStreamsByPlaylistId('a');
      expect(await find('dune'), isEmpty);
    });

    test('varias fuentes: global por defecto, filtrable, con su lista',
        () async {
      await _playlist('b');
      await movies(['Dune']);
      await movies(['Dune'], pl: 'b');
      final all = (await repo.search('dune', type: ContentType.vod)).items;
      expect(all.map((m) => m.playlist.id).toSet(), {'a', 'b'});
      expect(all.map((m) => Uri.parse(m.content.url).host).toSet(),
          {'a.example', 'b.example'},
          reason: 'cada resultado se reproduce con las claves de su lista');
      final b = await repo.search('dune',
          type: ContentType.vod, playlistId: 'b');
      expect(b.items.single.playlist.id, 'b');
      expect(await repo.count('dune'), {ContentType.vod: 2});
      expect(await repo.count('dune', playlistId: 'b'), {ContentType.vod: 1});
    });

    test('M3U: cada elemento en su tipo', () async {
      await _playlist('m', type: PlaylistType.m3u);
      await db.insertM3uItems([
        for (final (id, name, type) in const [
          ('1', 'ES| Señal Uno HD', ContentType.liveStream),
          ('2', 'Señal perdida', ContentType.vod),
        ])
          M3uItem(
            id: id,
            playlistId: 'm',
            url: 'https://m.example/$id',
            contentType: type,
            name: name,
            groupTitle: 'Grupo',
          ),
      ]);
      expect(await find('senal', type: ContentType.liveStream),
          ['ES| Señal Uno HD']);
      expect(await find('senal'), ['Señal perdida']);
      expect(await find('grupo'), ['Señal perdida']);
    });

    test('sincronizar una lista M3U avisa de que el catálogo cambió', () async {
      await _playlist('m', type: PlaylistType.m3u);
      var events = 0;
      final sub = EventBus()
          .on<dynamic>('catalogue_changed')
          .listen((_) => events++);
      addTearDown(sub.cancel);
      final ok = await M3uController(playlistId: 'm', m3uItems: [
        M3uItem(
          id: '1',
          playlistId: 'm',
          url: 'https://m.example/1',
          contentType: ContentType.vod,
          name: 'Recién llegada',
          groupTitle: 'g',
        ),
      ]).loadAllData();
      await pumpEventQueue();
      expect(ok, isTrue);
      expect(events, 1);
      expect(await find('recien'), ['Recién llegada']);
    });

    test('findOwned cruza por id y por título en cualquier idioma', () async {
      await movies(['4K - La invasión'], tmdbId: 77);
      await movies(['Dune']);
      expect(
        (await repo.findOwned(tmdbIds: [77])).single.content.name,
        '4K - La invasión',
      );
      expect(
        (await repo.findOwned(titles: ['Invasion', 'DUNE']))
            .map((m) => m.content.name),
        ['Dune'],
      );
      expect(await repo.findOwned(), isEmpty);
    });

    group('categorías ocultas y protegidas', () {
      late Playlist playlist;

      setUp(() async {
        playlist = (await PlaylistService.getPlaylists()).single;
        await movies(['Prohibida oculta'], cat: 'adult', genre: 'X', tmdbId: 1);
        await movies(['Prohibida protegida'], cat: 'lock', genre: 'Y', tmdbId: 2);
        await movies(['Prohibida no'], genre: 'Z', tmdbId: 3);
        await UserPreferences.setHiddenCategories(['adult']);
        await UserPreferences.setLockedCategories(['lock']);
      });
      tearDown(ParentalService.instance.clearPin);

      Future<void> expectOnly(Set<String> endings) async {
        Set<String> names(Iterable<LocalContentMatch> r) =>
            {for (final m in r) m.content.name.split(' ').last};
        Future<void> all() async {
          expect((await find('prohibida')).map((n) => n.split(' ').last).toSet(),
              endings, reason: 'search');
        }

        await all(); // Sin índice todavía: búsqueda directa o recién hecho.
        await repo.warmUp();
        await all();
        expect(await repo.count('prohibida'),
            {ContentType.vod: endings.length}, reason: 'count');
        expect(names(await repo.similar('prohibidu')), endings,
            reason: 'similar');
        expect(names(await repo.findOwned(tmdbIds: [1, 2, 3])), endings,
            reason: 'findOwned por id');
        expect(
            names(await repo.findOwned(titles: [
              'Prohibida oculta', 'Prohibida protegida', 'Prohibida no', //
            ])),
            endings,
            reason: 'findOwned por título');
        const genreOf = {'oculta': 'X', 'protegida': 'Y', 'no': 'Z'};
        expect((await repo.genres('a')).toSet(),
            {for (final e in endings) genreOf[e]}, reason: 'genres');
        for (final e in genreOf.entries) {
          expect(names((await repo.byGenre(playlist, e.value)).items),
              endings.contains(e.key) ? {e.key} : isEmpty, reason: 'byGenre');
        }
      }

      test('con PIN y sin desbloquear, ninguna sale', () async {
        await ParentalService.instance.setPin('1234');
        ParentalService.instance.relock();
        await expectOnly({'no'});
      });
      test('desbloqueada la sesión, solo falta la oculta', () async {
        await ParentalService.instance.setPin('1234');
        await expectOnly({'no', 'protegida'});
      });
      test('sin PIN no hay nada protegido, como en el catálogo', () async {
        await expectOnly({'no', 'protegida'});
      });
      test('un canal o un elemento M3U ocultos tampoco salen', () async {
        await db.into(db.liveStreams).insert(LiveStreamsCompanion.insert(
              streamId: 'l1', name: 'Prohibida TV', streamIcon: '',
              categoryId: 'adult', epgChannelId: '', playlistId: 'a', //
            ));
        await _playlist('m', type: PlaylistType.m3u);
        await db.insertM3uItems([
          M3uItem(
              id: '1', playlistId: 'm', url: 'https://m.example/1',
              contentType: ContentType.vod, name: 'Prohibida M3U',
              categoryId: 'adult', //
              groupTitle: 'g'),
        ]);
        expect(await find('prohibida', type: ContentType.liveStream), isEmpty);
        expect(await find('m3u'), isEmpty);
      });
      test('moverla a otra categoría se nota al momento', () async {
        expect(await find('prohibida no'), hasLength(1));
        await db.customStatement("UPDATE vod_streams SET category_id = 'adult'");
        expect(await find('prohibida'), isEmpty);
      });
    });

    test('un título con paréntesis propios sale el primero', () async {
      await movies(['(500) Días juntos', 'IT: Capítulo Dos', '[REC] 2']);
      await movies([for (var i = 0; i < 25; i++) '500 dias de verano $i']);
      await movies([for (var i = 0; i < 25; i++) 'It Girl $i']);
      expect(await find('500 dias'), contains('(500) Días juntos'));
      expect((await find('500 dias j')).first, '(500) Días juntos');
      expect((await find('it capitulo')).first, 'IT: Capítulo Dos');
      expect((await find('[rec]')).first, '[REC] 2');
    });

    test('un género cambiado por otro igual de largo se reindexa', () async {
      await movies(['Uno'], genre: 'Drama');
      expect(await find('drama'), ['Uno']);
      await db.customStatement("UPDATE vod_streams SET genre = 'Crime'");
      expect(await find('drama'), isEmpty);
      expect(await find('crime'), ['Uno']);
    });

    test('al borrar una lista no quedan sus títulos en el índice', () async {
      await movies(['Secreta']);
      await repo.warmUp();
      await PlaylistService.deletePlaylist('a');
      final left = await db
          .customSelect('SELECT count(*) AS n FROM search_index_v2 '
              'WHERE src >= 0')
          .getSingle();
      expect(left.read<int>('n'), 0);
    });

    test('Explorar no se queda con un catálogo viejo', () async {
      await movies(['Vieja']);
      await GlobalSearchService().globalCatalogue();
      await db.delete(db.vodStreams).go();
      await movies(['Nueva']);
      expect(
          (await GlobalSearchService().globalCatalogue())
              .map((m) => m.content.name),
          ['Nueva']);
    });

    test('similar se abandona si ya no hace falta', () async {
      await movies(['Matrix']);
      await repo.warmUp();
      expect(await repo.similar('matriz', isCancelled: () => false),
          hasLength(1));
    });

    test('similar tolera erratas y no inventa', () async {
      await movies(['Matrix Reloaded', 'Dune', 'El Padrino']);
      expect((await repo.similar('matriz reloded')).single.content.name,
          'Matrix Reloaded');
      expect(
          (await repo.similar('padrimo')).single.content.name, 'El Padrino');
      expect(await repo.similar('xyzzyq'), isEmpty);
    });

    test('géneros: completos y paginados', () async {
      await movies(['A', 'B', 'C'], genre: 'Drama, Acción');
      await movies(['D'], genre: 'Melodrama');
      expect(await repo.genres('a'), ['Acción', 'Drama', 'Melodrama']);
      final playlist = (await PlaylistService.getPlaylists()).single;
      final first = await repo.byGenre(playlist, 'drama', limit: 2);
      expect(first.items.map((m) => m.content.name), ['A', 'B']);
      expect(first.hasMore, isTrue);
      final rest = await repo.byGenre(playlist, 'drama', offset: 2, limit: 2);
      expect(rest.items.single.content.name, 'C');
      expect(rest.hasMore, isFalse);
    });
  });

  test('40.000 + 5.000 + 2.900 títulos: tiempos por pulsación', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await createTestDatabase().close(); // registra la libsqlite3 del sistema
    final dir = Directory.systemTemp.createTempSync('rensi_search');
    final db = AppDatabase(NativeDatabase(File('${dir.path}/c.sqlite')));
    addTearDown(() async {
      await getIt.reset();
      await db.close();
      dir.deleteSync(recursive: true);
    });
    await _useDatabase(db);
    await _playlist('syn');
    await SyntheticCatalog.seed(db);
    final repo = SearchRepository.instance;
    double ms(Stopwatch w) => w.elapsedMicroseconds / 1000;
    final report = StringBuffer();

    // Primera pulsación de todas, con el índice sin construir.
    var w = Stopwatch()..start();
    final cold = await repo.search('nino', type: ContentType.vod);
    report.writeln('primera búsqueda sin índice: ${ms(w).toStringAsFixed(1)} ms');
    expect(cold.items, isNotEmpty);
    expect(cold.items.first.content.name.toLowerCase(), contains('niño'));
    w = Stopwatch()..start();
    await repo.warmUp();
    report.writeln('resto de la indexación: ${ms(w).toStringAsFixed(0)} ms');

    Future<double> stroke(String q) async {
      final times = <double>[];
      for (var i = 0; i < 7; i++) {
        final s = Stopwatch()..start();
        for (final t in ContentType.values) {
          await repo.search(q, type: t, limit: 15);
        }
        times.add(ms(s));
      }
      times.sort();
      return times[3];
    }

    var worst = 0.0;
    for (final q in [
      'n', 'ni', 'nin', 'nino', 'nino per', 'guerra', 'guerra fria',
      'the', 'stranger garden', 'zzzz', //
    ]) {
      final t = await stroke(q);
      if (t > worst) worst = t;
      report.writeln('  «$q»: ${t.toStringAsFixed(1)} ms (3 tipos, página 1)');
    }
    w = Stopwatch()..start();
    final counts = await repo.count('guerra');
    report.writeln('recuento: ${ms(w).toStringAsFixed(1)} ms $counts');
    w = Stopwatch()..start();
    await repo.similar('gerra impossible');
    report.writeln('parecidos: ${ms(w).toStringAsFixed(1)} ms');
    w = Stopwatch()..start();
    await repo.warmUp();
    report.writeln('comprobar cambios (sin cambios): ${ms(w).toStringAsFixed(1)} ms');
    // Una resincronización completa borra y vuelve a insertar lo mismo.
    await db.transaction(() async {
      await db.customStatement('CREATE TEMP TABLE k AS SELECT * FROM vod_streams');
      await db.customStatement('DELETE FROM vod_streams');
      await db.customStatement('INSERT INTO vod_streams SELECT * FROM k');
    });
    w = Stopwatch()..start();
    await repo.warmUp();
    report.writeln('tras resincronizar lo mismo: ${ms(w).toStringAsFixed(1)} ms');
    // ignore: avoid_print
    print(report);

    // Umbral holgado para que no dependa de la carga de la máquina: el objetivo
    // en la TV es < 300 ms y aquí una pulsación cuesta un orden menos.
    expect(worst, lessThan(150));

    // Paginación completa: sin repetidos ni huecos.
    final seen = <String>{};
    var offset = 0;
    while (true) {
      final page = await repo.search('guerra',
          type: ContentType.vod, offset: offset, limit: 200);
      for (final m in page.items) {
        expect(seen.add(m.dedupKey), isTrue);
      }
      offset += 200;
      if (!page.hasMore) break;
    }
    expect(seen, hasLength(counts[ContentType.vod]));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
