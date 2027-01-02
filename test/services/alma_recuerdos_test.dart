// El historial que alimenta «Tu año», las sorpresas y el juego: solo lo que se
// puede nombrar, con el nombre de la serie, y nada cuando toca callar.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/alma_recuerdos.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/service_locator.dart';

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
  }) =>
      db.into(db.watchHistories).insert(WatchHistory(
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
    expect(publica.watched, const Duration(minutes: 50));
    expect(publica.at, DateTime(2026, 5, 1, 21));
    expect(publica.byHand, isFalse);
    expect(publica.serie, isFalse);
    expect(filas.firstWhere((r) => r.title == 'Marcada').byHand, isTrue);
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

  test('muchas filas: las consultas van por trozos', () async {
    for (var i = 0; i < 950; i++) {
      await peli('m$i', 'Masiva $i', 'c-libre');
      await visto(ContentType.vod, 'm$i');
    }
    final filas = await cargar();
    expect(filas.where((r) => r.title.startsWith('Masiva')), hasLength(950));
  });
}
