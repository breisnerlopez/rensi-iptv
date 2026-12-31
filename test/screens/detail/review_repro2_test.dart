// Segunda pasada del revisor (3552e60). Copiar a test/screens/detail/.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'detail_harness.dart';

void main() {
  tearDown(tearDownDetail);
  Future<void> openKeyboard(WidgetTester tester) async {
    final s = FakeServices(info: movieInfo, tmdbResult: movieTmdb)
      ..matches = const [
        TmdbSearchResult(id: 21, mediaType: TmdbMediaType.movie, title: 'El faro', releaseDate: '2019-10-18', voteAverage: 7),
      ];
    await setUpDetail(s, tv: true);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    for (var i = 0; i < 9 && focusKey() != 'f:ficha:mas'; i++) {
      await key(tester, derecha);
    }
    await key(tester, okKey);
    for (var i = 0; i < 9 && focusKey() != 'f:menu:coincidencia'; i++) {
      await key(tester, abajo);
    }
    await key(tester, okKey);
    await key(tester, arriba);
    await key(tester, okKey);
    expect(focusedLabel(), 'A');
  }

  testWidgets('S1 el teclado llega a «Buscar» solo con la cruceta', (tester) async {
    await openKeyboard(tester);
    for (var i = 0; i < 9 && focusKey() != 'f:coincidencia:ir'; i++) {
      await key(tester, abajo);
    }
    expect(focusKey(), 'f:coincidencia:ir');
    expectFocusVisible();
    await key(tester, okKey);
    expect(focusKey(), 'f:coincidencia:21');
  });

  testWidgets('S2 ATRÁS en el teclado vuelve a los candidatos', (tester) async {
    await openKeyboard(tester);
    await atras(tester);
    expect(focusKey(), 'f:coincidencia:buscar');
  });

  testWidgets('S3 saltar al final y acabar no es un corte', (tester) async {
    DetailPlayerPage.minWatch = Duration.zero;
    addTearDown(() => DetailPlayerPage.minWatch = const Duration(seconds: 60));
    // Historial de hace <20 s (minuto 100 de 125); el vídeo ya está en el final.
    final s = FakeServices(info: movieInfo)..rows['m1'] = seen('m1', 100, 125);
    await setUpDetail(s, tv: true);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await key(tester, okKey);
    s.beats.add((playing: true, position: const Duration(minutes: 125), duration: const Duration(minutes: 125)));
    EventBus().emit('cast_player_completed', 'm1');
    await calm(tester);
    expect(find.text('Se cortó la reproducción'), findsNothing);
  });

  testWidgets('S4 continuar T2 E5: una pulsación', (tester) async {
    final s = FakeServices(cached: seriesDetail({1: 6, 2: 6}))
      ..rows['s2e5'] = seen('s2e5', 20, 47);
    await setUpDetail(s, tv: true);
    await openDetail(tester, SeriesScreen(contentItem: seriesItem()));
    expect(focusKey(), 'f:ficha:episodio:s2e5');
    await key(tester, okKey);
    expect(s.played.single.item.id, 's2e5');
  });
}
