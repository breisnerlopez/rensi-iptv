// El historial que alimenta «Tu año», las sorpresas y el juego: solo lo que se
// puede nombrar, con el nombre de la serie, y nada cuando toca callar.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/alma/sala.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/alma_recuerdos.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  Future<void> peli(String id, String nombre, String categoria,
      {String? genero, String lista = 'p1'}) =>
      db.into(db.vodStreams).insert(VodStreamsCompanion.insert(
            streamId: id,
            name: nombre,
            streamIcon: '',
            categoryId: categoria,
            rating: '',
            rating5based: 0,
            containerExtension: 'mp4',
            playlistId: lista,
            genre: Value(genero),
          ));

  Future<void> visto(
    ContentType tipo,
    String id, {
    String titulo = 'Título del historial',
    String? serie,
    DateTime? cuando,
    Duration pos = const Duration(minutes: 50),
    Duration total = const Duration(minutes: 100),
    String? caratula = 'https://img.example/c.jpg',
    String lista = 'p1',
    DateTime? fin,
  }) =>
      db.into(db.watchHistories).insert(WatchHistory(
            watchedAt: fin,
            playlistId: lista,
            contentType: tipo,
            streamId: id,
            seriesId: serie,
            lastWatched: cuando ?? DateTime(2026, 5, 1, 21),
            title: titulo,
            imagePath: caratula,
            watchDuration: pos,
            totalDuration: total,
          ).toDriftCompanion());

  setUp(() async {
    await getIt.reset();
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    await peli('1', 'Pública (2020) [HD]', 'c-libre', genero: 'Drama, Comedia');
    await peli('2', 'Oculta', 'c-oculta');
    await peli('3', 'Con candado', 'c-candado');
    await peli('4', 'De adultos', 'c-adultos');
    await peli('5', 'Sin carátula', 'c-libre');
    await peli('6', 'Marcada', 'c-libre');
    await db.into(db.seriesStreams).insert(SeriesStreamsCompanion.insert(
          seriesId: 's1',
          name: 'La serie',
          playlistId: 'p1',
          categoryId: const Value('c-serie'),
          genre: const Value('Intriga / Drama'),
        ));
    for (final id in ['e1', 'e2', 'e3']) {
      await db.into(db.episodes).insert(EpisodesCompanion.insert(
            seriesId: 's1',
            playlistId: 'p1',
            episodeId: id,
            episodeNum: 1,
            title: 'Episodio $id',
            season: 1,
          ));
    }
    await visto(ContentType.vod, '1');
    await visto(ContentType.vod, '2');
    await visto(ContentType.vod, '3');
    await visto(ContentType.vod, '4');
    await visto(ContentType.vod, '5', caratula: null);
    await visto(ContentType.vod, '6',
        pos: const Duration(hours: 1), total: const Duration(hours: 1));
    await visto(ContentType.vod, '99'); // ya no está en el catálogo
    await visto(ContentType.series, 'e1', titulo: 'Episodio e1', serie: 's1');
    await visto(ContentType.series, 'e2', titulo: 'Episodio e2', serie: 's1');
    await visto(ContentType.series, 'e3', titulo: 'Episodio e3'); // sin serie
    await visto(ContentType.liveStream, 'canal');
    await visto(ContentType.vod, '1', lista: 'otra-lista'); // lista sin catálogo
  });

  tearDown(() async {
    await db.close();
    await getIt.reset();
  });

  final filtro = HomeFilter.debug(
    hidden: {'c-oculta'},
    locked: {'c-candado'},
    adult: {'p1|vod|c-adultos'},
    hasPin: true,
  );
  AlmaPrivacy reglas({bool cerrada = false, bool incognito = false}) =>
      AlmaPrivacy(filtro,
          appLocked: () => cerrada, incognito: () => incognito);

  Future<List<AlmaVisto>> cargar([AlmaPrivacy? p]) =>
      AlmaRecuerdos.load(database: db, filter: filtro, privacy: p ?? reglas());

  test('solo lo que se puede nombrar: ni oculto, ni con candado, ni adultos, '
      'ni sin carátula, ni fuera del catálogo, ni canales', () async {
    final titulos = {for (final r in await cargar()) r.title};
    expect(titulos, {'Pública', 'Marcada', 'La serie'});
  });

  test('un episodio lleva el nombre y la clave de su serie (también el '
      'historial antiguo, sin serie)', () async {
    final eps = [
      for (final r in await cargar())
        if (r.serie) r,
    ];
    expect(eps, hasLength(3));
    expect({for (final e in eps) e.title}, {'La serie'});
    expect({for (final e in eps) e.key}, hasLength(1),
        reason: 'los tres episodios son un solo título');
    expect(eps.first.genres, ['Intriga', 'Drama']);
  });

  test('título limpio, géneros, posición y «marcada a mano»', () async {
    final filas = await cargar();
    final publica = filas.firstWhere((r) => r.title == 'Pública');
    expect(publica.genres, ['Drama', 'Comedia']);
    expect(publica.watched, const Duration(minutes: 100),
        reason: 'lo que dura, no hasta dónde se llegó');
    expect(publica.done, isNull);
    expect(publica.at, DateTime(2026, 5, 1, 21));
    expect(publica.byHand, isFalse);
    expect(publica.serie, isFalse);
    expect(filas.firstWhere((r) => r.title == 'Marcada').byHand, isTrue);
  });

  test('cuándo se terminó: solo lo apuntado; una fila antigua sin fecha no '
      'se fecha por su última vez, y sin duración no suma', () async {
    await peli('t1', 'Con fecha', 'c-libre');
    await peli('t2', 'Antigua', 'c-libre');
    await peli('t3', 'Sin duración', 'c-libre');
    // Terminada en marzo y puesta otra vez, sin acabar, en mayo.
    await visto(ContentType.vod, 't1', fin: DateTime(2026, 3, 9, 23));
    await visto(ContentType.vod, 't2',
        pos: const Duration(minutes: 97), cuando: DateTime(2026, 4, 2, 20));
    await visto(ContentType.vod, 't3',
        total: Duration.zero, fin: DateTime(2026, 3, 10, 23));
    final filas = await cargar();
    final conFecha = filas.firstWhere((r) => r.title == 'Con fecha');
    expect(conFecha.done, DateTime(2026, 3, 9, 23));
    expect(conFecha.at, DateTime(2026, 5, 1, 21));
    expect(filas.firstWhere((r) => r.title == 'Antigua').done, isNull);
    final sinDuracion = filas.firstWhere((r) => r.title == 'Sin duración');
    expect(sinDuracion.watched, Duration.zero);
    expect(sinDuracion.done, isNotNull);
  });

  test('app cerrada con PIN o incógnito en marcha: nada', () async {
    expect(await cargar(reglas(cerrada: true)), isEmpty);
    expect(await cargar(reglas(incognito: true)), isEmpty);
  });

  test('si el incógnito empieza mientras se lee, tampoco sale nada', () async {
    var llamadas = 0;
    final p = AlmaPrivacy(filtro,
        appLocked: () => false, incognito: () => ++llamadas > 3);
    expect(await AlmaRecuerdos.load(database: db, filter: filtro, privacy: p),
        isEmpty);
  });

  test('sin historial, lista vacía', () async {
    await db.delete(db.watchHistories).go();
    expect(await cargar(), isEmpty);
  });

  test('M3U: la película toma título y categoría de su elemento; el '
      'episodio, el nombre de su serie M3U', () async {
    Future<void> elemento(String id, String nombre, String categoria) =>
        db.into(db.m3uItems).insert(M3uItemsCompanion.insert(
              id: id,
              playlistId: 'm3u',
              url: 'http://example.invalid/$id',
              name: Value(nombre),
              categoryId: Value(categoria),
              contentType: ContentType.vod.index,
            ));
    await elemento('i1', 'Peli M3U (2019) [FHD]', 'c-libre');
    await elemento('i2', 'Peli M3U oculta', 'c-oculta');
    await elemento('i3', 'Serie M3U S01E01', 'c-libre');
    await db.into(db.m3uSeries).insert(M3uSeriesCompanion.insert(
        playlistId: 'm3u', seriesId: 'ms1', name: 'Serie M3U'));
    await visto(ContentType.vod, 'i1', lista: 'm3u');
    await visto(ContentType.vod, 'i2', lista: 'm3u');
    await visto(ContentType.series, 'i3', serie: 'ms1', lista: 'm3u');
    final filas = [
      for (final r in await cargar())
        if (r.key.startsWith('m3u|')) r,
    ];
    expect({for (final r in filas) r.title}, {'Peli M3U', 'Serie M3U'});
    expect(filas.firstWhere((r) => r.serie).key,
        'm3u|${ContentType.series.index}|ms1');
  });

  test('«recientes»: solo mira las últimas filas del historial', () async {
    for (var i = 0; i < 30; i++) {
      await peli('r$i', 'Reciente $i', 'c-libre');
      await visto(ContentType.vod, 'r$i',
          cuando: DateTime(2026, 6, 1).add(Duration(days: i)));
    }
    final filas = await AlmaRecuerdos.load(
        database: db, filter: filtro, privacy: reglas(), recientes: 10);
    expect({for (final r in filas) r.title},
        {for (var i = 20; i < 30; i++) 'Reciente $i'});
  });

  group('5.000 filas', () {
    setUp(() async {
      await db.batch((b) {
        for (var i = 0; i < 5000; i++) {
          final serie = i % 3 == 0;
          if (!serie) {
            b.insert(
                db.vodStreams,
                VodStreamsCompanion.insert(
                  streamId: 'g$i',
                  name: 'Grande $i (20${10 + i % 15})',
                  streamIcon: '',
                  categoryId: i % 10 == 1 ? 'c-oculta' : 'c-libre',
                  rating: '',
                  rating5based: 0,
                  containerExtension: 'mp4',
                  playlistId: 'p1',
                  genre: const Value('Drama, Comedia'),
                ));
          }
          b.insert(
              db.watchHistories,
              WatchHistory(
                playlistId: 'p1',
                contentType: serie ? ContentType.series : ContentType.vod,
                streamId: 'g$i',
                // Uno de cada seis episodios, del historial antiguo.
                seriesId: serie && i % 6 == 0 ? 's1' : null,
                lastWatched: DateTime(2021).add(Duration(hours: 9 * i)),
                title: 'Fila $i',
                imagePath: 'https://img.example/c.jpg',
                watchDuration: const Duration(minutes: 88),
                totalDuration: const Duration(minutes: 90),
                watchedAt: DateTime(2021).add(Duration(hours: 9 * i)),
              ).toDriftCompanion());
          if (serie && i % 6 != 0) {
            b.insert(
                db.episodes,
                EpisodesCompanion.insert(
                  seriesId: 's1',
                  playlistId: 'p1',
                  episodeId: 'g$i',
                  episodeNum: i,
                  title: 'Episodio $i',
                  season: 1,
                ));
          }
        }
      });
    });
    tearDown(() => AlmaRecuerdos.debugTramo = null);

    test('se leen por páginas: ningún tramo seguido convierte más de una '
        'página, y la mediana queda muy por debajo de 8 ms', () async {
      final tramos = <Duration>[];
      AlmaRecuerdos.debugTramo = tramos.add;
      final filas = await cargar();
      // 5.000 + las 14 de siempre (menos el canal) → 21 páginas.
      expect(tramos.length, greaterThanOrEqualTo(5000 ~/ AlmaRecuerdos.pagina));
      expect(AlmaRecuerdos.pagina, lessThanOrEqualTo(250));
      // 3.333 películas, 334 de ellas ocultas; 1.667 episodios de «La serie».
      expect(filas.where((r) => !r.serie && r.title.startsWith('Grande')),
          hasLength(2999));
      expect(filas.where((r) => r.serie), hasLength(1667 + 3));
      expect({for (final r in filas) if (r.serie) r.key}, hasLength(1));

      final ms = [for (final t in tramos) t.inMicroseconds / 1000]..sort();
      // ignore: avoid_print
      print('tramos: ${ms.length}, mediana ${ms[ms.length ~/ 2]} ms, '
          'máximo ${ms.last} ms');
      expect(ms[ms.length ~/ 2], lessThan(8));
      // Y el peor, también (aquí ronda los 2 ms).
      expect(ms.last, lessThan(8));
    });

    test('el resumen de «Tu año» se calcula en otro hilo y llega completo',
        () async {
      final antes = AlmaRecuerdos.debugEnOtroHilo;
      final ahora = DateTime(2027, 1, 2, 21);
      final datos = await AlmaRecuerdos.anio(
          now: ahora,
          sorpresas: true,
          database: db,
          filter: filtro,
          privacy: reglas());
      expect(AlmaRecuerdos.debugEnOtroHilo, antes + 1);
      expect(datos.periods.keys, containsAll([2021, 2022, 2023, 2024, 2025]));
      final igual = AlmaAnioDatos.preparar(await cargar(), ahora,
          sorpresas: true);
      expect(datos.resumenes.keys.toList(), igual.resumenes.keys.toList());
      final a = datos.resumen(2023)!, b = igual.resumen(2023)!;
      expect((a.movies, a.episodes, a.series, a.time, a.lastAt),
          (b.movies, b.episodes, b.series, b.time, b.lastAt));
      expect([for (final t in a.top) t.title], [for (final t in b.top) t.title]);
      expect(datos.sorpresas.milestone, 2500);
    });

    test('con poco historial no se arranca otro hilo (y con menos de diez '
        'terminados no hay resumen)', () async {
      await db.delete(db.watchHistories).go();
      await visto(ContentType.vod, '1', fin: DateTime(2026, 5, 1, 22));
      final antes = AlmaRecuerdos.debugEnOtroHilo;
      final datos = await AlmaRecuerdos.anio(
          now: DateTime(2027, 1, 2),
          sorpresas: false,
          database: db,
          filter: filtro,
          privacy: reglas());
      expect(AlmaRecuerdos.debugEnOtroHilo, antes);
      expect(datos.periods, isEmpty);
      expect(datos.resumen(2026), isNull);
    });
  });

  group('los títulos del juego', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() {
      AlmaSwitches.debugSet(AlmaSwitches.off);
      AppLock.set(false);
    });

    test('con «Pequeños detalles» apagado no se lee ni se nombra nada, '
        'aunque los juegos estén encendidos', () async {
      AlmaSwitches.debugSet(
          const AlmaSwitches(detalles: false, sorpresas: true, juegos: true));
      // Sin base a mano: si la tocara, fallaría.
      await getIt.reset();
      expect(await titulosDeLaSala(), isEmpty);
    });

    test('con la app cerrada con PIN, tampoco', () async {
      AlmaSwitches.debugSet(
          const AlmaSwitches(detalles: true, sorpresas: true, juegos: true));
      AppLock.set(true);
      await getIt.reset();
      expect(await titulosDeLaSala(), isEmpty);
    });

    test('encendido: lo último visto que se puede nombrar, una vez cada uno',
        () async {
      AlmaSwitches.debugSet(
          const AlmaSwitches(detalles: true, sorpresas: false, juegos: true));
      final titulos = await titulosDeLaSala();
      expect(titulos.toSet(), containsAll(['Pública', 'La serie']));
      expect(titulos.where((t) => t == 'La serie'), hasLength(1));
      expect(titulos, isNot(contains('Marcada')), reason: 'marcada a mano');
      expect(titulos, isNot(contains('Título del historial')),
          reason: 'sin carátula o fuera del catálogo');
    });
  });
}
