import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

// Con el libmpv de verdad: un servidor que acepta la conexión y calla. mpv se
// cansa a los 5 s (`network-timeout`) y dice «Failed to open», lo mismo que con
// un 403. No es un rechazo: hay que seguir probando y volver solo.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('servidor colgado: sin pantalla de error, y vuelve solo',
      (tester) async {
    final d = DirectoDePrueba(tester);
    await d.abre();
    await d.hasta(() => d.peticiones == 1, 20);
    d.colgado = true;
    await d.hasta(() => d.aviso() || d.error(), 60);
    expect(d.aviso(), isTrue);
    // A tiempo real: con el reloj adelantado, la app reabre antes de que venza el
    // límite de mpv y el fallo no sale. Antes se rendía a la séptima petición.
    await d.hasta(() => d.peticiones >= 10 || d.error(), 150);
    debugPrint('peticiones con el servidor colgado: ${d.peticiones}');
    expect(d.error(), isFalse, reason: 'colgado no es un rechazo');
    expect(d.peticiones, greaterThanOrEqualTo(10));

    d.colgado = false;
    await d.hasta(() => !d.aviso() || d.error(), 60, ritmo: 3);
    expect(d.error(), isFalse);
    expect(d.aviso(), isFalse, reason: 'vuelve sola');
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 300)));
}
