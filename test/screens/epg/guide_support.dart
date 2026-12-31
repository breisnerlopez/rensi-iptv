import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';

/// Sábado 15-08-2026, 20:10 (hora local de la máquina).
final DateTime guideNow = DateTime(2026, 8, 15, 20, 10);

/// Guía inventada: programas de una hora en punto, `P<canal>-<hora local>`. Los
/// canales múltiplos de 7 no tienen guía.
class FakeEpgStore implements EpgStore {
  final ValueNotifier<int> _changes = ValueNotifier(0);
  bool empty = false;
  bool fail = false;

  /// Lo que tarda la base. Responde en orden, como el isolate de verdad.
  Duration delay = Duration.zero;
  Future<void> _tail = Future.value();
  final List<List<String>> asked = [];

  @override
  Listenable get changes => _changes;
  void changed() => _changes.value++;

  static EpgProgramme programme(String key, int start) {
    final t = DateTime.fromMillisecondsSinceEpoch(start * 1000);
    return EpgProgramme(
      start: start,
      end: start + 3600,
      title: 'P$key-${t.hour}',
      textId: start,
    );
  }

  @override
  Future<Map<String, List<EpgProgramme>>> range(String playlistId,
      List<String>? keys, DateTime from, DateTime to) async {
    if (delay > Duration.zero) {
      final d = delay;
      await (_tail = _tail.then((_) => Future<void>.delayed(d)));
    }
    if (fail) throw StateError('sin base');
    asked.add(keys ?? const []);
    if (empty) return const {};
    final a = epgSeconds(from), b = epgSeconds(to);
    return {
      for (final k in keys!)
        if (int.parse(k) % 7 != 0)
          k: [
            for (var t = a - a % 3600; t < b; t += 3600) programme(k, t),
          ],
    };
  }

  @override
  Future<Map<String, EpgNowNext>> nowNext(
          String playlistId, List<String>? keys, DateTime at) async =>
      const {};

  @override
  Future<EpgProgramme> details(EpgProgramme p) async =>
      p.withDetails(null, 'Sinopsis de ${p.title}');
}

final Playlist guidePlaylist = Playlist(
  id: 'lista',
  name: 'Lista',
  type: PlaylistType.xtream,
  createdAt: DateTime(2026),
);

late AppDatabase guideDb;

/// Base en memoria con [channels] canales en dos categorías; el 2 y el 5 son
/// favoritos y el 3 tiene tres días de archivo.
Future<void> setUpGuide({int channels = 300}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (_) async => null);
  await getIt.reset();
  guideDb = createTestDatabase();
  getIt.registerSingleton<AppDatabase>(guideDb);
  AppState.currentPlaylist = guidePlaylist;
  await guideDb.insertPlaylist(guidePlaylist);
  await guideDb.insertCategories([
    for (final (id, name) in [('a', 'Nacionales'), ('b', 'Deportes')])
      Category(
        categoryId: id,
        categoryName: name,
        parentId: 0,
        playlistId: guidePlaylist.id,
        type: CategoryType.live,
      ),
  ]);
  await guideDb.batch((b) => b.insertAll(guideDb.liveStreams, [
        for (var i = 1; i <= channels; i++)
          LiveStreamsCompanion.insert(
            streamId: '$i',
            name: 'Canal $i',
            streamIcon: '',
            categoryId: i.isOdd ? 'a' : 'b',
            epgChannelId: 'canal$i.es',
            playlistId: guidePlaylist.id,
            tvArchive: Value(i == 3 ? 1 : 0),
            tvArchiveDuration: Value(i == 3 ? 3 : 0),
          ),
      ]));
  final now = DateTime(2026);
  await guideDb.batch((b) => b.insertAll(guideDb.favorites, [
        for (final i in channels == 0 ? const <int>[] : [2, 5])
          FavoritesCompanion.insert(
            id: 'f$i',
            playlistId: guidePlaylist.id,
            contentType: 0,
            streamId: '$i',
            name: 'Canal $i',
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
      ]));
}

Future<void> tearDownGuide() async {
  await guideDb.close();
  await getIt.reset();
  AppState.currentPlaylist = null;
}
