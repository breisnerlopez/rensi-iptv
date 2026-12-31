import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/m3u_home_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/m3u_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the categories hidden in an M3U playlist are not on its home',
      () async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    final db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    AppState.currentPlaylist = Playlist(
      id: 'p',
      name: 'M3U',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    AppState.m3uRepository = M3uRepository();
    await db.insertCategories([
      for (final type in CategoryType.values)
        for (final name in ['shown', 'hidden'])
          Category(
            categoryId: '$name-${type.name}',
            categoryName: name,
            parentId: 0,
            playlistId: 'p',
            type: type,
          ),
    ]);
    await UserPreferences.setHiddenCategories(
      [for (final type in CategoryType.values) 'hidden-${type.name}'],
    );

    final home = M3UHomeController();
    for (var i = 0; i < 100 && (home.seriesCategories!.isEmpty); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final list in [
      home.liveCategories,
      home.vodCategories,
      home.seriesCategories,
    ]) {
      expect(list!.map((c) => c.category.categoryName), ['shown']);
    }
    home.dispose();
    AppState.currentPlaylist = null;
    AppState.m3uRepository = null;
    await getIt.reset();
    await db.close();
  });
}
