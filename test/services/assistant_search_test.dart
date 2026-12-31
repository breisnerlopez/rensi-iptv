import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/services/assistant_search_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('enlaces: búsqueda, título y basura', () {
    AssistantLink? p(String? s) => AssistantLink.tryParse(s);
    expect(p('rensi://search?q=Ni%C3%B1o%20bonito')!.query, 'Niño bonito');
    expect(p('rensi://search?q=busca%20dune')!.query, 'dune');
    final t = p('rensi://search?p=a&t=movie&id=7')!;
    expect((t.playlistId, t.type, t.id), ('a', ContentType.vod, '7'));
    for (final bad in [
      null, '', 'rensi://open?q=x', 'https://search?q=x', 'rensi://search',
      'rensi://search?q=', 'rensi://search?p=a&t=otro&id=7',
      'rensi://search?q=${'x' * 3000}', //
    ]) {
      expect(p(bad), isNull, reason: '$bad');
    }
  });

  test('la consulta del proveedor de Android funciona sobre la base real',
      () async {
    final kotlin = File('android/app/src/main/kotlin/info/breisner/rensi/iptv/'
            'SearchSuggestionsProvider.kt')
        .readAsStringSync();
    final sql =
        RegExp(r'const val SQL = """(.*?)"""', dotAll: true).firstMatch(kotlin)![1]!;
    final db = createTestDatabase();
    await getIt.reset();
    PlaylistService.invalidateCache();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    getIt.registerSingleton<AppDatabase>(db);
    addTearDown(() async {
      await getIt.reset();
      await db.close();
    });
    await PlaylistService.savePlaylist(Playlist(
      id: 'a', name: 'A', type: PlaylistType.xtream, url: 'https://a.example',
      username: 'u', password: 'p', createdAt: DateTime(2026), //
    ));
    for (final (id, name, cat) in [
      ('1', '4K - Dune (2021)', 'c'),
      ('2', 'Dune prohibida', 'adult'),
      ('3', 'Otra', 'c'),
    ]) {
      await db.into(db.vodStreams).insert(VodStreamsCompanion.insert(
            streamId: id, name: name, streamIcon: '', categoryId: cat,
            rating: '', rating5based: 0, containerExtension: 'mkv',
            playlistId: 'a', cleanTitle: Value(id == '1' ? 'Dune' : null),
            releaseYear: Value(id == '1' ? 2021 : null), //
          ));
    }
    await db.into(db.liveStreams).insert(LiveStreamsCompanion.insert(
          streamId: '9', name: 'Dune TV', streamIcon: '', categoryId: 'c',
          epgChannelId: '', playlistId: 'a', //
        ));
    await SearchRepository.instance.warmUp();
    Future<List<Map<String, dynamic>>> run(List<String> excluded) async => [
          for (final r in await db.customSelect(
            sql.replaceFirst(
                '/*excluidas*/', List.filled(excluded.length, '?').join(',')),
            variables: [
              const Variable<String>(' dune'),
              for (final e in excluded) Variable<String>(e),
            ],
          ).get())
            r.data,
        ];
    expect(await run(['adult']), [
      {'kind': 1, 'pl': 'a', 'item': '1', 'title': 'Dune', 'year': 2021},
      {'kind': 0, 'pl': 'a', 'item': '9', 'title': 'Dune TV', 'year': null},
    ]);
    expect(await run([]), hasLength(3));

    final playlist = (await PlaylistService.getPlaylists()).single;
    final found = await SearchRepository.instance
        .find(playlist, ContentType.vod, '1');
    expect(found!.content.name, '4K - Dune (2021)');
  });
}
