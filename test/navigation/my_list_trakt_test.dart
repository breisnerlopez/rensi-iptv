import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

import '../fakes/trakt_harness.dart';
import '../integration/harness.dart';
import '../integration/seed.dart';

/// Lo que «Mi lista» dice de Trakt: si se sincroniza y qué tarjetas están allí.
void main() {
  setUpAll(loadFonts);
  tearDown(() async {
    TraktConfig.debugClientId = null;
    TraktService.instance = null;
    await tearDownHarness();
  });

  for (final tv in [true, false]) {
    testWidgets(tv ? 'TV' : 'teléfono', (tester) async {
      await setUpHarness(tv: tv);
      TraktConfig.debugClientId = 'app';
      late final TraktHarness h;
      await tester.runAsync(() async {
        AppState.currentPlaylist = await seedXtreamHome(harnessDb);
        final list = AppState.currentPlaylist!.id;
        h = TraktHarness(db: harnessDb);
        TraktService.instance = h.service;
        await seedMovie(harnessDb, 'm1', 'Matrix ES', tmdb: 603, playlist: list);
        await seedMovie(harnessDb, 'm2', 'Solo de aquí', playlist: list);
        for (final (id, name) in [('m1', 'Matrix ES'), ('m2', 'Solo de aquí')]) {
          await FavoritesRepository()
              .addFavorite(ContentItem(id, name, '', ContentType.vod));
        }
        h.server
          ..addWish('movie', 603)
          ..addWish('movie', 13);
        await h.connect();
      });
      addTearDown(() => h.service.dispose());
      await pumpScreen(
        tester,
        Scaffold(body: ListRedesign(onOpen: (_) async {})),
        size: tv ? const Size(960, 540) : const Size(390, 844),
      );
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await settle(tester);

      Map<String, String?> badges() => {
            for (final c in tester
                .widgetList<RensiPosterCard>(find.byType(RensiPosterCard)))
              c.title: c.badge,
          };
      expect(find.text('Se sincroniza con tu lista de Trakt'), findsOneWidget);
      expect(badges(), {
        'Matrix ES': 'Trakt',
        'Solo de aquí': null,
        'Forrest Gump': 'Trakt',
      });

      await tester.runAsync(() => h.service
          .updateSettings(() => UserPreferences.setTraktSend(false)));
      await settle(tester);
      expect(find.textContaining('Solo en este aparato.'), findsOneWidget);
      expect(badges()['Forrest Gump'], 'Trakt');

      await tester.runAsync(() => h.service
          .updateSettings(() => UserPreferences.setTraktSyncWatchlist(false)));
      await settle(tester);
      expect(find.byKey(const ValueKey('mi_lista:trakt')), findsNothing);
      expect(badges()['Forrest Gump'], 'Guardado');
      expect(tester.takeException(), isNull);
    });
  }
}
