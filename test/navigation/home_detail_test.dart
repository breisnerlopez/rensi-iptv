import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/all_category_sentinel.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';

import 'nav_harness.dart';

const _full = {
  'info': {
    'plot': ' Un faro. ',
    'backdrop_path': <String>[],
  },
};
const _empty = {'info': <String, dynamic>{}};

class _Panel extends IptvRepository {
  _Panel(this.answer)
      : super(ApiConfig(baseUrl: 'http://h', username: 'u', password: 'p'),
            fakePlaylist.id);

  /// null = no contesta.
  Map<String, dynamic>? answer;
  final asked = <String>[];
  Completer<void>? gate;
  int _now = 0, most = 0;

  @override
  Future<Map<String, dynamic>?> getVodInfo(String vodId) async {
    asked.add(vodId);
    most = math.max(most, ++_now);
    await gate?.future;
    _now--;
    return answer;
  }
}

void main() {
  setUp(() async {
    await setUpHarness();
    MovieDetail.forget();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(() async {
    AppState.xtreamCodeRepository = null;
    await tearDownHarness();
  });

  ContentItem movie(String id) => ContentItem(
      id, 'Peli $id', '', ContentType.vod,
      vodStream: VodStream(
          streamId: id,
          name: 'Peli $id',
          streamIcon: '',
          categoryId: 'c',
          rating: '7',
          rating5based: 3.5,
          containerExtension: 'mp4',
          playlistId: fakePlaylist.id,
          createdAt: DateTime(2026)));

  Future<void> pumpHome(WidgetTester t) async {
    await pumpAt(
        t,
        RedesignHome(
          movieCategories: [
            CategoryViewModel(
              category: Category(
                  categoryId: 'c',
                  categoryName: 'Acción',
                  parentId: 0,
                  playlistId: fakePlaylist.id,
                  type: CategoryType.vod),
              contentItems: [for (var i = 0; i < 8; i++) movie('$i')],
            ),
          ],
          seriesCategories: const [],
          onOpen: (_) {},
          onPlay: (_) {},
          onResume: (_) {},
          onRemove: (_) {},
        ),
        tv960);
    await t.pump();
  }

  const still = Duration(milliseconds: 1300);

  for (final (name, answer) in [
    ('con ficha', _full),
    ('sin datos', _empty),
    ('con el panel caído', null),
  ]) {
    testWidgets('cuatro idas y vueltas, $name: una petición por título',
        (t) async {
      final panel = _Panel(answer);
      AppState.xtreamCodeRepository = panel;
      await pumpHome(t);
      await t.pump(still);
      for (var i = 0; i < 4; i++) {
        await key(t, kRight);
        await t.pump(still);
        await key(t, kLeft);
        await t.pump(still);
      }
      expect(panel.asked, ['0', '1']);
      expect(find.text('Un faro.'), name == 'con ficha' ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('andar por el carril no pide nada; pararse un segundo, sí',
      (t) async {
    final panel = _Panel(_empty);
    AppState.xtreamCodeRepository = panel;
    await pumpHome(t);
    for (var i = 0; i < 5; i++) {
      await key(t, kRight);
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(panel.asked, isEmpty);
    await t.pump(still);
    expect(panel.asked, ['5']);
  });

  testWidgets('una petición a la vez, y la que ya no interesa no sale',
      (t) async {
    final panel = _Panel(_full)..gate = Completer<void>();
    AppState.xtreamCodeRepository = panel;
    await pumpHome(t);
    await t.pump(still);
    for (var i = 0; i < 3; i++) {
      await key(t, kRight);
      await t.pump(still);
    }
    expect(panel.asked, ['0']);
    panel.gate!.complete();
    await t.pump();
    await t.pump();
    expect(panel.asked, ['0', '3']);
    expect(panel.most, 1);
  });

  test('los fallos se espacian y lo vacío caduca', () async {
    final panel = _Panel(null);
    AppState.xtreamCodeRepository = panel;
    var now = DateTime(2026);
    Future<void> ask(String id) => withClock(Clock(() => now),
        () => MovieDetail.fromPanel(HomeSpotlight.item(movie(id)), () => true));
    await ask('1');
    await ask('2');
    await ask('3');
    expect(panel.asked, ['1', '2'], reason: 'dos fallos seguidos: pausa');
    now = now.add(const Duration(seconds: 31));
    panel.answer = _empty;
    await ask('3');
    await ask('1');
    expect(panel.asked, ['1', '2', '3']);
    now = now.add(MovieDetail.failedFor);
    await ask('1');
    await ask('3');
    expect(panel.asked, ['1', '2', '3', '1']);
    now = now.add(MovieDetail.emptyFor);
    await ask('3');
    expect(panel.asked.last, '3');
  });

  test('«Todas las películas» no repite «Añadido recientemente»', () {
    CategoryViewModel cat(String id, CategoryType type) => CategoryViewModel(
        category: Category(
            categoryId: id,
            categoryName: id,
            parentId: 0,
            playlistId: 'p',
            type: type),
        contentItems: const []);
    final movies = cat(kAllCategoryId, CategoryType.vod);
    final series = cat(kAllCategoryId, CategoryType.series);
    final other = cat('accion', CategoryType.vod);
    final all = [movies, series, other];
    final recent = [ContentItem('1', 'Una', '', ContentType.vod)];

    final rows = HomeCategoryRows.of(all, const HomeLayout(),
        movies: recent, series: const []);
    expect(rows.shown, [series, other]);
    expect(rows.allMovies, movies);
    expect(rows.allSeries, isNull);

    final hidden = HomeCategoryRows.of(
        all, const HomeLayout(hidden: {HomeBlock.recentMovies}),
        movies: recent, series: const []);
    expect(hidden.shown, all, reason: 'sin la otra fila no se repite nada');
  });
}
