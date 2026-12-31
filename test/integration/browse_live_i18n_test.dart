import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';

import 'harness.dart';
import 'seed.dart';

// Una revisión en dispositivos reales (alemán y árabe) encontró rótulos de
// filtro fijos en español. Los grupos automáticos y el raíl se traducen; los
// nombres de categoría son datos del proveedor y se quedan como están.
void main() {
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('raíl y grupos de TV en vivo en alemán', (tester) async {
    late Playlist p;
    await tester.runAsync(() async => p = await seedXtreamHome(harnessDb));
    await pumpScreen(tester, XtreamCodeHomeScreen(playlist: p, initialIndex: 3),
        size: const Size(960, 540), locale: const Locale('de'));
    await settle(tester);

    expect(find.byType(LiveRedesign), findsOneWidget);
    expect(find.text('Alle Sender'), findsOneWidget);
    expect(find.text('Favoriten'), findsOneWidget);
    expect(find.text('Deportes'), findsOneWidget, reason: 'dato del proveedor');
    await left(tester, times: 2);
    for (final label in ['Filme', 'Serien', 'Live-TV']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Películas'), findsNothing);
    expect(find.text('Todos los canales'), findsNothing);
  });
}
