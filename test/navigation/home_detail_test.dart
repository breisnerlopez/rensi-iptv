import 'package:flutter/material.dart';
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
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';

import 'nav_harness.dart';

class _Panel extends IptvRepository {
  _Panel()
      : super(ApiConfig(baseUrl: 'http://h', username: 'u', password: 'p'),
            fakePlaylist.id);
  final asked = <String>[];
  bool down = false;

  @override
  Future<Map<String, dynamic>?> getVodInfo(String vodId) async {
    asked.add(vodId);
    return down
        ? null
        : {
            'info': {
              'plot': ' Un faro. ',
              'backdrop_path': ['http://h/fondo.jpg'],
            },
          };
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

  test('sin TMDb, sinopsis y fondo de una película salen del panel, una vez',
      () async {
    final panel = _Panel()..down = true;
    AppState.xtreamCodeRepository = panel;
    final spot = HomeSpotlight.item(ContentItem(
        '7', 'El faro (1981)', '', ContentType.vod,
        vodStream: VodStream(
            streamId: '7',
            name: 'El faro (1981)',
            streamIcon: '',
            categoryId: 'c',
            rating: '7',
            rating5based: 3.5,
            containerExtension: 'mp4',
            playlistId: fakePlaylist.id,
            createdAt: DateTime(2026))));
    const es = Locale('es');
    expect(await MovieDetail.of(spot, es), isNull);
    panel.down = false;
    final d = await MovieDetail.of(spot, es);
    expect(d?.synopsis, 'Un faro.');
    expect(d?.backdrop, 'http://h/fondo.jpg');
    await MovieDetail.of(spot, es);
    expect(panel.asked, ['7', '7'],
        reason: 'el fallo se reintenta; lo sabido, no');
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
