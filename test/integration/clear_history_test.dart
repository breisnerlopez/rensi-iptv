import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import 'harness.dart';
import 'seed.dart';

// "Limpiar todo el historial" en Ajustes es la ÚNICA forma que le queda al
// usuario de sacar su historial de visionado de la base de datos: la poda se
// llevó la pantalla de historial, que era el único llamador de clearAllHistory.
// En un aparato compartido —un televisor lo es por definición— eso la convierte
// en una superficie de privacidad, y no tenía ni un test: `grep -rl
// "clearAllHistory" test/` no devolvía nada.
//
// Confirmar un borrado que no ocurre es el peor resultado posible aquí, así que
// el guard afirma las dos mitades: que las filas se van, y que lo que se anuncia
// en pantalla es lo que de verdad pasó.
Future<void> _writeHistory(String playlistId, String streamId) =>
    WatchHistoryService().saveWatchHistory(WatchHistory(
      playlistId: playlistId,
      contentType: ContentType.vod,
      streamId: streamId,
      title: 'Título $streamId',
      imagePath: '',
      lastWatched: DateTime(2026, 7, 1),
      watchDuration: const Duration(minutes: 30),
      totalDuration: const Duration(minutes: 120),
    ));

Future<int> _rowCount() async =>
    (await harnessDb.select(harnessDb.watchHistories).get()).length;

void main() {
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('Ajustes: confirmar "limpiar todo" vacía el historial y lo dice',
      (tester) async {
    await tester.runAsync(() async {
      final p = await seedXtreamHome(harnessDb);
      AppState.currentPlaylist = p;
      await _writeHistory(p.id, 'vod_1_movie_0');
      await _writeHistory(p.id, 'vod_1_movie_1');
      // Otra lista: "limpiar todo" es global a propósito, así que esta fila
      // también debe irse. Está aquí para que el alcance quede fijado por un
      // test en vez de por una suposición.
      await _writeHistory('otra-lista', 'vod_9_movie_9');
    });
    expect(await _rowCount(), 3,
        reason: 'precondición: tiene que haber algo que borrar');

    await _openClear(tester);
    await tester.tap(find.widgetWithText(RensiButton, 'Borrar'));
    // Sin `settle`: el aviso caduca y hay que verlo antes.
    final notice = find.text('Historial de reproducción borrado');
    for (var i = 0; i < 40 && notice.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(await _rowCount(), 0,
        reason: 'confirmar el borrado debe vaciar watch_histories');
    expect(notice, findsOneWidget,
        reason: 'el usuario tiene que ver confirmado lo que realmente pasó, no '
            'el título de la propia acción');
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('Ajustes: cancelar no borra nada', (tester) async {
    await tester.runAsync(() async {
      final p = await seedXtreamHome(harnessDb);
      AppState.currentPlaylist = p;
      await _writeHistory(p.id, 'vod_1_movie_0');
    });

    await _openClear(tester);
    await tester.tap(find.widgetWithText(RensiButton, 'Cancelar'));
    await _letDataIn(tester);

    expect(await _rowCount(), 1,
        reason: 'un diálogo cancelado no puede borrar datos');
  });
}

/// Ajustes → Avanzado → «Limpiar todo el historial».
Future<void> _openClear(WidgetTester tester) async {
  await pumpScreen(
      tester, const SettingsScreen(initial: SettingsCategory.advanced));
  await _letDataIn(tester);
  final row = find.text('Limpiar todo el historial');
  await tester.ensureVisible(row);
  await settle(tester);
  await tester.tap(row);
  await settle(tester);
}

Future<void> _letDataIn(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settle(tester);
}
