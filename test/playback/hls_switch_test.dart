// El interruptor de QA del relevo HLS (`qa_relevo_hls`): apagado de fábrica,
// solo la app de pruebas lo enciende, y en la app publicada no hay por dónde.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/hls_switch.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => LiveRelay.hls = false);

  test('de fábrica (sin la preferencia) está apagado, también en QA', () async {
    SharedPreferences.setMockInitialValues({});
    expect(LiveRelay.hls, isFalse);
    await HlsRelaySwitch.load(qa: true);
    expect(LiveRelay.hls, isFalse);
  });

  test('la app de pruebas lo enciende con qa_relevo_hls=1, y lo apaga con 0',
      () async {
    SharedPreferences.setMockInitialValues({'qa_relevo_hls': 1});
    await HlsRelaySwitch.load(qa: true);
    expect(LiveRelay.hls, isTrue);
    SharedPreferences.setMockInitialValues({'qa_relevo_hls': 0});
    await HlsRelaySwitch.load(qa: true);
    expect(LiveRelay.hls, isFalse);
  });

  test('solo vale 1: otro número o un texto no lo encienden', () async {
    for (final v in <Object>[2, -1, 'si', true]) {
      SharedPreferences.setMockInitialValues({'qa_relevo_hls': v});
      await HlsRelaySwitch.load(qa: true);
      expect(LiveRelay.hls, isFalse, reason: '$v');
    }
  });

  group('en la app publicada no hay forma de encenderlo', () {
    test('la preferencia a 1 no lo enciende', () async {
      SharedPreferences.setMockInitialValues({'qa_relevo_hls': 1});
      await HlsRelaySwitch.load(qa: false);
      expect(LiveRelay.hls, isFalse);
    });

    test('sin RENSI_QA (como compila la app publicada, y estas pruebas) el '
        'valor de fábrica de `qa` es falso', () async {
      expect(kRensiQa, isFalse);
      SharedPreferences.setMockInitialValues({'qa_relevo_hls': 1});
      await HlsRelaySwitch.load();
      expect(LiveRelay.hls, isFalse);
    });

    // Lo que deja al compilador descartar el código: en `lib/` nadie más
    // escribe `LiveRelay.hls`, y `main` solo lee el interruptor bajo
    // `if (kRensiQa)`, constante falsa fuera de la variante QA.
    test('en lib/ solo el interruptor escribe LiveRelay.hls, y main lo llama '
        'bajo `if (kRensiQa)`', () {
      final escribe = RegExp(r'(LiveRelay\.|\b)hls\s*=[^=]');
      final quien = <String>[
        for (final f in Directory('lib').listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart'))
            for (final l in f.readAsLinesSync())
              if (escribe.hasMatch(l) &&
                  !l.contains(RegExp(r'\b(final|var)\s+hls\b')))
                '${f.path}: ${l.trim()}',
      ];
      expect(quien, unorderedEquals([
        'lib/playback/live_relay/hls_switch.dart: LiveRelay.hls = on;',
        'lib/playback/live_relay/live_relay.dart: static bool hls = false;',
      ]));
      final llamadas = <String>[
        for (final f in Directory('lib').listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart'))
            for (final l in f.readAsLinesSync())
              if (l.contains('HlsRelaySwitch.load(')) '${f.path}: ${l.trim()}',
      ];
      expect(llamadas,
          ['lib/main.dart: if (kRensiQa) await HlsRelaySwitch.load();']);
    });
  });

  test('es de aparato (no viaja en la copia) y 0 de fábrica', () {
    expect(qaRelevoHls.name, 'qa_relevo_hls');
    expect(qaRelevoHls.scope, PrefScope.device);
    expect(qaRelevoHls.defaultValue, 0);
    expect(qaPrefs.keys, contains(qaRelevoHls));
  });
}
