import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_source.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../screens/drive/memory_stores.dart';
import '../backup/backup_env.dart';
import 'drive_test_support.dart';

/// Drive como una lista más: del simulado de Google a las tablas del catálogo.
void main() {
  final env = BackupEnv();
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DriveService service;
  late DriveTmdbLookup tmdb;

  const folders = [
    DriveFolderRef('cine', 'Cine'),
    DriveFolderRef('series', 'Series'),
  ];

  DriveService build() => DriveService(
        auth: auth,
        library: DriveLibrary(
          auth: auth,
          store: MemoryIndexStore(),
          retryDelay: Duration.zero,
          tmdbDelay: Duration.zero,
          tmdb: (t, {year, required mediaType}) =>
              tmdb(t, year: year, mediaType: mediaType),
        ),
        sync: DriveSync(auth: auth, store: MemorySyncStore()),
      )..library.onIndexed = DriveSource.publish;

  setUp(() async {
    await env.setUp();
    drive = FakeGoogleDrive();
    auth = fakeAuth(drive);
    tmdb = (t, {year, required mediaType}) async => const [];
    service = build();
    DriveService.debugInstance = service;
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    drive
      ..addFolder('cine', 'Cine')
      ..addFolder('dune', 'Night Harbor (2019)', parent: 'cine')
      ..addFolder('casa', 'Vídeos de casa', parent: 'cine')
      ..addFolder('series', 'Series')
      ..addFolder('show', 'Puerto Gris', parent: 'series')
      ..addFolder('t1', 'Temporada 1', parent: 'show');
    void v(String id, String name, String parent, [int size = 10]) =>
        drive.add(FakeFile(
            id: id,
            name: name,
            parents: [parent],
            bytes: List.filled(size, 0)));
    v('m1', 'Night Harbor (2019).mkv', 'dune');
    v('m2', 'Faro (2020).mp4', 'cine');
    v('c1', 'Cumpleaños de Ana.mp4', 'casa');
    v('e1', '01.mkv', 't1');
    v('e2', '02.mkv', 't1');
    v('e2hd', '02 1080p.mkv', 't1', 90);
  });

  tearDown(() async {
    DriveService.debugInstance = null;
    service.dispose();
    await env.tearDown();
  });

  Future<List<String>> titles({bool series = false}) async {
    final repo = CatalogRepository(
        playlist: (await DriveSource.current())!,
        series: series,
        database: env.db);
    return [
      for (final e in await repo.page(
          const CatalogQuery(scope: CatalogScope(CatalogScopeType.all)),
          offset: 0,
          limit: 100))
        e.title,
    ];
  }

  Future<List<String>> categories(CategoryType type) async => [
        for (final c in (await env.db
                .getAllCategoriesByPlaylist(DriveLink.playlistId))[type] ??
            const [])
          c.categoryName,
      ]..sort();

  test('elegir carpetas crea la lista con películas, series y carpetas',
      () async {
    var told = 0;
    final sub =
        EventBus().on<dynamic>('catalogue_changed').listen((_) => told++);
    addTearDown(sub.cancel);
    expect(await DriveSource.current(), isNull);

    await service.library.setFolders(folders);
    await pumpEventQueue();

    final list = (await PlaylistService.getPlaylists()).single;
    expect((list.id, list.name, list.lacksAccess),
        (DriveLink.playlistId, 'Google Drive', false));
    expect(await titles(), hasLength(3));
    expect((await titles()).join(' '),
        allOf(contains('Night Harbor'), contains('Faro'), contains('Ana')));
    expect(await titles(series: true), ['Puerto Gris']);
    // «Night Harbor (2019)» es su propia carpeta: agrupa la de encima.
    expect(await categories(CategoryType.vod), ['Cine', 'Vídeos de casa']);
    expect(await categories(CategoryType.series), ['Series']);
    expect(told, greaterThan(0), reason: 'Inicio y búsqueda se enteran');

    final episodes = await env.db.getM3uEpisodesBySeriesId(
        DriveLink.playlistId, 'drive:serie:puerto gris');
    expect(episodes.map((e) => (e.seasonNumber, e.episodeNumber)),
        unorderedEquals([(1, 1), (1, 2)]));
    expect(DriveLink.parse(
            episodes.firstWhere((e) => e.episodeNumber == 2).url)!.fileId,
        'e2hd', reason: 'del episodio repetido queda el archivo más grande');
  });

  test('indexar otra vez no cambia los identificadores, ni TMDb tampoco',
      () async {
    // Primero sin clave de TMDb; después, con ella.
    tmdb = (t, {year, required mediaType}) async =>
        throw const TmdbException(TmdbFailure.noKey, '');
    await service.library.setFolders(folders);
    Future<List<String>> ids() async => [
          for (final i
              in await env.db.getM3uItemsByPlaylist(DriveLink.playlistId))
            '${i.id} ${i.categoryId}',
          for (final s in await env.db.select(env.db.m3uSeries).get())
            s.seriesId,
        ]..sort();
    final before = await ids();
    tmdb = (t, {year, required mediaType}) async => [
          TmdbSearchResult(
            id: 7,
            mediaType: mediaType,
            title: 'Otro título',
            originalTitle: t,
            posterPath: '/p.jpg',
            releaseDate: year == null ? '2000-01-01' : '$year-01-01',
            voteAverage: 0,
          ),
        ];
    await service.library.reindex();
    expect(service.library.byId('m1')!.title, 'Otro título');
    expect(await ids(), before);
    expect(await titles(series: true), ['Otro título']);

    drive.files.remove('m2');
    await service.library.reindex();
    expect(await titles(), hasLength(2), reason: 'lo borrado en Drive se va');
  });

  test('si Google falla, el catálogo de antes sigue', () async {
    await service.library.setFolders(folders);
    drive.failures.add(('/drive/v3/files',
        FakeGoogleDrive.apiError(403, 'insufficientPermissions')));
    await service.library.reindex();
    expect(service.library.error, isNotNull);
    expect(await titles(), hasLength(3));
  });

  test('un vídeo que llega por la cuenta y por un enlace entra una vez',
      () async {
    await service.library.setFolders(folders);
    // La carpeta compartida por enlace está dentro de una elegida.
    drive.byLink.add('casa');
    drive.add(FakeFile(id: 'n1', name: 'Marea (2021).mkv', parents: ['cine']));
    await service.library.setFolders(const [
      ...folders,
      DriveFolderRef('casa', 'Vídeos de casa', byLink: true),
    ]);
    expect(service.library.error, isNull);
    final twice = service.library.videos.where((v) => v.id == 'c1');
    expect(twice.single.byLink, isFalse, reason: 'gana el de la cuenta');
    expect(await titles(), hasLength(4), reason: 'lo nuevo también entra');

    // Aunque el índice trajera repetidos, el catálogo se guarda.
    final v = service.library.byId('m1')!;
    expect(DriveSource.buildCatalogue([v, v]).items, hasLength(1));
  });

  test('si el catálogo no se puede guardar, se dice y no se atasca', () async {
    await service.library.setFolders(folders);
    await env.db.customStatement('CREATE TRIGGER falla BEFORE INSERT ON '
        "m3u_items BEGIN SELECT RAISE(ABORT, 'lleno'); END");
    drive.files.remove('m2');
    await service.library.reindex();
    expect(service.library.error!.error, DriveError.catalogue);
    expect(service.library.isIndexing, isFalse);
    expect(await titles(), hasLength(3), reason: 'el de antes sigue entero');

    await env.db.customStatement('DROP TRIGGER falla');
    await service.library.reindex();
    expect(service.library.error, isNull);
    expect(await titles(), hasLength(2));
  });

  test('una carpeta que ya no existe no frena a las demás', () async {
    drive.addFolder('vieja', 'Antigua');
    await service.library
        .setFolders(const [DriveFolderRef('vieja', 'Antigua'), ...folders]);
    expect(service.library.missingFolders, isEmpty);

    final lost = drive.files.remove('vieja')!;
    drive.add(FakeFile(id: 'n1', name: 'Marea (2021).mkv', parents: ['cine']));
    await service.library.reindex();
    expect(service.library.error, isNull);
    expect(service.library.missingFolders.map((f) => f.name), ['Antigua']);
    expect((await titles()).join(' '), contains('Marea'));
    expect(await titles(series: true), ['Puerto Gris']);

    // Se recuerda al volver a abrir, y se olvida si reaparece.
    final again = build();
    addTearDown(again.dispose);
    await again.library.load();
    expect(again.library.missingFolders.single.id, 'vieja');
    drive.add(lost);
    await service.library.reindex();
    expect(service.library.missingFolders, isEmpty);
  });

  test('la fuente de vídeos solo lee: Rensi no puede escribir con su permiso',
      () async {
    await service.library.setFolders(folders);
    final p = await DrivePlayback(service).proxy();
    addTearDown(DrivePlayback.stopProxy);
    expect(p.urlFor('m1', 'a.mkv'), isNotEmpty);
    final bytes = Uint8List(1);
    for (final client in [service.library.client, service.library.linkClient]) {
      for (final write in <Future<Object?> Function()>[
        () => client.createFolder('x'),
        () => client.upload(name: 'x', bytes: bytes, mimeType: 'a/b'),
        () => client.replace('m1', bytes, 'a/b'),
        () => client.delete('m1'),
      ]) {
        await expectLater(
            write(),
            throwsA(isA<DriveException>()
                .having((e) => e.detail, 'detail', 'read_only')));
      }
    }
    expect(drive.files, contains('m1'));
    expect(
        drive.log.where((l) => l.contains('/drive/') && !l.startsWith('GET ')),
        isEmpty);
  });

  test('el progreso de Drive sale en su «Seguir viendo»', () async {
    await service.library.setFolders(folders);
    final item = DrivePlayback(service);
    expect(item.queueFor(service.library.byId('e1')!), hasLength(3));
    await WatchHistoryService().saveWatchHistory(WatchHistory(
      playlistId: DriveLink.playlistId,
      contentType: ContentType.vod,
      streamId: DriveLink.streamIdOf('m2'),
      watchDuration: const Duration(minutes: 30),
      totalDuration: const Duration(minutes: 90),
      lastWatched: DateTime(2026),
      title: 'Faro (2020)',
    ));
    final repo = CatalogRepository(
        playlist: (await DriveSource.current())!,
        series: false,
        database: env.db);
    final resume = await repo.page(
        const CatalogQuery(
            scope: CatalogScope(CatalogScopeType.continueWatching)),
        offset: 0,
        limit: 10);
    expect(resume.single.title, contains('Faro'));
  });

  test('desvincular vacía la lista pero no la borra', () async {
    await service.library.setFolders(folders);
    await service.disconnect();
    expect(await DriveSource.current(), isNotNull);
    expect(await env.db.getM3uItemsByPlaylist(DriveLink.playlistId), isEmpty);
    expect(await categories(CategoryType.vod), isEmpty);
  });

  test('borrar la lista la quita del todo y no vuelve sola', () async {
    await service.library.setFolders(folders);
    final controller = PlaylistController();
    expect(await controller.deletePlaylist(DriveLink.playlistId), isTrue);
    expect(await PlaylistService.getPlaylists(), isEmpty);
    await service.refreshSource();
    await service.library.reindex();
    expect(await DriveSource.current(), isNull);
    expect(service.libraryConnected, isTrue, reason: 'el permiso no se toca');
  });

  test('al abrir la app se pone al día solo si hace falta', () async {
    await service.library.setFolders(folders);
    drive.log.clear();
    await service.refreshSource();
    expect(drive.log, isEmpty, reason: 'recién indexada no toca la red');
    final soon = DateTime.now().add(const Duration(hours: 25));
    drive.now = () => soon;
    drive.files.remove('m2');
    await service.refreshSource();
    expect(await titles(), hasLength(2));
  });

  group('permiso mínimo: solo lo elegido en Google', () {
    Future<void> pick(Iterable<String> ids) async {
      final request = auth.startConsent('http://127.0.0.1:1/', pick: true);
      final landed = drive.consent(request.url, picks: ids);
      await auth.finishConsent(request, request.readCode('$landed'));
      await service.onConnected(DriveGrant.library);
    }

    test('ve lo elegido y nada más, con sus subtítulos', () async {
      await auth.disconnect(DriveGrant.library);
      drive.add(FakeFile(
          id: 's1', name: 'Faro (2020).es.srt', parents: const ['cine']));
      await pick(['m2', 's1', 'e1']);
      expect((service.libraryConnected, service.picksFiles), (true, true));
      await service.library.setFolders(const [DriveFolderRef.picked]);
      expect(service.library.error, isNull);
      expect(service.library.videos.map((v) => v.id),
          unorderedEquals(['m2', 'e1']));
      expect(service.library.byId('m2')!.subtitles.single.id, 's1');
      expect(await titles(), hasLength(2),
          reason: 'sin ver su carpeta, «01.mkv» no se da por episodio');
      expect(await categories(CategoryType.vod), ['Google Drive']);

      await pick(['m1']);
      await service.library.reindex();
      expect(service.library.videos, hasLength(3), reason: 'lo elegido suma');
    });

    test('las carpetas elegidas dan nombre a lo que contienen', () async {
      await auth.disconnect(DriveGrant.library);
      await pick(['cine', 'm2', 'show', 't1', 'e1', 'e2']);
      await service.library.setFolders(const [DriveFolderRef.picked]);
      expect(await categories(CategoryType.vod), ['Cine']);
      expect(service.library.series.single.title, 'Puerto Gris');
    });

    test('dar lectura de todo exige ese permiso, no el otro', () async {
      final request = auth.startConsent('http://127.0.0.1:1/');
      final landed = drive.consent(request.url);
      await auth.finishConsent(request, request.readCode('$landed'));
      await service.refresh();
      expect(service.picksFiles, isFalse);
    });
  });

  test('canario: ni testigo ni dirección local salen del aparato', () async {
    await service.library.setFolders(folders);
    final tokens = (await auth.tokens(DriveGrant.library))!;
    final proxy = await DrivePlayback(service).proxy();
    addTearDown(DrivePlayback.stopProxy);
    final local = proxy.urlFor('m2', 'Faro (2020).mp4');
    final secrets = [
      tokens.accessToken,
      tokens.refreshToken,
      Uri.parse(local).pathSegments.first,
      '127.0.0.1',
      'Bearer',
      'googleapis',
    ];
    void clean(String text, String where) {
      for (final s in secrets) {
        expect(text.contains(s), isFalse, reason: '$where: $s');
      }
    }

    // Lo que leen el catálogo, Google TV, las copias y el envío a la TV.
    for (final table in env.db.allTables) {
      final rows = await env.db
          .customSelect('SELECT * FROM ${table.actualTableName}')
          .get();
      clean('${[for (final r in rows) r.data]}', table.actualTableName);
    }
    for (final i in await env.db.getM3uItemsByPlaylist(DriveLink.playlistId)) {
      clean('$i ${i.url}', 'el elemento');
    }
    final list = (await DriveSource.current())!;
    clean(jsonEncode(list.toJson()), 'la lista');

    for (final settingsOnly in [false, true]) {
      final d = await BackupCodec.decode(
          await BackupService.exportOutside(settingsOnly: settingsOnly));
      clean(
          [
            jsonEncode(d.header.toJson()),
            jsonEncode(d.payload),
            for (final p in d.pages()) '${p.table}${jsonEncode(p.rows)}',
          ].join(),
          'la copia');
    }
    // Ni con contraseña: el permiso es de este aparato.
    final locked = await BackupCodec.decode(
        await BackupService.exportOutside(passphrase: 'abcd'),
        passphrase: 'abcd');
    clean(jsonEncode(locked.payload), 'la copia con contraseña');
  });

  test('la copia lleva la lista y las carpetas; el catálogo se relee',
      () async {
    await service.library.setFolders(folders);
    final copy = await BackupService.exportOutside(passphrase: 'abcd');
    final d = await BackupCodec.decode(copy, passphrase: 'abcd');
    expect([for (final p in d.pages()) p.table], isNot(contains('m3u_items')));
    await env.wipe();
    await BackupService.importBackupBytes(copy, passphrase: 'abcd');
    PlaylistService.invalidateCache();
    expect((await DriveSource.current())!.url, DriveLink.playlistUrl);
  });

  test('los nombres raros sobreviven a la dirección del catálogo', () {
    for (final (id, name, byLink) in [
      ('a-B_9', 'Año/2020 100% #1?.mkv', false),
      ('Xy', 'नमस्ते 你好.mp4', true),
    ]) {
      final back =
          DriveLink.parse('${DriveLink(id, name, byLink: byLink)}')!;
      expect((back.fileId, back.fileName, back.byLink), (id, name, byLink));
    }
    for (final bad in ['http://x/a', 'gdrive://videos', 'gdrive://archivo/',
        'gdrive://archivo//x', 'gdrive://archivo/%E0%A4%A/x']) {
      expect(DriveLink.parse(bad), isNull, reason: bad);
    }
  });
}
