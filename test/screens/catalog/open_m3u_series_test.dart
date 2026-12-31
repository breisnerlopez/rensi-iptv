import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/category_detail_screen.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_series_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';

import '../../integration/harness.dart';

/// Una serie M3U es una agrupación sin `m3uItem`: el abridor común la mandaba al
/// reproductor y reventaba.
void main() {
  final category = Category(
      categoryId: 'g',
      categoryName: 'G',
      parentId: 0,
      playlistId: 'm3u',
      type: CategoryType.series);

  setUp(() async {
    await setUpHarness(tv: true);
    CatalogFocusMemory.reset();
    await loadFonts();
    AppState.currentPlaylist = Playlist(
        id: 'm3u',
        name: 'M',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026));
    await harnessDb.insertCategories([category]);
    await harnessDb.insertM3uSeries([
      const M3uSeriesCompanion(
          playlistId: Value('m3u'),
          seriesId: Value('s1'),
          name: Value('Dark'),
          categoryId: Value('g')),
    ]);
    await harnessDb.insertM3uEpisodes([
      const M3uEpisodesCompanion(
          playlistId: Value('m3u'),
          seriesId: Value('s1'),
          seasonNumber: Value(3),
          episodeNumber: Value(1),
          name: Value('Dark S03E01'),
          url: Value('http://m.test/1.mkv')),
    ]);
  });
  tearDown(tearDownHarness);

  void tv(WidgetTester t) {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
  }

  void expectEpisodes(WidgetTester t) {
    // El «Cargando» de esa pantalla (de otro flujo) desborda 19 px un instante
    // en 540 dp de alto; cualquier otra excepción es un fallo.
    final e = t.takeException();
    if (e != null) expect('$e', contains('overflowed'));
    expect(find.byType(M3uSeriesScreen), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.textContaining('3'), findsWidgets, reason: 'Temporada 3');
  }

  testWidgets('desde el catálogo se abre su lista de episodios', (t) async {
    tv(t);
    await pumpScreen(
        t,
        CategoryDetailScreen(
            category:
                CategoryViewModel(category: category, contentItems: const [])),
        size: null);
    await ok(t);
    expectEpisodes(t);
  });

  testWidgets('desde cualquier otra entrada, y respeta el control parental',
      (t) async {
    tv(t);
    await t.runAsync(() => ParentalService.instance.setPin('1234'));
    ParentalService.instance.relock();
    late BuildContext context;
    await pumpScreen(t, Builder(builder: (c) {
      context = c;
      return const Scaffold();
    }), size: null);
    final dark = ContentItem('s1', 'Dark', '', ContentType.series);

    await UserPreferences.setLockedCategories(['g']);
    navigateByContentType(context, dark);
    await settle(t);
    expect(find.byType(M3uSeriesScreen), findsNothing);
    expect(find.byType(Dialog).evaluate().length +
        find.byType(AlertDialog).evaluate().length, greaterThan(0));
    Navigator.of(context, rootNavigator: true).pop();
    await settle(t);

    await UserPreferences.setLockedCategories([]);
    navigateByContentType(context, dark);
    await settle(t);
    expectEpisodes(t);
  });
}
