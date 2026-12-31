import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';

import 'nav_harness.dart';

/// Las filas de descubrimiento dentro del Inicio de verdad.
void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    final db = getIt<AppDatabase>();
    await db.insertPlaylist(fakePlaylist);
    AppState.currentPlaylist = fakePlaylist;
    for (final s in ['a', 'b']) {
      await db.insertSeriesStreams([
        SeriesStream(
            playlistId: 'p1', seriesId: s, name: 'Serie $s', categoryId: 'c'),
      ]);
      for (var n = 1; n <= 4; n++) {
        await db.insertEpisode(EpisodesCompanion.insert(
            seriesId: s,
            episodeId: '$s$n',
            episodeNum: n,
            title: 'Episodio $n',
            season: 1,
            playlistId: 'p1'));
      }
      await db.into(db.watchHistories).insert(WatchHistory(
            playlistId: 'p1',
            contentType: ContentType.series,
            streamId: '${s}3',
            seriesId: s,
            watchDuration: const Duration(minutes: 48),
            totalDuration: const Duration(minutes: 50),
            lastWatched: DateTime.now(),
            title: 'Episodio 3',
          ).toDriftCompanion());
    }
  });
  tearDown(tearDownHarness);

  Widget home() => HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => s != AppSection.home
            ? const SizedBox()
            : RedesignHome(
                movieCategories: const [],
                seriesCategories: const [],
                onOpen: (_) {},
                onPlay: (_) {},
                onResume: (_) {},
                onRemove: (_) {},
              ),
      );

  /// Mi lista y lo reciente leen la base con trabajo de verdad de por medio: sin
  /// dejarlo acabar, la base no se cierra.
  Future<void> finish(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('TV: tras T1 E3 al 96 %, la fila propone T1 E4', (t) async {
    await t.runAsync(() => DiscoveryService.instance.refresh());
    await pumpAt(t, home(), tv960);
    expect(find.text('Siguiente por ver'), findsOneWidget);
    expect(find.textContaining('Siguiente · T1 E4'), findsWidgets);
    final first = focusedKey();
    expect(first, startsWith('f:home:up_next:'));
    await key(t, kRight);
    expect(focusedKey(), startsWith('f:home:up_next:'));
    expect(focusedKey(), isNot(first));
    expect(t.takeException(), isNull);
    await finish(t);
  });

  testWidgets('teléfono: la misma fila', (t) async {
    await t.runAsync(() => DiscoveryService.instance.refresh());
    await pumpAt(t, home(), phone390);
    expect(find.text('Siguiente por ver'), findsOneWidget);
    expect(find.text('Siguiente · T1 E4'), findsWidgets);
    expect(t.takeException(), isNull);
    await finish(t);
  });
}
