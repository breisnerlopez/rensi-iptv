
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:rensi_iptv/services/player_state.dart';

import 'harness.dart';
import 'player_e2e_support.dart';
import 'vod_server_support.dart';

// Cine y series se recuperan solos cuando vuelve la red. Con el libmpv de
// verdad y un servidor local que se queda sin red a mitad.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  void prueba(String nombre, Future<void> Function(WidgetTester) cuerpo,
          {int plazo = 150}) =>
      testWidgets(nombre, (t) async {
        try {
          await cuerpo(t);
        } finally {
          // También si falla: un reproductor vivo estropea la prueba siguiente.
          await disposePlayerCleanly(t);
        }
      }, timeout: Timeout(Duration(seconds: plazo)));

  bool hay(String s) => find.textContaining(s).evaluate().isNotEmpty;

  /// Ve unos segundos, se queda [seg] segundos sin red y vuelve. Devuelve lo
  /// que se vio por el camino.
  Future<
          ({
            Duration tope,
            Duration vuelve,
            bool aviso,
            bool grande,
            bool error,
            int indice,
            Duration callado,
            int pedidas
          })>
      corte(PeliculaDePrueba p, String caida, int seg) async {
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 4, 30);
    expect(p.posicion.inSeconds, greaterThanOrEqualTo(4),
        reason: 'llegó a verse');
    p.caida = caida;
    var aviso = false, grande = false, error = false, indice = 0;
    var tope = p.posicion; // hasta dónde se vio (lo guardado sigue saliendo)
    final reloj = Stopwatch()..start();
    var dicho = -1;
    // Lo más que está la imagen parada sin que se diga nada.
    var callado = Duration.zero, quieta = p.posicion, desde = Duration.zero;
    bool mira() {
      aviso |= p.aviso();
      grande |= hay('Intentar de nuevo');
      error |= p.error();
      if (p.posicion != quieta || p.aviso() || hay('Intentar de nuevo')) {
        quieta = p.posicion;
        desde = reloj.elapsed;
      } else if (reloj.elapsed - desde > callado) {
        callado = reloj.elapsed - desde;
      }
      final i = PlayerState.currentIndex;
      if (i > indice) indice = i;
      if (reloj.elapsed.inSeconds ~/ 5 > dicho) {
        dicho = reloj.elapsed.inSeconds ~/ 5;
        debugPrint('  ${reloj.elapsed.inSeconds} s: en ${p.posicion}, '
            'aviso ${p.aviso()}, botón ${hay('Intentar de nuevo')}, '
            'error ${p.error()}, ${p.peticiones} peticiones');
      }
      return false;
    }

    await p.hasta(() {
      if (p.posicion > tope) tope = p.posicion;
      return mira();
    }, seg);
    final pedidas = p.peticiones;
    p.caida = null;
    // Lo que quedó colgado durante la caída ya no cuenta como conexión.
    await p.hasta(() => p.abiertas == 0, 1);
    final solapadas = p.simultaneas;
    p.simultaneas = p.abiertas;
    // Vuelve a avanzar: el 0 de mientras se reabre no cuenta.
    Duration? vuelve;
    await p.hasta(() {
      mira();
      final ahora = p.posicion;
      // El punto más atrasado que se llega a ver al volver.
      if (ahora > Duration.zero && (vuelve == null || ahora < vuelve!)) {
        vuelve = ahora;
      }
      return ahora >= tope + const Duration(seconds: 8);
    }, 75);
    debugPrint('VOD sin red ($caida, $seg s): visto hasta $tope, '
        'vuelve en $vuelve, $pedidas peticiones durante la caída (a la vez '
        '$solapadas), ${p.peticiones} en total, a la vez al volver '
        '${p.simultaneas}, acaba en ${p.posicion}, parada sin decirlo '
        '$callado\n'
        '${p.registro.join('\n')}');
    return (
      tope: tope,
      vuelve: vuelve ?? Duration.zero,
      aviso: aviso,
      grande: grande,
      error: error,
      indice: indice,
      callado: callado,
      pedidas: pedidas - 1
    );
  }

  for (final (caida, seg) in [
    ('rechaza', 25),
    ('calla', 25),
    ('rechaza', 90),
    ('calla', 90),
  ]) {
    prueba('película, $seg s sin red ($caida): vuelve sola a su punto',
        (t) async {
      final p = PeliculaDePrueba(t, pausaMs: 90);
      final r = await corte(p, caida, seg);
      expect(r.error, isFalse, reason: 'nunca la pantalla de error');
      expect(p.error(), isFalse);
      expect(r.aviso, isTrue, reason: 'dice que se perdió la conexión');
      expect(r.callado.inSeconds, lessThan(10),
          reason: 'nunca parada sin decirlo');
      if (seg > 60) {
        expect(r.grande, isTrue,
            reason: 'va para largo: lo dice en grande, con «Intentar de nuevo»');
      }
      expect(hay('Intentar de nuevo'), isFalse, reason: 'se quita solo');
      expect(p.aviso(), isFalse);
      expect(p.posicion, greaterThanOrEqualTo(r.tope + const Duration(seconds: 8)));
      expect(r.vuelve, greaterThanOrEqualTo(r.tope - const Duration(seconds: 3)),
          reason: 'no vuelve atrás');
      expect(r.vuelve, lessThan(r.tope + const Duration(seconds: 4)),
          reason: 'ni se salta nada');
      expect(p.simultaneas, 1, reason: 'una sola conexión al volver');
      // El ritmo contra el proveedor: el reenganche de FFmpeg, las
      // reaperturas (2, 4, 8, 15, 30 s…) y alguna pregunta; no el doble.
      expect(r.pedidas, lessThanOrEqualTo(seg > 60 ? 10 : 6),
          reason: 'peticiones durante la caída');
      if (caida == 'rechaza') {
        expect(p.registro.where((l) => l.contains('abiertas 2')), isEmpty,
            reason: 'tampoco durante la caída');
      }
    }, plazo: seg + 150);
  }

  prueba('episodio, 25 s sin red: vuelve solo al mismo episodio', (t) async {
    final p = PeliculaDePrueba(t, episodios: 2, pausaMs: 90);
    final r = await corte(p, 'rechaza', 25);
    expect(r.error, isFalse);
    expect(r.aviso, isTrue);
    expect(r.callado.inSeconds, lessThan(10));
    expect(r.indice, 0, reason: 'no pasa al episodio siguiente');
    expect(PlayerState.currentIndex, 0);
    expect(p.posicion, greaterThanOrEqualTo(r.tope + const Duration(seconds: 8)));
    expect(r.vuelve, greaterThanOrEqualTo(r.tope - const Duration(seconds: 3)));
    expect(r.vuelve, lessThan(r.tope + const Duration(seconds: 4)));
    expect(p.simultaneas, 1);
  });

  prueba(
      'episodio, corte en el tramo final: no pasa al siguiente; el final de '
      'verdad, sí', (t) async {
    final p = PeliculaDePrueba(t, episodios: 2, pausaMs: 90);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 3, 30);
    // A la mitad de 40 s: ni «lejos del final» (faltan menos de 30 s).
    await t.runAsync(() => p.sonido.motor!.seek(const Duration(seconds: 18)));
    await p.hasta(() => p.posicion.inSeconds >= 20, 30);
    expect(p.posicion.inSeconds, inInclusiveRange(20, 30));
    p.caida = 'rechaza';
    var indice = 0, error = false;
    var tope = p.posicion;
    bool mira() {
      if (PlayerState.currentIndex > indice) indice = PlayerState.currentIndex;
      error |= p.error();
      return false;
    }

    await p.hasta(() {
      if (p.posicion > tope) tope = p.posicion;
      return mira();
    }, 8);
    p.caida = null;
    await p.hasta(() {
      mira();
      return p.posicion >= tope + const Duration(seconds: 5);
    }, 60);
    debugPrint('VOD corte cerca del final: visto hasta $tope, sigue en '
        '${p.posicion}, índice $indice\n${p.registro.join('\n')}');
    expect(error, isFalse);
    expect(indice, 0, reason: 'un corte no es el final');
    expect(PlayerState.currentIndex, 0);
    expect(p.posicion, greaterThanOrEqualTo(tope + const Duration(seconds: 5)));
    // mpv llega a pedir el siguiente (y su único reenganche) antes de que se
    // le pare; no más, ni llega a verse.
    expect(p.pedidos.where((x) => x != '/e1.mp4').length, lessThanOrEqualTo(2));
    // Y al acabar de verdad pasa al segundo.
    await p.hasta(() => PlayerState.currentIndex == 1, 60);
    expect(PlayerState.currentIndex, 1, reason: 'el final sí pasa');
    expect(p.error(), isFalse);
  }, plazo: 240);

  prueba('a mitad, 500 tres veces y luego va: sigue en su punto', (t) async {
    final p = PeliculaDePrueba(t, pausaMs: 90);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 4, 30);
    final corte = p.posicion;
    p.guion.addAll([500, 500, 500]);
    p.corta = true;
    await p.hasta(() => p.abiertas == 0, 10);
    p.corta = false;
    var aviso = false, error = false;
    await p.hasta(() {
      aviso |= p.aviso();
      error |= p.error();
      return p.posicion >= corte + const Duration(seconds: 12);
    }, 90);
    debugPrint('VOD 500×3: ${p.peticiones} peticiones, en ${p.posicion}');
    expect(error, isFalse);
    expect(aviso, isTrue);
    expect(p.guion, isEmpty);
    expect(p.posicion, greaterThanOrEqualTo(corte + const Duration(seconds: 12)));
    expect(p.posicion.inSeconds, lessThan(corte.inSeconds + 25));
    expect(p.simultaneas, 1);
  });

  prueba('a mitad pasa a contestar 404: lo dice y no insiste', (t) async {
    final p = PeliculaDePrueba(t, pausaMs: 90);
    await p.abre();
    await p.hasta(() => p.posicion.inSeconds >= 4, 30);
    p.guion.addAll(List.filled(50, 404));
    p.corta = true;
    await p.hasta(p.error, 60);
    expect(p.error(), isTrue);
    expect(find.text('Intentar de nuevo'), findsOneWidget);
    final n = p.peticiones;
    await p.hasta(() => false, 40, ritmo: 3);
    debugPrint('VOD 404 a mitad: $n peticiones');
    expect(p.peticiones, n, reason: 'ni una petición más');
    // El reenganche, y dos reaperturas con su confirmación cada una.
    expect(n, lessThanOrEqualTo(9));
    expect(p.simultaneas, 1);
  });
}
