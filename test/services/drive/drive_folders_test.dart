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
}
