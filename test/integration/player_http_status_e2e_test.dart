import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

// Con el libmpv de verdad: a mpv no se le puede sacar el código (con un 401 no
// escribe nada), así que la app lo pregunta.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('401 y 403 paran; un 404 se espera un rato y luego también',
      (tester) async {
    final d = DirectoDePrueba(tester);
    await d.abre();

    /// Con la emisión a medias, el servidor pasa a contestar [estado].
    Future<void> corta(int estado) async {
      final previas = d.peticiones;
      await d.hasta(() => d.peticiones > previas, 20);
      d.estado = estado;
      await d.hasta(() => d.aviso() || d.error(), 60);
      expect(d.aviso(), isTrue, reason: '$estado');
    }

    Future<void> parado() async {
      final n = d.peticiones;
      await d.hasta(() => false, 10, ritmo: 12);
      expect(d.peticiones, n, reason: 'no insiste');
    }

    Future<void> reintenta() async {
      d.estado = 200;
      await tester.tap(find.text('Intentar de nuevo'));
    }

    for (final rechazo in [401, 403]) {
      if (rechazo != 401) await reintenta();
      await corta(rechazo);
      final n = d.peticiones;
      await d.hasta(d.error, 60, ritmo: 2);
      expect(d.error(), isTrue, reason: '$rechazo');
      debugPrint('peticiones tras el $rechazo: ${d.peticiones - n}');
      await parado();
    }

    await reintenta();
    await corta(404);
    await d.hasta(d.error, 30, ritmo: 10); // 5 min
    expect(d.error(), isFalse, reason: 'el canal se veía: puede volver');
    expect(d.aviso(), isTrue);
    await d.hasta(d.error, 90, ritmo: 10);
    expect(d.error(), isTrue, reason: 'el canal ya no está');
    debugPrint('peticiones en total: ${d.peticiones}');
    await parado();
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 420)));
}
