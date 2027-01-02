import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/relay_lag.dart';

/// Un proveedor de mentira visto desde el relevo: cada 250 ms se entrega lo
/// que toque y se pregunta si hay que reabrir.
class _Canal {
  final lag = RelayLag();
  int ahora = 0, pcr = 0;
  final reaperturas = <int>[];
  final veredictos =
      <({int fresh, int burst, int tookMs, int gap, bool worthIt})>[];

  /// Lo que trae una conexión nueva de golpe (ms de emisión).
  int alReabrir = 0;

  /// Pasan [s] segundos entregando a [ritmo] (emisión por segundo de reloj),
  /// a ráfagas: [calla] s sin nada y lo atrasado de golpe.
  void pasa(double s, {double ritmo = 1, double calla = 0, int pausa = 0}) {
    var debe = 0.0, callado = 0.0;
    for (var t = 0.0; t < s; t += 0.25) {
      ahora += 250;
      debe += 250 * ritmo;
      callado += 0.25;
      if (callado >= calla) {
        callado = 0;
        pcr += (debe * 90).round();
        debe = 0;
        lag.delivered(pcr, ahora);
      }
      final v = lag.verdict(ahora);
      if (v != null) veredictos.add(v);
      if (lag.due(ahora, longestPause: pausa)) {
        reaperturas.add(ahora);
        lag.cut(ahora);
        // La conexión nueva tarda 1 s y trae lo suyo.
        ahora += 1000;
        pcr += (alReabrir + 1000) * 90;
        lag.delivered(pcr, ahora);
      }
    }
  }
}

void main() {
  test('a tiempo real, y a ráfagas que recuperan lo atrasado (pausas de 7,8 s): '
      'nunca se reabre', () {
    final c = _Canal()..pasa(300);
    expect(c.reaperturas, isEmpty);
    final r = _Canal()..pasa(480, calla: 7.75, pausa: 7750);
    expect(r.lag.threshold(7750), 11625, reason: '1,5 × la pausa más larga');
    expect(r.reaperturas, isEmpty);
    // Aunque aún no se conozca la pausa (umbral en el suelo de 8 s).
    final s = _Canal()..pasa(480, calla: 7.75);
    expect(s.reaperturas, isEmpty);
  });

  test('la conexión entrega a 0,68× (lo medido en TV: 12 s perdidos en 45 s): '
      'se reabre a los 8 s de atraso, unos 20–25 s después de empezar a caer',
      () {
    final c = _Canal()
      ..alReabrir = 9000
      ..pasa(60)
      ..pasa(60, ritmo: 0.68, calla: 3);
    expect(c.reaperturas, isNotEmpty);
    expect(c.reaperturas.first, inInclusiveRange(60000 + 18000, 60000 + 30000));
    expect(c.veredictos.first.worthIt, isTrue);
    expect(c.veredictos.first.burst, greaterThanOrEqualTo(3000));
    expect(c.lag.off, isFalse);
  });

  test('frenos: una por minuto y tres por sesión, aunque siga atrasándose', () {
    final c = _Canal()
      ..alReabrir = 9000
      ..pasa(30)
      ..pasa(600, ritmo: 0.5);
    expect(c.reaperturas, hasLength(3));
    for (var i = 1; i < 3; i++) {
      expect(c.reaperturas[i] - c.reaperturas[i - 1],
          greaterThanOrEqualTo(60000));
    }
    expect(c.veredictos.every((v) => v.worthIt), isTrue);
  });

  test('si la conexión nueva no trae ≥3 s de golpe (la lenta es la fuente del '
      'proveedor), no servía: se apaga y no se repite', () {
    final c = _Canal()
      ..alReabrir = 500
      ..pasa(30)
      ..pasa(600, ritmo: 0.5);
    expect(c.reaperturas, hasLength(1));
    expect(c.veredictos.single.worthIt, isFalse);
    expect(c.lag.off, isTrue);
  });

  test('si la conexión nueva no entrega nada en 10 s, tampoco servía', () {
    final lag = RelayLag();
    lag.delivered(0, 0);
    lag.delivered(90000, 1000);
    expect(lag.due(10000, longestPause: 0), isTrue);
    lag.cut(10000);
    expect(lag.verdict(19000), isNull);
    final v = lag.verdict(20000)!;
    expect(v.worthIt, isFalse);
    expect(v.fresh, 0);
    expect(lag.off, isTrue);
    expect(lag.due(90000, longestPause: 0), isFalse);
  });

  test('el reproductor no lee 10 s (pausa con lo guardado lleno) y el relevo '
      'no puede escribir: ese rato no es atraso de la conexión', () {
    final lag = RelayLag();
    var pcr = 0;
    for (var t = 0; t <= 60000; t += 250) {
      lag.delivered(pcr = t * 90, t);
    }
    // 10 s dentro de una escritura; al salir llega lo que esperaba (nada
    // perdido) o nada (el proveedor lo tiró): en ningún caso toca reabrir.
    lag.blocked(10000, 70000);
    expect(lag.lag(70000), 0);
    expect(lag.due(70000, longestPause: 0), isFalse);
    lag.delivered(pcr += 250 * 90, 70250);
    expect(lag.due(70250, longestPause: 0), isFalse);
    for (var t = 70500; t <= 90000; t += 250) {
      lag.delivered(pcr += 250 * 90, t);
      expect(lag.due(t, longestPause: 0), isFalse, reason: 'a los $t ms');
    }
    // Sin descontarlo sí habría disparado: 10 s de reloj sin emisión.
    final sin = RelayLag();
    for (var t = 0; t <= 60000; t += 250) {
      sin.delivered(t * 90, t);
    }
    sin.delivered(60250 * 90, 70250);
    expect(sin.due(70250, longestPause: 0), isTrue);
  });

  test('lo que el empalme se salta no es emisión recuperada: una reapertura '
      'que solo salta 6 s no «sirve»; una que trae 6 s de ráfaga, sí', () {
    ({int fresh, int burst, int tookMs, int gap, bool worthIt}) reabre(
        {required int salto, required int rafaga}) {
      final lag = RelayLag();
      var pcr = 0;
      lag.delivered(0, 0);
      lag.delivered(pcr = 30000 * 90, 30000);
      // Se atrasa 9 s.
      lag.delivered(pcr += 1000 * 90, 40000);
      expect(lag.due(40000, longestPause: 0), isTrue);
      lag.cut(40000);
      if (salto > 0) lag.skipped(salto);
      // La conexión nueva: sigue [salto] ms más adelante y trae [rafaga] ms.
      lag.delivered(pcr += (salto + rafaga + 40) * 90, 41000);
      for (var t = 41250; t <= 44000; t += 250) {
        lag.delivered(pcr += 250 * 90, t);
      }
      return lag.verdict(44000)!;
    }

    final saltado = reabre(salto: 6000, rafaga: 0);
    expect(saltado.gap, 6000);
    expect(saltado.burst, lessThan(500));
    expect(saltado.worthIt, isFalse);
    final traido = reabre(salto: 0, rafaga: 6000);
    expect(traido.gap, 0);
    expect(traido.burst, greaterThanOrEqualTo(6000));
    expect(traido.worthIt, isTrue);
  });

  test('un salto de reloj (otra emisión) no cuenta como adelanto ni atraso', () {
    final lag = RelayLag();
    lag.delivered(0, 0);
    lag.delivered(90000, 1000);
    lag.delivered(90000 * 5000, 2000); // otro programa
    lag.delivered(90000 * 5001, 3000);
    expect(lag.ahead(3000), -1000);
    expect(lag.due(3000, longestPause: 0), isFalse);
  });
}
