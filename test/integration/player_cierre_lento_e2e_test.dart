import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit, NativePlayer;

import 'harness.dart';
import 'player_e2e_support.dart';
import 'vod_server_support.dart';

// El arnés, no la app: media_kit lleva un solo cerrojo para todos los
// reproductores del proceso, y cerrar uno tarda lo que tarde mpv. Si la prueba
// acaba antes, su reloj simulado se para con el cierre a medias, el cerrojo
// queda tomado y el reproductor de la prueba siguiente no llega a crearse: esa
// falla como si la app no se hubiera recuperado. Con el libmpv de verdad.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('un cierre de 3 s se espera entero', (t) async {
    final p = PeliculaDePrueba(t);
    try {
      await p.abre();
      await p.hasta(() => p.posicion.inSeconds >= 1, 30);
      expect(p.posicion.inSeconds, greaterThanOrEqualTo(1));
      // mpv tarda 3 s de reloj en soltar, con el cerrojo ya tomado: más de lo
      // que el arnés esperaba de fijo.
      p.sonido.motor!.platform!.release.add(() async {
        await Zone.root
            .run(() => Future<void>.delayed(const Duration(seconds: 3)));
        // Y aún le queda un paso, que ya depende del reloj de la prueba.
        await null;
      });
    } finally {
      await disposePlayerCleanly(t);
    }
    expect(playerLeftOpen, isNull);
    expect(NativePlayer.lock.locked, isFalse);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('y la prueba siguiente tiene reproductor', (t) async {
    final p = PeliculaDePrueba(t);
    try {
      await p.abre();
      await p.hasta(() => p.posicion.inSeconds >= 1, 30);
      expect(p.posicion.inSeconds, greaterThanOrEqualTo(1));
      expect(p.error(), isFalse);
    } finally {
      await disposePlayerCleanly(t);
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
