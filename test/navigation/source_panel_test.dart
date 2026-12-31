import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../integration/seed.dart';
import 'nav_harness.dart';

void main() {
  setUpAll(loadFonts);
  tearDown(tearDownHarness);

  Future<Playlist> seedTwo(WidgetTester tester) async {
    late Playlist p;
    await tester.runAsync(() async {
      p = await seedXtreamHome(harnessDb);
      await harnessDb.insertPlaylist(Playlist(
          id: 'otra',
          name: 'Otra lista',
          type: PlaylistType.m3u,
          createdAt: DateTime(2025)));
    });
    return p;
  }

  testWidgets('TV: la fuente abre el panel; ATRÁS vuelve al raíl; elegir otra '
      'cambia de lista', (tester) async {
    await setUpHarness();
    final p = await seedTwo(tester);
    await pumpAt(tester,
        XtreamCodeHomeScreen(playlist: p, initialIndex: 4), tv960);
    expect(shell(tester).current, AppSection.myList);
    await key(tester, kLeft);
    await key(tester, kUp, times: 8);
    expect(focusedKey(), 'f:rail:source');
    await key(tester, kOk);
    await settle(tester);
    await shot(tester, 'nav_sources.png');
    expect(focusedKey(), 'f:source:${p.id}', reason: 'foco en la activa');
    await androidBack(tester);
    await settle(tester);
    expect(focusedKey(), 'f:rail:source');

    await key(tester, kOk);
    await settle(tester);
    for (var i = 0; i < 4 && focusedKey() != 'f:source:otra'; i++) {
      await key(tester, i < 2 ? kDown : kUp);
    }
    expect(focusedKey(), 'f:source:otra');
    await key(tester, kOk);
    await settle(tester);
    expect(find.byType(M3UHomeScreen), findsOneWidget);
    expect(find.byType(XtreamCodeHomeScreen), findsNothing);
    expect(AppState.currentPlaylist?.id, 'otra');
    expect(shell(tester).current, AppSection.myList,
        reason: 'se abre en la misma sección');
  });

  testWidgets('teléfono: hoja con «Añadir fuente»', (tester) async {
    await setUpHarness(tv: false);
    final p = await seedTwo(tester);
    await pumpAt(tester, XtreamCodeHomeScreen(playlist: p), phone390);
    await tester.tap(find.text('Test Xtream'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Otra lista'), findsOneWidget);
    await tester.tap(find.text('Añadir fuente'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistTypeScreen), findsOneWidget);
  });
}
