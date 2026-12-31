import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/settings/opensubtitles_key_card.dart';
import 'package:rensi_iptv/services/subtitles/opensubtitles_credentials.dart';

import '../../integration/harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('guarda la clave sin volver a enseñarla, y la quita',
      (tester) async {
    await pumpScreen(tester,
        const Scaffold(body: SingleChildScrollView(child: OpenSubtitlesKeyCard())),
        size: null);
    expect(find.text('Quitar la clave'), findsNothing);
    final field = find.byKey(const ValueKey('opensubtitles_key_field'));
    await tester.tap(field); // en TV, el campo se edita tras OK
    await settle(tester);
    await tester.enterText(field, '  clave-de-prueba ');
    await tester.tap(find.byType(FilledButton));
    await settle(tester);
    expect(await OpenSubtitlesCredentials.stored(), 'clave-de-prueba');
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    expect(find.text('Clave guardada'), findsWidgets);

    await tester.tap(find.text('Quitar la clave'));
    await settle(tester);
    expect(await OpenSubtitlesCredentials.stored(), isNull);
    expect(find.text('Quitar la clave'), findsNothing);
  });
}
