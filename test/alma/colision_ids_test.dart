// Una película y un episodio pueden llevar el mismo número en el proveedor.
// La categoría de uno no puede tapar la del otro: ni en «Seguir viendo»
// (`HomeFilter.watched`) ni en lo que «Detalles con alma» puede nombrar.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/service_locator.dart';

import '../helpers/test_database.dart';

WatchHistory _fila(ContentType tipo, String id, {String? serie}) =>
    WatchHistory(
      playlistId: 'p1',
      contentType: tipo,
      streamId: id,
      seriesId: serie,
      lastWatched: DateTime(2027, 1, 1),
      title: tipo == ContentType.vod ? 'Película de ejemplo' : 'Episodio',
      imagePath: 'https://img.example/c.jpg',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;

  setUp(() async {
    await getIt.reset();
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    // La película 100 está en una categoría oculta; el episodio 100 (y el
    // 200) son de una serie pública. La película 200 es pública.
    for (final (id, categoria) in [('100', 'c-oculta'), ('200', 'c-libre')]) {
      await db.into(db.vodStreams).insert(VodStreamsCompanion.insert(
            streamId: id,
            name: 'Película de ejemplo',
            streamIcon: '',
            categoryId: categoria,
            rating: '',
            rating5based: 0,
            containerExtension: 'mp4',
            playlistId: 'p1',
          ));
    }
    await db.into(db.seriesStreams).insert(SeriesStreamsCompanion.insert(
          seriesId: 's1',
          name: 'Serie de ejemplo',
          playlistId: 'p1',
          categoryId: const Value('c-serie'),
        ));
    for (final id in ['100', '200']) {
      await db.into(db.episodes).insert(EpisodesCompanion.insert(
            seriesId: 's1',
            playlistId: 'p1',
            episodeId: id,
            episodeNum: 1,
            title: 'Episodio',
            season: 1,
          ));
    }
  });

  tearDown(() async {
    await db.close();
    await getIt.reset();
  });

  final filas = [
    _fila(ContentType.vod, '100'), // oculta
    _fila(ContentType.series, '100'), // historial antiguo, sin serie
    _fila(ContentType.vod, '200'),
    _fila(ContentType.series, '200', serie: 's1'),
  ];

  test('watchedCategories guarda cada fila por tipo e id', () async {
    final de = await DiscoveryLibrary(db).watchedCategories('p1', filas);
    String? c(ContentType t, String id) => de[DiscoveryLibrary.watchKey(t, id)];
    expect(c(ContentType.vod, '100'), 'c-oculta');
    expect(c(ContentType.series, '100'), 'c-serie');
    expect(c(ContentType.vod, '200'), 'c-libre');
    expect(c(ContentType.series, '200'), 'c-serie');
  });

  test('«Seguir viendo» no enseña la película oculta que comparte id',
      () async {
    final filtro = HomeFilter.debug(hidden: {'c-oculta'});
    final quedan = await filtro.watched('p1', filas);
    expect([for (final h in quedan) '${h.contentType.name} ${h.streamId}'],
        ['series 100', 'vod 200', 'series 200']);
  });

  test('y al revés: ocultar la serie no esconde la película del mismo id',
      () async {
    final filtro = HomeFilter.debug(hidden: {'c-serie'});
    final quedan = await filtro.watched('p1', filas);
    expect([for (final h in quedan) '${h.contentType.name} ${h.streamId}'],
        ['vod 100', 'vod 200']);
  });

  test('AlmaPrivacy no nombra la película oculta', () async {
    for (final filtro in [
      HomeFilter.debug(hidden: {'c-oculta'}),
      HomeFilter.debug(locked: {'c-oculta'}, hasPin: true),
      HomeFilter.debug(adult: {'p1|vod|c-oculta'}),
    ]) {
      final p = AlmaPrivacy(filtro,
          appLocked: () => false, incognito: () => false);
      final nombrables =
          p.mentionable('p1', filas, await filtro.categoriesOf('p1', filas));
      expect([
        for (final h in nombrables) '${h.contentType.name} ${h.streamId}',
      ], [
        'series 100',
        'vod 200',
        'series 200',
      ]);
    }
  });
}
