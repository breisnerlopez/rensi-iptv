import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_start.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';

import 'live_burst_support.dart';
import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// «Empezar cuando haya N s», con el libmpv de verdad y un proveedor que manda
// una ráfaga al conectar y después va a tirones (calla unos segundos y manda de
// golpe lo atrasado). Es prueba y banco: con
//   --dart-define=N=6 --dart-define=RAFAGA=14 --dart-define=RAFAGA_EN=4
// da los números de otro caso (ahí, una ráfaga de 14 s que tarda 4 s en
// llegar, como las medidas en TV). Sin nada: de fábrica, ráfaga de 12 s.
const _n = int.fromEnvironment('N', defaultValue: -1);
const _rafaga = String.fromEnvironment('RAFAGA', defaultValue: '12');
const _tiron = String.fromEnvironment('TIRON', defaultValue: '3.5');
const _mira = int.fromEnvironment('MIRA', defaultValue: 40);
const _rafagaEn = String.fromEnvironment('RAFAGA_EN', defaultValue: '0');

void main() {
  preparaCortes();

  testWidgets('precarga: se conserva la ráfaga entera, se espera como mucho lo '
      'elegido y los tirones que caben en el colchón no se ven', (t) async {
    if (_n >= 0) await liveStartSeconds.write(_n);
    final n = _n >= 0 ? _n : LiveStart.defaultSeconds;
    final rafaga = double.parse(_rafaga);
    final tiron = double.parse(_tiron);
    final d = ConRafaga(t, rafaga: rafaga);
    addTearDown(d.proveedor.para);
    d.proveedor.rafagaEn = double.parse(_rafagaEn);
    final reloj = Stopwatch()..start();
    await d.abre();
    // La primera imagen: la posición empieza a moverse.
    var cargando = false;
    await d.hasta(() {
      cargando |= find.textContaining('Preparando').evaluate().isNotEmpty ||
          find.textContaining('Cargando').evaluate().isNotEmpty;
      return d.posicion > const Duration(milliseconds: 200);
    }, 30);
    final primera = reloj.elapsedMilliseconds - d.posicion.inMilliseconds;
    final alArrancar =
        await d.lee('demuxer-cache-duration') + d.posicion.inMilliseconds / 1e3;
    await d.hasta(() => lineas('precarga n=').isNotEmpty || n == 0, 5);

    // Un rato de canal a tirones: ¿se para la imagen?
    if (tiron > 0) d.proveedor.tirones = [tiron];
    var minimo = alArrancar, paradas = 0, quieto = 0;
    var antes = d.posicion;
    final ritmos = <double>{};
    final fin = reloj.elapsed + const Duration(seconds: _mira);
    while (reloj.elapsed < fin) {
      await d.hasta(() => false, 1);
      final ahora = d.posicion;
      quieto = ahora - antes < const Duration(milliseconds: 300) ? quieto + 1 : 0;
      if (quieto == 1) paradas++;
      antes = ahora;
      final c = await d.lee('demuxer-cache-duration');
      if (c >= 0 && c < minimo) minimo = c;
      ritmos.add(await d.lee('speed'));
    }
    final alFinal = await d.lee('demuxer-cache-duration');
    debugPrint('PRECARGA n=$n rafaga=$_rafaga en=$_rafagaEn tiron=$_tiron '
        'primera_imagen_ms=$primera '
        'colchon_al_arrancar=${alArrancar.toStringAsFixed(1)} '
        'minimo=${minimo.toStringAsFixed(1)} '
        'final=${alFinal.toStringAsFixed(1)} paradas=$paradas '
        'cargando_visible=$cargando\n${[
      ...lineas('precarga'),
      ...lineas('bufer rehacer'),
      ...lineas('aviso_conexion'),
    ].join('\n')}');

    expect(d.error(), isFalse);
    expect(ritmos, {1.0}, reason: 'siempre a 1,00×');
    // Nunca se retiene el arranque más de lo elegido (ni de 6 s).
    final tope = LiveStart.startLimit(n).inMilliseconds;
    // (Sin ráfaga, este canal de prueba tarda ya unos segundos en dar con
    // qué arrancar.)
    expect(primera, lessThan(tope + (rafaga < 1 ? 9000 : 4500)));
    if (n > 0) {
      final linea = lineas('precarga n=$n').single;
      if (linea.contains('motivo=listo')) {
        expect(alArrancar, greaterThan(n - 1.0), reason: 'con lo pedido');
      }
      if (rafaga < 1 && n >= 2) {
        expect(cargando, isTrue, reason: 'se ve que está cargando');
      }
    } else {
      expect(lineas('precarga'), isEmpty);
    }
    if (_n < 0) {
      // De fábrica, con una ráfaga de 12 s de golpe: no se espera nada y se
      // conserva entera como colchón.
      expect(primera, lessThan(4500));
      expect(alArrancar, greaterThan(10.5));
    }
    // Un tirón menor que el colchón no se ve.
    if (alArrancar > tiron + 2) {
      expect(paradas, 0);
      expect(lineas('bufer rehacer'), isEmpty);
      expect(lineas('aviso_conexion'), isEmpty);
    }
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
