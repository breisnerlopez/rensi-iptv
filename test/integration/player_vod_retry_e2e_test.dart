import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;

import 'harness.dart';
import 'player_e2e_support.dart';
import 'vod_server_support.dart';

// Con el libmpv de verdad.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  bool dice(String s) => find.textContaining(s).evaluate().isNotEmpty;

  void prueba(String nombre, Future<void> Function(WidgetTester) cuerpo) =>
      testWidgets(nombre, (t) async {
        await cuerpo(t);
        await disposePlayerCleanly(t);
      }, timeout: const Timeout(Duration(seconds: 150)));

  for (final (que, paso, veces) in [
    ('503 dos veces', 503 as Object, 2),
    ('sin respuesta una vez', 'calla' as Object, 1),
  ]) {
    prueba('al reanudar, $que: lo dice, reintenta y empieza en su punto',
        (t) async {
      final p = PeliculaDePrueba(t, empiezaEn: 8000);
      // Tras el segundo fallo la app pregunta una vez por el código.
      p.guion.addAll(List.filled(veces > 1 ? veces + 1 : veces, paso));
      await p.abre();
      var aviso = false;
      await p.hasta(() {
        aviso |= dice('Reintentando…');
        return p.posicion.inMilliseconds > 8500 || p.error();
      }, 60);
      debugPrint('VOD $que: ${p.peticiones} peticiones, '
          'a la vez ${p.simultaneas}, en ${p.posicion}');
      expect(p.error(), isFalse);
      expect(aviso, isTrue);
      expect(p.posicion.inSeconds, inInclusiveRange(8, 12));
      expect(p.simultaneas, 1);
    });
  }

  prueba('corte a mitad: vuelve donde iba', (t) async {
    final p = PeliculaDePrueba(t);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 3, 30);
    p.corta = true;
    await p.hasta(() => p.abiertas == 0, 10);
    p.guion.add(502);
    p.corta = false;
    var atras = false;
    var antes = p.posicion;
    await p.hasta(() {
      final ahora = p.posicion;
      // El 0 de mientras se reabre no cuenta.
      if (ahora > Duration.zero) {
        atras |= ahora < antes - const Duration(seconds: 3);
        antes = ahora;
      }
      return p.posicion.inSeconds >= 13 || p.error();
    }, 60);
    debugPrint('VOD corte: ${p.peticiones} peticiones, '
        'a la vez ${p.simultaneas}, en ${p.posicion}');
    expect(p.error(), isFalse);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(13));
    expect(atras, isFalse, reason: 'conserva el punto');
    expect(p.simultaneas, 1);
  });

  prueba('servidor caído: 4 reintentos y pantalla de error', (t) async {
    final p = PeliculaDePrueba(t);
    p.guion.addAll(List.filled(50, 503));
    await p.abre();
    final reloj = Stopwatch()..start();
    await p.hasta(p.error, 60);
    debugPrint('VOD caído: ${p.peticiones} peticiones en ${reloj.elapsed}');
    expect(p.error(), isTrue);
    expect(p.peticiones, 6);
    expect(reloj.elapsed.inSeconds, inInclusiveRange(14, 25));
    expect(p.simultaneas, 1);
    expect(find.text('Intentar de nuevo'), findsOneWidget);
  });

  prueba('salir mientras se pregunta: se corta y no hay ni una petición más',
      (t) async {
    final p = PeliculaDePrueba(t)..callaALaApp = true;
    p.guion.addAll(List.filled(50, 503));
    await p.abre();
    await p.hasta(() => p.preguntas > 0 && p.abiertas == 1, 20);
    expect(p.abiertas, 1);
    final n = p.peticiones;
    await t.pumpWidget(const SizedBox());
    await p.hasta(() => p.abiertas == 0, 1);
    expect(p.abiertas, 0, reason: 'la pregunta se corta al salir');
    await p.hasta(() => false, 10);
    expect(p.peticiones, n);
  });

  for (final estado in [401, 403, 404]) {
    prueba('$estado: lo confirma una vez y para', (t) async {
      final p = PeliculaDePrueba(t);
      p.guion.addAll(List.filled(50, estado));
      await p.abre();
      await p.hasta(p.error, 30);
      expect(p.error(), isTrue);
      await p.hasta(() => false, 8, ritmo: 4);
      debugPrint('VOD $estado: ${p.peticiones} peticiones');
      expect(p.peticiones, 3, reason: 'dos aperturas y una pregunta');
      expect(p.simultaneas, 1);
    });
  }
}
