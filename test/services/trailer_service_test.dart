import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/trailer_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Respuestas reales de TMDb con claves y nombres cambiados.
final _answers =
    jsonDecode(File('test/fixtures/tmdb_videos.json').readAsStringSync())
        as Map<String, dynamic>;

List<TmdbVideo> _videos(String name) => [
  for (final v in _answers[name] as List)
    TmdbVideo.fromTmdbJson(v as Map<String, dynamic>),
];

TmdbVideo _v(
  String key, {
  String type = 'Trailer',
  String language = 'es',
  bool official = true,
  String at = '2020',
  String site = 'YouTube',
}) => TmdbVideo(
  key: key,
  site: site,
  type: type,
  language: language,
  official: official,
  publishedAt: at,
);

void main() {
  group('orden', () {
    test('tráiler, idioma, inglés, oficial y más reciente', () {
      final list = [
        _v('avance', type: 'Teaser', at: '2026'),
        _v('fr', language: 'fr'),
        _v('en-viejo', language: 'en', at: '2010'),
        _v('en-nuevo', language: 'en', at: '2024'),
        _v('es-no-oficial', official: false),
        _v('es'),
        _v('vimeo', site: 'Vimeo'),
        _v('clip', type: 'Clip'),
      ];
      expect(
        [for (final v in TmdbVideo.ranked(list, 'es')) v.key],
        ['es', 'es-no-oficial', 'en-nuevo', 'en-viejo', 'fr', 'avance'],
      );
    });

    test('el del proveedor va tras los tráileres, sin repetir y con tope', () {
      List<String> keys(String? panel, [int n = 1]) => trailerCandidates(
        videos: [
          for (var i = 0; i < n; i++) _v('t$i', at: '${2020 - i}'),
          _v('a', type: 'Teaser'),
        ],
        language: 'es',
        panel: panel,
      );
      expect(keys('p'), ['t0', 'p', 'a']);
      expect(keys('t0'), ['t0', 'a']);
      expect(keys(null, 9), hasLength(5));
    });

    test('respuestas reales', () {
      final many = TmdbVideo.ranked(_videos('varios'), 'es');
      expect((many.first.type, many.first.language), ('Trailer', 'es'));
      expect(many.last.type, 'Teaser');
      final teaser = TmdbVideo.ranked(_videos('solo_avance'), 'es');
      expect(teaser, isNotEmpty);
      expect(teaser.any((v) => v.isTrailer), isFalse);
      expect(
        TmdbVideo.ranked(_videos('otro_idioma'), 'es').first.language,
        'en',
      );
      expect(TmdbVideo.ranked(_videos('ninguno'), 'es'), isEmpty);
    });
  });

  test('a TMDb se le piden también los vídeos en otros idiomas', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await TmdbCredentialsService.saveCredential('api-key');
    late Uri asked;
    final service = TmdbService(
      client: MockClient((r) async {
        asked = r.url;
        return http.Response(
          jsonEncode({
            'id': 1,
            'title': 'x',
            'overview': 'y',
            'videos': {'results': _answers['otro_idioma']},
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final d = await service.detail(1, TmdbMediaType.movie, withCredits: true);
    expect(
      asked.queryParameters['include_video_language']!.split(','),
      containsAll(['es', 'en', 'null']),
    );
    expect(d.videos.first.publishedAt, isNotEmpty);
  });

  group('¿sigue existiendo?', () {
    Future<(bool, int)> ask(FutureOr<int> Function(int n) answer) async {
      var n = 0;
      final gone = await TrailerService(
        timeout: const Duration(milliseconds: 20),
        client: MockClient((r) async {
          n++;
          expect(r.url.host, 'www.youtube.com');
          expect(r.url.queryParameters.keys, {'format', 'url'});
          return http.Response('', await answer(n));
        }),
      ).isGone('abcdefghijk');
      return (gone, n);
    }

    test('retirado o privado', () async {
      for (final code in [400, 403, 404]) {
        expect(await ask((_) => code), (true, 1), reason: '$code');
      }
    });
    test('disponible, o solo no incrustable', () async {
      for (final code in [200, 401]) {
        expect(await ask((_) => code), (false, 1), reason: '$code');
      }
    });
    test('un fallo temporal se repite una vez; si sigue, se abre', () async {
      expect(await ask((n) => n == 1 ? 503 : 404), (true, 2));
      expect(await ask((_) => 429), (false, 2));
      expect(await ask((_) => throw const SocketException('x')), (false, 2));
      expect(await ask((_) => Completer<int>().future), (false, 2));
    });
  });
}
