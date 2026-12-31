// Subtítulos en línea contra un servidor HTTP simulado de verdad (bucle local):
// búsqueda, descarga, límite de peticiones, cupo agotado, clave mala y guardado.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_client.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_credentials.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_store.dart';
import 'package:rensi_iptv/services/subtitles/title_subtitles.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:shared_preferences/shared_preferences.dart';

const srt = '1\n00:00:01,000 --> 00:00:03,000\n¡Hola, señor!\n';

Map<String, Object?> row(int id, String lang,
        {int downloads = 0, bool ai = false, int files = 1}) =>
    {
      'id': '$id',
      'attributes': {
        'language': lang,
        'download_count': downloads,
        'ai_translated': ai,
        'hearing_impaired': false,
        'release': 'Pelicula.$id.WEB',
        'files': [
          for (var i = 0; i < files; i++) {'file_id': id + i, 'file_name': 'a'},
        ],
      },
    };

class FakeApi {
  late HttpServer server;
  final List<HttpRequest> requests = [];
  final List<String> bodies = [];
  List<Map<String, Object?>> rows = [];

  /// Respuestas forzadas (código, cabeceras) antes de contestar bien.
  final List<(int, Map<String, String>)> failures = [];
  int remaining = 5;

  Uri get base => Uri.parse('http://127.0.0.1:${server.port}/api/v1');
  Iterable<String> get paths => requests.map((r) => r.uri.path);

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      requests.add(r);
      bodies.add(await utf8.decodeStream(r));
      final res = r.response;
      if (failures.isNotEmpty) {
        final (code, headers) = failures.removeAt(0);
        res.statusCode = code;
        headers.forEach(res.headers.set);
        res.write('{"message":"no"}');
      } else if (r.uri.path.endsWith('/subtitles')) {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'total_count': rows.length, 'data': rows}));
      } else if (r.uri.path.endsWith('/download')) {
        remaining--;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'link': 'http://127.0.0.1:${server.port}/file/x.srt',
          'remaining': remaining,
        }));
      } else {
        res.add([0xEF, 0xBB, 0xBF, ...utf8.encode(srt)]); // con BOM
      }
      await res.close();
    });
  }
}

void main() {
  late FakeApi api;
  late OpenSubtitlesClient client;
  late Directory root;

  setUp(() async {
    api = FakeApi();
    await api.start();
    client = OpenSubtitlesClient(
        apiKey: 'clave', userAgent: 'RensiIPTV v9.9', base: api.base);
    root = await Directory.systemTemp.createTemp('subs_test');
  });
  tearDown(() async {
    client.close();
    await api.server.close(force: true);
    await root.delete(recursive: true);
  });

  Matcher fails(OnlineSubtitlesError e) =>
      throwsA(isA<OnlineSubtitlesException>().having((x) => x.error, 'error', e));

  group('cliente', () {
    test('película: por identificador, cabeceras y parámetros ordenados', () async {
      api.rows = [row(1, 'es', downloads: 9), row(2, 'EN'), row(3, 'es', files: 2)];
      final list = await client.search(
          tmdbId: 550, query: 'El Club', languages: ['es', 'en', 'EA']);
      final r = api.requests.single;
      expect(r.headers.value('api-key'), 'clave');
      expect(r.headers.value('user-agent'), 'RensiIPTV v9.9');
      expect(r.uri.query, 'languages=ea%2Cen%2Ces&tmdb_id=550');
      // El partido en dos discos no sirve para un vídeo de una pieza.
      expect([for (final s in list) (s.fileId, s.language)], [(1, 'es'), (2, 'en')]);
    });

    test('episodio: por la serie, con temporada y número', () async {
      await client.search(parentTmdbId: 1399, season: 2, episode: 3, query: 'x');
      expect(api.requests.single.uri.query,
          'episode_number=3&parent_tmdb_id=1399&season_number=2');
    });

    test('sin identificador: por texto en minúsculas', () async {
      await client.search(query: 'El Club De la Lucha');
      expect(api.requests.single.uri.query, 'query=el+club+de+la+lucha');
    });

    test('descarga: pide el enlace, cuenta el cupo y no manda la clave al enlace',
        () async {
      final ticket = await client.requestDownload(77);
      expect(jsonDecode(api.bodies.single), {'file_id': 77, 'sub_format': 'srt'});
      expect(ticket.remaining, 4);
      expect(await client.download(ticket.link), srt); // sin BOM y con acentos
      expect(api.requests.last.headers.value('api-key'), isNull);
    });

    test('429: espera lo que diga el servidor y reintenta una vez', () async {
      api
        ..rows = [row(1, 'es')]
        ..failures.add((429, {'ratelimit-reset': '1'}));
      expect(await client.search(tmdbId: 1), hasLength(1));
      expect(api.requests, hasLength(2));
      api.failures.addAll([(429, {}), (429, {})]);
      await expectLater(
          client.search(tmdbId: 1), fails(OnlineSubtitlesError.rateLimited));
      api.failures.add((429, {'ratelimit-reset': '600'}));
      final before = api.requests.length;
      await expectLater(
          client.search(tmdbId: 1), fails(OnlineSubtitlesError.rateLimited));
      expect(api.requests.length, before + 1); // no se queda esperando 10 min
    });

    test('cupo agotado, clave mala, servidor caído y sin red', () async {
      api.failures.add((406, {}));
      await expectLater(
          client.requestDownload(1), fails(OnlineSubtitlesError.quota));
      api.failures.add((403, {}));
      await expectLater(
          client.search(tmdbId: 1), fails(OnlineSubtitlesError.badKey));
      api.failures.add((500, {}));
      await expectLater(
          client.search(tmdbId: 1), fails(OnlineSubtitlesError.network));
      await api.server.close(force: true);
      await expectLater(
          client.search(tmdbId: 1), fails(OnlineSubtitlesError.network));
    });
  });

  group('por título', () {
    late SubtitleStore store;
    SubtitleQuery query = const SubtitleQuery(title: 'Uno', tmdbId: 1);
    TitleSubtitles subject() => TitleSubtitles(
        client: client,
        store: store,
        query: () => query,
        languages: () async => ['es', 'ea', 'en']);
    setUp(() {
      store = SubtitleStore(root: () async => root);
      query = const SubtitleQuery(title: 'Uno', tmdbId: 1);
    });

    test('idioma preferido primero, luego los más descargados y al final los automáticos',
        () async {
      api.rows = [
        row(1, 'en', downloads: 900),
        row(2, 'es', downloads: 5),
        row(3, 'es', downloads: 50),
        row(4, 'es', downloads: 999, ai: true),
        row(5, 'ea'),
      ];
      final list = await subject().search();
      expect([for (final s in list) s.fileId], [3, 2, 4, 5, 1]);
    });

    test('lo descargado se guarda con su título y no vuelve a gastar cupo', () async {
      api.rows = [row(1, 'en'), row(2, 'es')];
      final s = subject();
      final list = await s.search();
      expect(s.remaining, isNull);
      expect(await s.fetch(list.last), srt);
      expect(s.remaining, 4);

      // Otra sesión, mismo título: sale primero, marcado, y sin red.
      final again = subject();
      final next = await again.search();
      expect((next.first.fileId, next.first.saved), (1, true));
      expect(next, hasLength(2));
      api.requests.clear();
      expect(await again.fetch(next.first), srt);
      expect(api.requests, isEmpty);

      // Sin conexión se ofrece lo guardado; en otro título, nada.
      await api.server.close(force: true);
      expect(await subject().search(), hasLength(1));
      query = const SubtitleQuery(
          title: 'Uno', tmdbId: 1, season: 1, episode: 1, isEpisode: true);
      await expectLater(subject().search(), fails(OnlineSubtitlesError.network));
    });

    test('se conservan los últimos ${SubtitleStore.maxTitles} títulos', () async {
      const one = OnlineSubtitle(fileId: 1, language: 'es');
      for (var i = 0; i < SubtitleStore.maxTitles + 3; i++) {
        await store.save('t$i', one, srt);
      }
      expect(root.listSync(), hasLength(SubtitleStore.maxTitles));
      expect(await store.list('t${SubtitleStore.maxTitles + 2}'), hasLength(1));
    });

    test('un índice dañado no impide ver el resto', () async {
      await store.save('t', const OnlineSubtitle(fileId: 1, language: 'es'), srt);
      final dir = root.listSync().single.path;
      File('$dir/2.json').writeAsStringSync('{');
      expect(await store.list('t'), hasLength(1));
      expect(await store.read('t', 1), srt);
    });
  });

  test('códigos de idioma', () {
    expect(openSubtitlesLanguages('spa'), ['es', 'ea']);
    expect(openSubtitlesLanguages('pt-BR'), ['pt-br']);
    expect(openSubtitlesLanguages('en_US'), ['en']);
    for (final none in ['auto', 'null', 'off', '', null]) {
      expect(openSubtitlesLanguages(none), isEmpty);
    }
  });

  group('clave', () {
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
    });
    test('sin ninguna, apagado; con la del usuario, encendido', () async {
      expect(await OpenSubtitlesCredentials.resolve(), isNull);
      await OpenSubtitlesCredentials.save('  mia ');
      expect((await OpenSubtitlesCredentials.resolve())!.key, 'mia');
      await OpenSubtitlesCredentials.save('');
      expect(await OpenSubtitlesCredentials.resolve(), isNull);
    });
    test('en QA, clave ficticia contra el simulado', () async {
      expect(await OpenSubtitlesCredentials.resolve(qa: true), isNull);
      SharedPreferences.setMockInitialValues(
          {'qa_base_opensubtitles': 'http://127.0.0.1:9/api/v1'});
      final a = (await OpenSubtitlesCredentials.resolve(qa: true))!;
      expect((a.key, a.base!.port), ('qa', 9));
      expect(await OpenSubtitlesCredentials.resolve(), isNull);
    });
  });
}
