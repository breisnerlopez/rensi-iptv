// Ajustes de grabar en la TV, con el mando: «Grabaciones», la carpeta y la
// duración máxima.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/dvr_service.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'settings_harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() {
    DvrService.relayOffered = null;
    return tearDownHarness();
  });

  testWidgets('duración máxima: de fábrica 3 h; con el mando se elige «Sin '
      'límite» y queda guardado', (t) async {
    DvrService.relayOffered = true;
    await seedSource(t);
    await pumpTv(t, const SettingsScreen());
    await enterSection(t, 'Reproducción');
    await downTo(t, 'Grabaciones');
    await downTo(t, 'Carpeta de grabaciones');
    await downTo(t, 'Duración máxima al grabar');
    expect(find.text('3 h'), findsOneWidget);
    await ok(t);
    await settle(t);
    for (final option in ['1 h', '2 h', '4 h', 'Sin límite']) {
      expect(find.text(option), findsOneWidget);
    }
    // El foco está en la elegida (3 h): dos abajo es «Sin límite».
    await down(t, times: 2);
    await ok(t);
    await letDataIn(t);
    expect(find.text('Sin límite'), findsOneWidget);
    late int saved;
    await t.runAsync(() async => saved = await recordingMaxMinutes.read());
    expect(saved, 0);
  });

  testWidgets('sin nada que sepa grabar no se enseña ninguno de los tres',
      (t) async {
    DvrService.relayOffered = false;
    DvrService.canMuxOverride = false;
    addTearDown(() => DvrService.canMuxOverride = null);
    await seedSource(t);
    await pumpTv(t, const SettingsScreen());
    await enterSection(t, 'Reproducción');
    for (final title in [
      'Grabaciones',
      'Carpeta de grabaciones',
      'Duración máxima al grabar',
    ]) {
      expect(find.text(title), findsNothing);
    }
  });

  test('un valor que no es de la lista (una copia vieja o tocada) no vale: '
      'el de fábrica', () async {
    SharedPreferences.setMockInitialValues({'rec_max_minutes': 77});
    expect(await recordingMaxMinutes.read(), 180);
    SharedPreferences.setMockInitialValues({'rec_max_minutes': 0});
    expect(await recordingMaxMinutes.read(), 0);
  });
}
