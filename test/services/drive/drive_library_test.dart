import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_name_parser.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

import 'drive_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('nombres', () {
    // Títulos inventados y clásicos con trampa (números en el título).
    const titles = [
      'La Casa del Lago', 'El Último Tren', 'Night Harbor', 'Señales',
      'Los 4 Caminos', 'Ocean Drive', 'Über den Wolken', 'Café Noir',
      'The Long Way Home', '12 Monedas', 'Mr & Mrs Lark', 'Sol de Invierno',
    ];
    test('películas: 12 títulos × 9 formas de escribirlos', () {
      for (final t in titles) {
        final dots = t.replaceAll(' ', '.');
        for (final name in [
          '$t (2019).mkv',
          '$t [2019].mp4',
          '$t 2019.avi',
          '$dots.2019.1080p.BluRay.x264.mkv',
          '$dots.2019.2160p.WEB-DL.DDP5.1.HEVC-GRP.mkv',
          '${t.replaceAll(' ', '_')}_2019_720p.mp4',
          '[GRP] $t (2019) [1080p].mkv',
          '$t - 2019 - Castellano.m4v',
          '$t (2019) (1080p BluRay).mkv',
        ]) {
          final n = parseDriveVideoName(name);
          expect((n.title, n.year, n.isEpisode), (t, 2019, false),
              reason: name);
        }
      }
    });

    test('episodios: 12 títulos × 9 formas', () {
      for (final t in titles) {
        final dots = t.replaceAll(' ', '.');
        for (final (name, folders) in <(String, List<String>)>[
          ('$t S02E05.mkv', []),
          ('$dots.S02E05.1080p.WEB.mkv', []),
          ('$t - 2x05 - El regreso.avi', []),
          ('$t s02 e05.mp4', []),
          ('$t Temporada 2 Capítulo 5.mkv', []),
          ('$t (2019) S02E05.mkv', []),
          ('S02E05.mkv', [t]),
          ('05 - El regreso.mkv', ['Temporada 2', t]),
          ('Episodio 5.mkv', ['Season 02', '$t (2019)']),
        ]) {
          final n = parseDriveVideoName(name, folders);
          expect((n.title, n.season, n.episode), (t, 2, 5),
              reason: '$name $folders');
        }
      }
    });

    test('números que parecen años', () {
      (String, int?) p(String n) {
        final x = parseDriveVideoName(n);
        return (x.title, x.year);
      }

      expect(p('1917 (2019).mkv'), ('1917', 2019));
      expect(p('1917.2019.1080p.mkv'), ('1917', 2019));
      expect(p('2001 A Space Odyssey (1968).mkv'),
          ('2001 A Space Odyssey', 1968));
      expect(p('Blade Runner 2049 (2017).mkv'), ('Blade Runner 2049', 2017));
      expect(p('Blade.Runner.2049.2017.mkv'), ('Blade Runner 2049', 2017));
      expect(p('2012.mkv'), ('2012', null));
    });

    test('lo que no se reconoce conserva su nombre', () {
      for (final n in ['Cumpleaños de Ana.mp4', 'VID_20230514_101010.mp4',
          'clip.mov']) {
        final x = parseDriveVideoName(n);
        expect(x.title, isNotEmpty);
        expect(x.isEpisode, isFalse);
        expect(x.year, isNull, reason: n);
      }
      expect(parseDriveVideoName('Notas 1080x720.mp4').isEpisode, isFalse);
    });
  });

  test('subtítulos junto al vídeo', () {
    DriveFile f(String n) => DriveFile(id: n, name: n);
    final subs = DriveVideo.subtitlesFor('Peli (2020).mkv', [
      f('Peli (2020).es.srt'),
      f('Peli (2020).srt'),
      f('Peli (2020) extras.srt'),
      f('Otra.srt'),
      f('Peli (2020).mkv'),
    ]);
    expect(subs.map((s) => s.name),
        ['Peli (2020).srt', 'Peli (2020).es.srt']);
  });

  group('índice', () {
    late FakeGoogleDrive drive;
    late DriveAuth auth;
    late Directory dir;
    late DateTime clock;

    DriveLibrary library({DriveTmdbLookup? tmdb}) => DriveLibrary(
          auth: auth,
          store: DriveIndexStore(directory: dir),
          retryDelay: Duration.zero,
          tmdbDelay: Duration.zero,
          tmdb: tmdb ??
              ((t, {year, required mediaType}) async =>
                  throw const TmdbException(TmdbFailure.noKey, '')),
        );

    setUp(() async {
      resetDriveStorage();
      clock = DateTime(2026, 5, 1);
      drive = FakeGoogleDrive()..now = () => clock;
      auth = fakeAuth(drive);
      dir = Directory.systemTemp.createTempSync('drive_index');
      addTearDown(() => dir.deleteSync(recursive: true));
      await connect(drive, auth, DriveGrant.library);
      drive
        ..addFolder('cine', 'Cine')
        ..addFolder('series', 'Series')
        ..addFolder('show', 'Puerto Gris', parent: 'series')
        ..addFolder('t1', 'Temporada 1', parent: 'show')
        ..addFolder('ajena', 'No elegida');
      void v(String id, String name, String parent) =>
          drive.add(FakeFile(id: id, name: name, parents: [parent]));
      v('m1', 'Night Harbor (2019).mkv', 'cine');
      v('m1s', 'Night Harbor (2019).es.srt', 'cine');
      v('casa', 'Cumpleaños.mp4', 'cine');
      v('doc', 'lista.txt', 'cine');
      v('e2', '02.mkv', 't1');
      v('e1', '01.mkv', 't1');
      v('no', 'Secreto (2001).mkv', 'ajena');
    });

    const folders = [
      DriveFolderRef('cine', 'Cine'),
      DriveFolderRef('series', 'Series'),
    ];

    test('recorre subcarpetas y clasifica', () async {
      drive.pageLimit = 2; // también prueba la paginación
      final lib = library();
      await lib.setFolders(folders);
      expect(lib.error, isNull);
      expect(lib.movies.map((v) => v.id), ['m1']);
      expect(lib.movies.single.subtitles.single.id, 'm1s');
      expect(lib.others.map((v) => v.id), ['casa']);
      final show = lib.series.single;
      expect(show.title, 'Puerto Gris');
      expect(show.episodes.map((e) => e.id), ['e1', 'e2']);
      expect(show.episodes.first.episodeCode, 'S01E01');
      expect(lib.byId('no'), isNull);
    });

    test('carpeta por enlace: sin cuenta, junto a las de la cuenta', () async {
      const id = 'carpeta-publica-1';
      drive
        ..addFolder(id, 'De un amigo')
        ..add(FakeFile(id: 'pub', name: 'Faro (2020).mkv', parents: const [id]))
        ..byLink.add(id);
      final lib = library();
      await lib.setFolders(folders);
      await lib.addLink(
          'https://drive.google.com/drive/folders/$id?usp=sharing');
      expect(lib.error, isNull);
      expect(lib.folders.last.name, 'De un amigo');
      expect(lib.movies.map((v) => (v.id, v.byLink)),
          containsAll([('pub', true), ('m1', false)]));
      // Sin cuenta siguen valiendo las del enlace.
      await auth.disconnect(DriveGrant.library);
      final alone = library();
      await alone.load();
      expect(alone.folders.last.byLink, isTrue);
      expect(alone.byId('pub')!.byLink, isTrue);
      await alone.setFolders([alone.folders.last]);
      expect(alone.error, isNull);
      expect(alone.movies.single.id, 'pub');
    });

    test('un enlace que no vale se rechaza sin tocar nada', () async {
      final lib = library();
      for (final (text, error) in [
        ('hola', DriveError.invalidResponse),
        ('https://example.org/drive/folders/abcdefghijkl',
            DriveError.invalidResponse),
        ('https://drive.google.com/drive/folders/privada-12345',
            DriveError.notFound),
      ]) {
        await expectLater(lib.addLink(text),
            throwsA(isA<DriveException>().having((e) => e.error, 'e', error)));
      }
      expect(lib.folders, isEmpty);
      expect(DriveFolderRef.idFromLink(
          'https://drive.google.com/drive/u/0/folders/abcdefghijkl'),
          'abcdefghijkl');
      expect(DriveFolderRef.idFromLink(
          'https://drive.google.com/open?id=abcdefghijkl'), 'abcdefghijkl');
    });

    test('sobrevive a cerrar la app', () async {
      await library().setFolders(folders);
      final again = library();
      await again.load();
      expect(again.folders, folders);
      expect(again.videos, hasLength(4));
      expect(again.byId('m1')!.subtitles.single.name, endsWith('.es.srt'));
      expect(again.isStale, isFalse);
      clock = clock.add(const Duration(hours: 25));
      expect(again.isStale, isTrue);
    });

    test('un atajo a una carpeta que la contiene no entra en bucle', () async {
      drive.add(FakeFile(
        id: 'atajo',
        name: 'Volver',
        mimeType: 'application/vnd.google-apps.shortcut',
        parents: const ['t1'],
        shortcutTarget: 'series',
        shortcutMime: folderMime,
      ));
      final lib = library();
      await lib.setFolders(folders);
      expect(lib.videos, hasLength(4));
    });

    test('si falla a medias se conserva el índice anterior', () async {
      final lib = library();
      await lib.setFolders(folders);
      drive.failures.add((
        '/drive/v3/files',
        FakeGoogleDrive.apiError(403, 'insufficientPermissions'),
      ));
      await lib.reindex();
      expect(lib.error!.error, DriveError.missingScope);
      expect(lib.isIndexing, isFalse);
      expect(lib.videos, hasLength(4));
    });

    test('TMDb: una búsqueda por título, precisión y memoria', () async {
      final asked = <String>[];
      Future<List<TmdbSearchResult>> tmdb(String t,
          {int? year, required TmdbMediaType mediaType}) async {
        asked.add('$t/${mediaType.name}');
        return [
          TmdbSearchResult(
            id: 1,
            mediaType: mediaType,
            title: '$t Returns',
            voteAverage: 0,
          ),
          TmdbSearchResult(
            id: 2,
            mediaType: mediaType,
            title: 'Título local',
            originalTitle: t,
            posterPath: '/p.jpg',
            releaseDate: '2019-02-02',
            voteAverage: 0,
          ),
        ];
      }

      final lib = library(tmdb: tmdb);
      await lib.setFolders(folders);
      expect(asked.toSet(),
          {'Night Harbor/movie', 'Puerto Gris/tv', 'Cumpleaños/movie'});
      expect(asked, hasLength(3), reason: 'un episodio no repite la búsqueda');
      expect(lib.byId('m1')!.tmdbId, 2);
      expect(lib.series.single.episodes, hasLength(2));
      expect(lib.series.single.poster, contains('/p.jpg'));

      asked.clear();
      await lib.reindex();
      expect(asked, isEmpty);
      expect(lib.byId('m1')!.tmdbId, 2);
    });

    test('TMDb: un año distinto no es la misma película', () {
      const v = DriveVideo(
          id: 'a', fileName: 'a', title: 'Señales', year: 2002);
      TmdbSearchResult r(int id, String date) => TmdbSearchResult(
            id: id,
            mediaType: TmdbMediaType.movie,
            title: 'Senales',
            releaseDate: date,
            voteAverage: 0,
          );
      expect(DriveLibrary.pickTmdbMatch(v, [r(1, '1999-01-01')]), isNull);
      expect(
        DriveLibrary.pickTmdbMatch(v, [r(1, '1999-01-01'), r(2, '2003-01-01')])!
            .id,
        2,
      );
    });

    test('desvincular borra el índice', () async {
      final lib = library();
      await lib.setFolders(folders);
      await lib.forget();
      expect(lib.videos, isEmpty);
      final again = library();
      await again.load();
      expect(again.videos, isEmpty);
    });
  });
}
