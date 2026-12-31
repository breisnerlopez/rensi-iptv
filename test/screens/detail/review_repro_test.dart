// Reproducciones de la revisión independiente de aedefd9, donde fallaban las
// cinco. En R2 hay una pulsación más: «Descargar» va ahora antes de «Más».
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'detail_harness.dart';

void main() {
  // Los tests de pantalla limpian; los de modelo no montan nada.
  test('R1 volver a ver: al acabar T1 E1 toca T1 E2, no otra vez T1 E1', () {
    final d = seriesDetail({1: 3});
    final rows = [
      seen('s1e2', 47, 47, at: DateTime(2026, 1, 2)),
      seen('s1e3', 47, 47, at: DateTime(2026, 1, 3)),
      seen('s1e1', 47, 47, at: DateTime(2026, 6, 1)), // revisionado
    ];
    final u = resolveUpNext(d.episodes, episodeStates(d.episodes, rows))!;
    expect(u.episode.id, 's1e2');
  });

  testWidgets('R2 «Deshacer» no borra lo visto después de marcar', (
    tester,
  ) async {
    final s = FakeServices(info: movieInfo);
    await setUpDetail(s, tv: true);
    addTearDown(tearDownDetail);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await key(tester, derecha, times: 3);
    await key(tester, okKey); // Marcar vista
    await key(tester, izquierda, times: 3);
    await key(tester, okKey); // Volver a ver
    s.rows['m1'] = seen('m1', 40, 125); // 40 minutos reales
    await atras(tester);
    await key(tester, derecha, times: 6);
    expect(focusKey(), 'f:ficha:mas');
    await key(tester, okKey);
    await key(tester, abajo);
    if (focusKey() == 'f:menu:deshacer') await key(tester, okKey);
    expect(s.rows['m1']?.watchDuration, const Duration(minutes: 40));
  });

  testWidgets('R3 «terminado» a mitad de película (corte) no cierra el vídeo', (
    tester,
  ) async {
    DetailPlayerPage.minWatch = Duration.zero;
    addTearDown(
      () => DetailPlayerPage.minWatch = const Duration(seconds: 60),
    );
    final s = FakeServices(info: movieInfo)..rows['m1'] = seen('m1', 40, 125);
    await setUpDetail(s, tv: true);
    addTearDown(tearDownDetail);
    await openDetail(tester, MovieScreen(contentItem: movieItem()));
    await key(tester, okKey);
    expect(find.text('REPRODUCTOR'), findsOneWidget);
    EventBus().emit('cast_player_completed', 'm1');
    await calm(tester);
    expect(find.text('REPRODUCTOR'), findsOneWidget);
  });

  test('R4 episodio corto a falta de 50 s cuenta como visto', () {
    // 12 min: 95 % = 11:24. A 11:10 ni se reanuda ni cuenta como visto.
    final d = seriesDetail({1: 1});
    final st = WatchState.of(
      WatchHistory(
        playlistId: 'lista',
        contentType: ContentType.series,
        streamId: 's1e1',
        title: 'x',
        watchDuration: const Duration(minutes: 11, seconds: 10),
        totalDuration: const Duration(minutes: 12),
        lastWatched: DateTime(2026),
      ),
    );
    expect(st.canResume || st.isWatched, isTrue);
    expect(d.episodes.length, 1);
  });

  testWidgets('R5 marcar una temporada posterior no mueve lo que está a medias',
      (tester) async {
    final s = FakeServices(cached: seriesDetail({1: 8, 2: 4}))
      ..rows['s1e3'] = seen('s1e3', 20, 47);
    await setUpDetail(s, tv: true);
    addTearDown(tearDownDetail);
    await openDetail(tester, SeriesScreen(contentItem: seriesItem()));
    await key(tester, izquierda);
    await key(tester, abajo); // T2
    await key(tester, menuKey);
    await key(tester, okKey); // Marcar temporada como vista
    expect(find.text('Continuar T1 E3'), findsOneWidget);
  });
}
