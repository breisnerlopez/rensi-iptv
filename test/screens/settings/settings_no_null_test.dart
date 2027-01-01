import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_choice.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'settings_harness.dart';

/// «Audio preferido: null»: al elegir en el reproductor una pista que no dice
/// su idioma (lo normal en un vídeo propio) se guardaba la palabra «null», y
/// Ajustes la enseñaba tal cual.
void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness(tv: false));
  tearDown(() async {
    SettingsRegistry.debugReset();
    await tearDownHarness();
  });

  test('una pista sin idioma no cambia la preferencia', () {
    expect(audioPreferenceFor(id: '1', language: null), isNull);
    expect(audioPreferenceFor(id: '1', language: ''), isNull);
    expect(audioPreferenceFor(id: '1', language: 'und'), isNull);
    expect(audioPreferenceFor(id: '1', language: 'null'), isNull);
    expect(audioPreferenceFor(id: '2', language: 'spa'), 'spa');
    expect(audioPreferenceFor(id: 'auto'), 'auto');
  });

  test('subtítulos: sin idioma no cambia; apagarlos sí se apunta', () {
    expect(subtitlePreferenceFor(id: '3', language: null), isNull);
    expect(subtitlePreferenceFor(id: '3', language: 'eng'), 'eng');
    expect(subtitlePreferenceFor(id: 'no'), 'off');
  });

  test('el «null» ya guardado se migra y no viaja en la copia', () async {
    SharedPreferences.setMockInitialValues({
      'audio_track': 'null',
      'subtitle_track': 'null',
      'video_quality': 'auto',
    });
    final prefs = await SharedPreferences.getInstance();
    // La copia no lo lleva aunque aún no se haya leído…
    final copy = PrefsRegistry.exportValues(prefs);
    expect(copy.containsKey('audio_track'), isFalse);
    expect(copy.containsKey('subtitle_track'), isFalse);
    expect(copy['video_quality'], 'auto');
    // …y al leerlo se borra: vale el valor por defecto.
    expect(await UserPreferences.getAudioTrack(), 'auto');
    expect(await UserPreferences.getSubtitleTrack(), 'auto');
    expect(prefs.getString('audio_track'), isNull);
    expect(prefs.getString('subtitle_track'), isNull);
    // Una preferencia de verdad no se toca.
    await UserPreferences.setAudioTrack('spa');
    expect(await UserPreferences.getAudioTrack(), 'spa');
    expect(PrefsRegistry.exportValues(prefs)['audio_track'], 'spa');
  });

  Finder row(String id) => find.byKey(ValueKey('f:ajustes:$id'));

  Future<void> open(WidgetTester tester) async {
    await pumpScreen(tester, const SettingsScreen(),
        size: const Size(390, 844));
    await letDataIn(tester);
    await tester.tap(find.byKey(ValueKey(
        'f:ajustes:indice:${SettingsCategory.audioSubtitles.name}')));
    await settle(tester);
  }

  testWidgets('un «null» ya guardado se ve como el valor por defecto',
      (tester) async {
    await tester.runAsync(() async {
      await UserPreferences.setAudioTrack('null');
      await UserPreferences.setSubtitleTrack('null');
    });
    await open(tester);
    for (final id in ['audio_track', 'subtitle_track']) {
      expect(find.descendant(of: row(id), matching: find.text('Automático')),
          findsOneWidget, reason: id);
    }
    expect(find.textContaining('null'), findsNothing);
  });

  testWidgets('un idioma que no está en la lista se ve con su nombre',
      (tester) async {
    await tester.runAsync(() => UserPreferences.setAudioTrack('jpn'));
    await open(tester);
    expect(find.descendant(of: row('audio_track'), matching: find.text('jpn')),
        findsNothing);
    expect(find.textContaining('null'), findsNothing);
  });
}
