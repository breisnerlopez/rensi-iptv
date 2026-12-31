import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/xtream_code_home_controller.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';

import 'nav_harness.dart';

const _cats = 14;

/// Como la TV: cada fila tarda lo suyo en salir de la base de datos.
class _SlowRepository extends IptvRepository {
  _SlowRepository()
      : super(
            ApiConfig(
                baseUrl: 'http://127.0.0.1:9', username: 'u', password: 'p'),
            'p1');

  Future<void> _wait() => Future<void>.delayed(const Duration(milliseconds: 60));

  @override
  Future<List<VodStream>?> getMovies(
      {String? categoryId, bool forceRefresh = false, int? top}) async {
    await _wait();
    return super.getMovies(categoryId: categoryId, top: top);
  }

  @override
  Future<List<SeriesStream>?> getSeries(
      {String? categoryId, bool forceRefresh = false, int? top}) async {
    await _wait();
    return super.getSeries(categoryId: categoryId, top: top);
  }
}

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    await UserPreferences.setSetupCardDismissed(true);
  });
  tearDown(tearDownHarness);

  Future<void> tick(WidgetTester tester, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<XtreamCodeHomeController> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      await harnessDb.insertPlaylist(fakePlaylist);
      await harnessDb.insertCategories([
        for (final type in [CategoryType.vod, CategoryType.series])
          for (var i = 0; i < _cats; i++)
            Category(
                categoryId: '${type.value}$i',
                parentId: 0,
                playlistId: 'p1',
                type: type,
                categoryName: 'Grupo $i'),
      ]);
      await harnessDb.insertVodStreams([
        for (var i = 0; i < _cats; i++)
          VodStream(
              streamId: 'm$i',
              name: 'Peli $i',
              streamIcon: '',
              categoryId: 'vod$i',
              rating: '5',
              rating5based: 2,
              containerExtension: 'mp4',
              playlistId: 'p1',
              createdAt: DateTime(2026)),
      ]);
      await harnessDb.insertSeriesStreams([
        for (var i = 0; i < _cats; i++)
          SeriesStream(
              seriesId: 's$i',
              name: 'Serie $i',
              cover: '',
              categoryId: 'series$i',
              playlistId: 'p1',
              lastModified: '${1700000000 + i}'),
      ]);
    });
    AppState.currentPlaylist = fakePlaylist;
    AppState.xtreamCodeRepository = _SlowRepository();
    final c = XtreamCodeHomeController(false, autoLoad: false);
    addTearDown(c.dispose);
    await pumpAt(
        tester,
        HomeShell(
          playlist: fakePlaylist,
          sections: AppSection.values,
          onSearch: () {},
          onDownloads: () {},
          pageBuilder: (_, s) => s != AppSection.home
              ? const SizedBox()
              : ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => RedesignHome(
                    movieCategories: c.movieCategories,
                    seriesCategories: c.seriesCategories,
                    loading: c.isPending || c.isFilling,
                    failed: c.hasFailed,
                    onOpen: (_) {},
                    onPlay: (_) {},
                    onResume: (_) {},
                    onRemove: (_) {},
                  ),
                ),
        ),
        tv960);
    return c;
  }

  for (final (name, order, keys) in [
    ('en la segunda fila', null, [kDown]),
    ('en la última que haya', null, List.filled(8, kDown)),
    ('en el raíl', null, [kLeft]),
    (
      'con las categorías por delante de lo reciente',
      [
        HomeBlock.categories,
        for (final b in HomeBlock.values)
          if (b != HomeBlock.categories) b,
      ],
      List.filled(8, kDown)
    ),
  ]) {
    testWidgets('las filas que llegan no mueven el foco: $name',
        (tester) async {
      if (order != null) await HomeLayout(order: order).save();
      final c = await open(tester);
      var done = false;
      await tester.runAsync(() async {
        unawaited(c.debugReloadCategories().then((_) => done = true));
      });
      for (var i = 0; i < 200 && focusedKey()?.startsWith('f:home:') != true; i++) {
        await tick(tester);
      }
      for (final k in keys) {
        await key(tester, k);
      }
      await tick(tester, 3);
      expect(done, isFalse, reason: 'aún faltan filas');
      final held = focusedKey();
      expect(held, isNotNull);
      expect(held, isNot('f:home:customize'));
      double top() => tester.getTopLeft(find.byKey(ValueKey(held!)).first).dy;
      final y = top();
      final rows = c.movieCategories.length + c.seriesCategories.length;
      for (var i = 0; i < 400 && !done; i++) {
        await tick(tester);
        expect(focusedKey(), held, reason: 'cuadro $i');
        expect(top(), y, reason: 'cuadro $i');
      }
      await tick(tester, 12);
      expect(done, isTrue);
      expect(c.movieCategories.length + c.seriesCategories.length,
          greaterThan(rows));
      expect(focusedKey(), held);
      expect(top(), y);

      // Con todo leído, el final está donde siempre.
      if (keys.first == kDown) {
        for (var i = 0; i < 60 && focusedKey() != 'f:home:customize'; i++) {
          await key(tester, kDown);
        }
        expect(focusedKey(), 'f:home:customize');
      }
      await tester.pumpWidget(const SizedBox());
      await tick(tester, 10);
      await tester.pump(const Duration(seconds: 11));
    });
  }
}
