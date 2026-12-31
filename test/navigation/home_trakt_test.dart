import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../fakes/trakt_harness.dart';
import '../integration/seed.dart';
import 'nav_harness.dart';

/// Las acciones nuevas del Inicio y de Mi lista ↔ Trakt: una vez con el envío
/// encendido, ninguna con él apagado.
void main() {
  late TraktHarness h;
  late Playlist p;

  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    TraktConfig.debugClientId = 'app';
    await UserPreferences.setSetupCardDismissed(true);
  });
  tearDown(() async {
    TraktConfig.debugClientId = null;
    TraktService.instance = null;
    await tearDownHarness();
  });

  Future<void> still(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  /// Matrix a medias y en Mi lista, con la cuenta vinculada.
  Future<List<String> Function()> start(WidgetTester t,
      {required bool send}) async {
    await t.runAsync(() async {
      p = AppState.currentPlaylist = await seedXtreamHome(harnessDb);
      h = TraktHarness(db: harnessDb);
      h.clock.value = DateTime.now().subtract(const Duration(minutes: 5));
      TraktService.instance = h.service;
      await seedMovie(harnessDb, 'm1', 'Matrix ES', tmdb: 603, playlist: p.id);
      h.server.addWish('movie', 603);
      await h.connect();
      await h.service.updateSettings(() => UserPreferences.setTraktSend(send));
      h.clock.value = DateTime.now();
      await h.service.start(delay: const Duration(hours: 1));
      await FavoritesRepository()
          .addFavorite(ContentItem('m1', 'Matrix ES', '', ContentType.vod));
      await WatchHistoryService().saveWatchHistory(historyRow(
          'm1', 0.4, DateTime.now(), playlist: p.id, title: 'Matrix ES'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    addTearDown(() => h.service.dispose());
    final from = h.server.log.length;
    return () => [
          for (final l in h.server.log.skip(from))
            if (l.startsWith('POST') && !l.contains('/oauth/')) l,
        ];
  }

  for (final send in [true, false]) {
    final how = send ? 'envío encendido' : 'envío apagado: 0 escrituras';

    testWidgets('«Marcar como visto» de Seguir viendo · $how', (t) async {
      final writes = await start(t, send: send);
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
      await still(t);
      expect(focusedKey(), 'f:home:continue:m1');
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await still(t);
      for (var i = 0; i < 5 && focusedLabel() != 'Marcar como visto'; i++) {
        await key(t, kDown);
      }
      await key(t, kOk);
      await still(t);
      final row = (await t.runAsync(
          () => WatchHistoryService().getWatchHistory(p.id, 'm1')))!;
      expect(row.isFinished, isTrue);
      expect([for (final x in h.server.plays) x.key], send ? ['m:603'] : []);
      // Y la sincronización siguiente ni lo repite ni lo manda.
      await t.runAsync(h.service.syncNow);
      expect([for (final x in h.server.plays) x.key], send ? ['m:603'] : []);
      final history = writes().where((l) => l.contains('/sync/history'));
      expect(history, hasLength(send ? 1 : 0), reason: '${writes()}');
      if (!send) expect(writes(), isEmpty);
      await t.pumpWidget(const SizedBox());
      await still(t);
      await t.pump(const Duration(seconds: 11));
    });

    testWidgets('«Vaciar esta lista» · $how', (t) async {
      final writes = await start(t, send: send);
      await pumpAt(
          t, Scaffold(body: ListRedesign(onOpen: (_) async {})), tv960);
      await still(t);
      final chip = find.byKey(const ValueKey('f:list:chip:clear'));
      await t.ensureVisible(chip);
      await t.tap(chip);
      await still(t);
      await t.tap(find.text('Eliminar'));
      await still(t);
      await t.runAsync(h.service.syncNow);
      await still(t);
      expect(
          await t.runAsync(
              () => FavoritesRepository().getAllFavoritesAcrossPlaylists()),
          isEmpty,
          reason: 'ni vuelve al sincronizar');
      expect(h.server.watchlist, send ? isEmpty : [('movie', 603)]);
      final removed = writes().where((l) => l.contains('/sync/watchlist/remove'));
      expect(removed, hasLength(send ? 1 : 0), reason: '${writes()}');
      if (!send) expect(writes(), isEmpty);
      await t.pumpWidget(const SizedBox());
      await still(t);
      await t.pump(const Duration(seconds: 11));
    });
  }
}
