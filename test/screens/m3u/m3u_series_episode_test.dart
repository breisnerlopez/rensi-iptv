// Regresión: en la ficha de una serie M3U, cualquier episodio abría el primero.
// La cola va por dirección y el episodio elegido llegaba con el id de su
// elemento: el reproductor no lo encontraba y empezaba por el principio.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide Playlist;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/m3u_repository.dart';
import 'package:rensi_iptv/screens/m3u/series/m3u_series_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../integration/harness.dart';
import '../../integration/player_e2e_support.dart';

String _url(int n) => 'http://127.0.0.1:1/$n.mkv';

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness(tv: false));
  tearDown(() async {
    AppState.m3uRepository = null;
    await tearDownHarness();
  });

  testWidgets('elegir el tercer episodio reproduce el tercero', (tester) async {
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    AppState.currentPlaylist = Playlist(
      id: 'm3u',
      name: 'M3U',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    AppState.m3uRepository = M3uRepository();
    await tester.runAsync(() async {
      await harnessDb.insertM3uItems([
        for (var n = 1; n <= 4; n++)
          M3uItem(
            id: 'elemento-$n',
            playlistId: 'm3u',
            url: _url(n),
            contentType: ContentType.series,
            name: 'La costa S01E0$n',
          ),
      ]);
      await harnessDb.insertM3uEpisodes([
        for (var n = 1; n <= 4; n++)
          M3uEpisodesCompanion.insert(
            playlistId: 'm3u',
            seriesId: 'serie1',
            seasonNumber: 1,
            episodeNumber: n,
            name: 'La costa S01E0$n',
            url: _url(n),
          ),
      ]);
    });

    await pumpScreen(
      tester,
      M3uSeriesScreen(
        contentItem: ContentItem('serie1', 'La costa', '', ContentType.series),
      ),
      size: const Size(800, 1600),
      locale: const Locale('es'),
    );
    final season = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(InkWell),
    );
    await pumpUntil(tester, () => season.evaluate().isNotEmpty);
    await tester.tap(season.first);
    await pumpUntil(
      tester,
      () => find.text('La costa S01E03').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('La costa S01E03'));
    await pumpUntil(
      tester,
      () => find.byType(PlayerWidget).evaluate().isNotEmpty,
    );
    final audio = GetIt.instance<MyAudioHandler>();
    await pumpUntil(tester, () => audio.queue.value.length == 4);
    await pumpReal(tester, cycles: 4);

    // El elemento que la cola del reproductor tiene en marcha.
    expect(audio.mediaItem.value?.title, 'La costa S01E03');
    expect(audio.queue.value.map((m) => '${m.id} ${m.extras}').join(),
        isNot(contains('127.0.0.1')),
        reason: 'la dirección no se publica en la sesión multimedia');

    // Al salir del reproductor se vuelve a la ficha, no al catálogo. En
    // táctil el primer ATRÁS solo avisa.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.binding.handlePopRoute();
    await pumpUntil(tester, () => find.byType(PlayerWidget).evaluate().isEmpty);
    expect(find.byType(M3uSeriesScreen), findsOneWidget);
    await disposePlayerCleanly(tester);
  });
}
