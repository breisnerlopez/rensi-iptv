// Ajustes de grabar en la TV, con el mando: «Grabaciones», la carpeta y la
// duración máxima.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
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

  testWidgets('guardar lo ya visto: de fábrica «No»; con el mando se eligen '
      '15 min, queda guardado y se le dice al relevo en el momento',
      (t) async {
    DvrService.relayOffered = true;
    DvrService.canMuxOverride = false;
    final dvr = DvrService.instance;
    final asked = <Duration>[];
    final real = dvr.relayKeepBack;
    dvr.debugForgetKeepBack();
    dvr
      ..keepBackDirectory = (() async => Directory.systemTemp)
      ..relayKeepBack = (w,
          {required directory, required maxBytes, required reserveBytes}) {
        asked.add(w);
      };
    addTearDown(() {
      DvrService.canMuxOverride = null;
      dvr.debugForgetKeepBack();
      dvr
        ..keepBackDirectory = null
        ..relayKeepBack = real;
    });
    await seedSource(t);
    await pumpTv(t, const SettingsScreen());
    await enterSection(t, 'Reproducción');
    await downTo(t, 'Duración máxima al grabar');
    await downTo(t, 'Guardar lo ya visto para grabarlo');
    expect(find.text('No'), findsOneWidget);
    expect(
        find.textContaining('se escribe sin parar en la memoria del aparato'),
        findsOneWidget,
        reason: 'la ayuda dice lo que cuesta');
    await ok(t);
    await settle(t);
    for (final option in ['5 min', '15 min', '30 min']) {
      expect(find.text(option), findsOneWidget);
    }
    // El foco está en la elegida («No»): dos abajo es 15 min.
    await down(t, times: 2);
    await ok(t);
    await letDataIn(t);
    expect(find.text('15 min'), findsOneWidget);
    late int saved;
    await t.runAsync(() async => saved = await recordingBackMinutes.read());
    expect(saved, 15);
    expect(asked, [const Duration(minutes: 15)]);
    expect(dvr.keepsBack, isTrue);
  });

  testWidgets('donde graba el propio motor (ya parte de su retroceso) no se '
      'ofrece guardar lo ya visto', (t) async {
    DvrService.relayOffered = true;
    DvrService.canMuxOverride = true;
    addTearDown(() => DvrService.canMuxOverride = null);
    await seedSource(t);
    await pumpTv(t, const SettingsScreen());
    await enterSection(t, 'Reproducción');
    expect(find.text('Duración máxima al grabar'), findsOneWidget);
    expect(find.text('Guardar lo ya visto para grabarlo'), findsNothing);
  });

  test('lo ya visto: un valor que no es de la lista no vale (apagado), y en la '
      'copia de seguridad solo vuelve al mismo modelo de aparato', () async {
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 7});
    expect(await recordingBackMinutes.read(), 0);
    SharedPreferences.setMockInitialValues({'rec_back_minutes': 30});
    expect(await recordingBackMinutes.read(), 30);
    expect(recordingBackMinutes.scope, PrefScope.backupPerModel);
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
      'Guardar lo ya visto para grabarlo',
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
