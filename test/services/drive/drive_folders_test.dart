import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

import 'drive_test_support.dart';

/// Elegir una carpeta en el selector de Google con el permiso mínimo: Drive da
/// la carpeta y no su contenido. Nunca debe quedar en «nada» sin salida.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late Directory dir;
  late DriveLibrary lib;

  Future<DriveTokens> consent({bool pick = false, List<String> picks = const []}) {
    final r = auth.startConsent('http://127.0.0.1:8976/', pick: pick);
    return auth.finishConsent(
        r, r.readCode('${drive.consent(r.url, picks: picks)}'));
  }

  setUp(() {
    resetDriveStorage();
    drive = FakeGoogleDrive()..now = () => DateTime(2026, 5, 1);
    auth = fakeAuth(drive);
    dir = Directory.systemTemp.createTempSync('drive_folders');
    addTearDown(() => dir.deleteSync(recursive: true));
    lib = DriveLibrary(
      auth: auth,
      store: DriveIndexStore(directory: dir),
      retryDelay: Duration.zero,
      tmdbDelay: Duration.zero,
      tmdb: (t, {year, required mediaType}) async =>
          throw const TmdbException(TmdbFailure.noKey, ''),
    );
    drive
      ..addFolder('pelis', 'Películas')
      ..addFolder('accion', 'Acción', parent: 'pelis')
      ..addFolder('clasicos', 'Clásicos', parent: 'accion')
      ..addFolder('vacia', 'Vacía')
      ..addFolder('otra', 'No elegida');
    void v(String id, String name, String parent) =>
        drive.add(FakeFile(id: id, name: name, parents: [parent]));
    v('a1', 'Night Harbor (2019).mkv', 'accion');
    v('a1s', 'Night Harbor (2019).es.srt', 'accion');
    v('c1', 'Sol de Invierno (1961).mp4', 'clasicos');
    v('c1s', 'Sol de Invierno (1961).srt', 'clasicos');
    v('p1', 'Ocean Drive (2004).mkv', 'pelis');
    v('suelto', 'Cumpleaños.mp4', 'root');
    v('no', 'Secreto (2001).mkv', 'otra');
  });

  test('el selector pide archivos, varios, y no deja elegir carpetas', () {
    final q = auth.startConsent('http://127.0.0.1:8976/', pick: true)
        .url
        .queryParameters;
    expect(q['scope'], endsWith('/auth/drive.file'));
    expect(q['trigger_onepick'], 'true');
    expect(q['allow_multiple'], 'true');
    expect(q.containsKey('allow_folder_selection'), isFalse);
  });

  test('carpeta con subcarpetas y permiso mínimo: nada dentro, pero se sabe '
      'por qué', () async {
    final t = await consent(pick: true, picks: ['pelis']);
    expect(t.canReadAll, isFalse);
    await lib.load();
    await lib.setFolders(const [DriveFolderRef.picked]);
    expect(lib.error, isNull);
    expect(lib.videos, isEmpty);
    expect(lib.hasAccountVideos, isFalse);
    expect([for (final f in lib.pickedFolders) f.name], ['Películas']);
  });

  test('permiso parcial → completo: la carpeta marcada se lee entera, con '
      'subcarpetas y subtítulos', () async {
    await consent(pick: true, picks: ['pelis']);
    await lib.load();
    await lib.setFolders(const [DriveFolderRef.picked]);
    expect(lib.videos, isEmpty);

    final t = await consent();
    expect(t.canReadAll, isTrue);
    expect(await lib.adoptPickedFolders(), isTrue);
    expect(lib.error, isNull);
    expect(lib.pickedFolders, isEmpty);
    expect(lib.folders.map((f) => f.id), ['pelis']);
    expect({for (final v in lib.videos) v.id}, {'a1', 'c1', 'p1'});
    // Lo de fuera de la carpeta marcada no entra aunque ya se pueda leer.
    expect(lib.byId('no'), isNull);
    expect(lib.byId('a1')!.subtitles.single.id, 'a1s');
    expect(lib.byId('c1')!.subtitles.single.id, 'c1s');
    expect(lib.byId('p1')!.subtitles, isEmpty);
  });

  test('las carpetas marcadas se recuerdan al cerrar la app', () async {
    await consent(pick: true, picks: ['pelis', 'vacia']);
    await lib.load();
    await lib.setFolders(const [DriveFolderRef.picked]);
    final again = DriveLibrary(
        auth: auth, store: DriveIndexStore(directory: dir));
    await again.load();
    expect({for (final f in again.pickedFolders) f.id}, {'pelis', 'vacia'});
    expect(again.folders.first.isPicked, isTrue);
  });

  test('solo archivos sueltos con permiso mínimo: se listan con su subtítulo '
      'y no hay carpetas que arreglar', () async {
    await consent(pick: true, picks: ['a1', 'a1s', 'suelto']);
    await lib.load();
    await lib.setFolders(const [DriveFolderRef.picked]);
    expect({for (final v in lib.videos) v.id}, {'a1', 'suelto'});
    expect(lib.byId('a1')!.subtitles.single.name,
        'Night Harbor (2019).es.srt');
    expect(lib.pickedFolders, isEmpty);
    expect(lib.hasAccountVideos, isTrue);
    // Sin carpetas marcadas no hay nada que adoptar: se eligen en la TV.
    expect(await lib.adoptPickedFolders(), isFalse);
  });

  test('carpeta vacía con lectura completa: cero vídeos y sin error', () async {
    await consent();
    await lib.load();
    await lib.setFolders(const [DriveFolderRef('vacia', 'Vacía')]);
    expect(lib.error, isNull);
    expect(lib.videos, isEmpty);
    expect(lib.missingFolders, isEmpty);
  });

  test('muchas subcarpetas: se recorren todas, por páginas', () async {
    for (var i = 0; i < 45; i++) {
      drive.addFolder('s$i', 'Sub $i', parent: 'clasicos');
      drive.add(FakeFile(id: 'v$i', name: 'Vídeo $i.mkv', parents: ['s$i']));
    }
    await consent();
    await lib.load();
    final seen = <int>[];
    lib.addListener(() {
      final p = lib.progress;
      if (p != null) seen.add(p.folders);
    });
    await lib.setFolders(const [DriveFolderRef('pelis', 'Películas')]);
    expect(lib.videos, hasLength(48));
    // El avance se va contando: la interfaz no espera al final.
    expect(seen.toSet().length, greaterThan(2));
  });

  test('error de red al leer la carpeta: se dice y se conserva lo anterior',
      () async {
    await consent();
    await lib.load();
    await lib.setFolders(const [DriveFolderRef('pelis', 'Películas')]);
    expect(lib.videos, hasLength(3));
    for (var i = 0; i < 8; i++) {
      drive.failures.add(('/drive/v3/files', FakeResponse(0, const [])));
    }
    await lib.reindex();
    expect(lib.error!.error, DriveError.offline);
    expect(lib.isIndexing, isFalse);
    expect(lib.videos, hasLength(3));
    drive.failures.clear();
    await lib.reindex();
    expect(lib.error, isNull);
  });

  test('la carpeta de copias de Rensi no cuenta como carpeta marcada',
      () async {
    drive.add(FakeFile(
      id: 'copias',
      name: 'Rensi IPTV',
      mimeType: folderMime,
      appCreated: true,
      properties: const {'rensi_kind': 'backups'},
    ));
    await consent(pick: true, picks: ['suelto']);
    await lib.load();
    await lib.setFolders(const [DriveFolderRef.picked]);
    expect(lib.pickedFolders, isEmpty);
    expect(lib.videos.single.id, 'suelto');
  });

  group('la selección se suma, no se pisa', () {
    Set<String> ids() => {for (final v in lib.videos) v.id};

    test('sueltos elegidos en Google + lectura completa + carpetas: siguen '
        'los sueltos, con su subtítulo', () async {
      drive.add(FakeFile(id: 'sueltos', name: 'Cumpleaños.srt', parents: ['root']));
      await consent(pick: true, picks: ['suelto', 'sueltos', 'no']);
      await lib.load();
      await lib.setFolders(const [DriveFolderRef.picked]);
      expect(ids(), {'suelto', 'no'});

      // Da lectura de todo: no había carpetas marcadas, se eligen en la TV.
      await consent();
      expect(await lib.adoptPickedFolders(), isFalse);
      expect(lib.folders.any((f) => f.isPicked), isFalse);
      expect({for (final f in lib.looseFiles) f.id}, {'suelto', 'no'});
      // Nada del resto del Drive entra por haber dado la lectura.
      expect(ids(), {'suelto', 'no'});

      await lib.chooseFolders(const [DriveFolderRef('accion', 'Acción')]);
      expect(ids(), {'suelto', 'no', 'a1', 'c1'});
      expect(lib.byId('suelto')!.subtitles.single.id, 'sueltos');

      // Cambiar de carpetas tampoco los quita.
      await lib.chooseFolders(const [DriveFolderRef('vacia', 'Vacía')]);
      expect(ids(), {'suelto', 'no'});

      // Y se recuerda al cerrar la app.
      final again =
          DriveLibrary(auth: auth, store: DriveIndexStore(directory: dir));
      await again.load();
      expect({for (final f in again.looseFiles) f.id}, {'suelto', 'no'});
      expect({for (final v in again.videos) v.id}, {'suelto', 'no'});
    });

    test('sueltos + carpeta marcada en Google: al dar lectura salen los dos',
        () async {
      await consent(pick: true, picks: ['suelto', 'pelis']);
      await lib.load();
      await lib.setFolders(const [DriveFolderRef.picked]);
      expect(ids(), {'suelto'});
      await consent();
      expect(await lib.adoptPickedFolders(), isTrue);
      expect(ids(), {'suelto', 'a1', 'c1', 'p1'});
    });

    test('quitar los sueltos es cosa de quien elige, y un suelto borrado en '
        'Drive se olvida solo', () async {
      await consent(pick: true, picks: ['suelto', 'no']);
      await lib.load();
      await lib.setFolders(const [DriveFolderRef.picked]);
      await consent();
      await lib.adoptPickedFolders();
      drive.files.remove('no');
      await lib.reindex();
      expect(lib.error, isNull);
      expect(ids(), {'suelto'});
      expect(lib.looseFiles.single.id, 'suelto');

      await lib.chooseFolders(const [DriveFolderRef('accion', 'Acción')],
          keepLooseFiles: false);
      expect(lib.looseFiles, isEmpty);
      expect(ids(), {'a1', 'c1'});
    });

    test('un suelto que también sale por una carpeta elegida entra una vez, y '
        'sigue ahí al quitar esa carpeta', () async {
      await consent(pick: true, picks: ['a1', 'suelto']);
      await lib.load();
      await lib.setFolders(const [DriveFolderRef.picked]);
      await consent();
      await lib.adoptPickedFolders();
      await lib.chooseFolders(const [DriveFolderRef('accion', 'Acción')]);
      expect(ids(), {'a1', 'c1', 'suelto'});
      expect(lib.videos, hasLength(3));
      // Gana el de la carpeta, que sabe su carpeta y sus subtítulos.
      expect(lib.byId('a1')!.subtitles.single.id, 'a1s');
      expect(lib.byId('a1')!.folder, 'Acción');

      await lib.chooseFolders(const [DriveFolderRef('vacia', 'Vacía')]);
      expect(ids(), {'a1', 'suelto'});
    });

    test('los enlaces compartidos no se pierden al elegir carpetas', () async {
      const link = 'carpeta-publica-1';
      drive
        ..addFolder(link, 'De un amigo')
        ..add(FakeFile(id: 'pub', name: 'Faro (2020).mkv', parents: const [link]))
        ..byLink.add(link);
      await consent();
      await lib.load();
      await lib.setFolders(const [
        DriveFolderRef('pelis', 'Películas'),
        DriveFolderRef(link, 'De un amigo', byLink: true),
      ]);
      await lib.chooseFolders(const [DriveFolderRef('vacia', 'Vacía')]);
      expect(lib.folders.map((f) => f.id), ['vacia', link]);
      expect(lib.videos.single.id, 'pub');
    });
  });

  group('con lectura completa, «lo elegido en Google» no pisa lo elegido aquí',
      () {
    test('«Mi unidad» sigue siendo «Mi unidad» al volver a indexar', () async {
      await consent(pick: true, picks: ['suelto']);
      await lib.load();
      await lib.setFolders(const [DriveFolderRef.picked]);
      await consent();
      await lib.adoptPickedFolders();
      await lib.chooseFolders(const [DriveFolderRef('root', 'Mi unidad')]);
      await lib.reindex();
      expect(lib.folders.where((f) => !f.file).map((f) => f.id), ['root']);
      expect(lib.pickedFolders, isEmpty);
      expect(lib.videos, hasLength(5));
    });

    test('un aparato que quedó con el estado antiguo se arregla solo',
        () async {
      // Lo que dejaba la versión anterior: «lo elegido» junto a «Mi unidad».
      await consent();
      await lib.load();
      await lib.setFolders(const [
        DriveFolderRef.picked,
        DriveFolderRef('pelis', 'Películas'),
      ]);
      expect(lib.folders.map((f) => f.id), ['pelis']);
      expect(lib.pickedFolders, isEmpty);
      expect({for (final v in lib.videos) v.id}, {'a1', 'c1', 'p1'});
    });
  });

  test('lo que era «película» y ahora es capítulo vuelve a buscar su ficha',
      () async {
    drive.addFolder('bahia', 'Bahía Sur');
    for (final n in [1, 2, 3]) {
      drive.add(FakeFile(
          id: 'b$n', name: 'Bahía Sur - 0$n.mkv', parents: const ['bahia']));
    }
    // Lo que dejó la versión anterior: una película con la ficha de otra obra.
    await DriveIndexStore(directory: dir).write(DateTime(2026, 4, 30), const [
      DriveVideo(
          id: 'b1', fileName: 'Bahía Sur - 01.mkv', title: 'Otra obra',
          tmdbId: 7, poster: 'p', matched: true, nameKey: 'bahia sur 01'),
    ]);
    await consent();
    await lib.load();
    expect(lib.byId('b1')!.title, 'Otra obra');
    await lib.setFolders(const [DriveFolderRef('bahia', 'Bahía Sur')]);
    final b1 = lib.byId('b1')!;
    expect((b1.kind, b1.title, b1.tmdbId, b1.episode),
        (DriveVideoKind.episode, 'Bahía Sur', null, 1));
    expect(lib.series.single.episodes.map((e) => e.episode), [1, 2, 3]);
    // Si se entiende igual que antes, la ficha se conserva.
    expect(b1.keepingMatch(b1.withTmdb(null)).matched, isTrue);
  });
}
