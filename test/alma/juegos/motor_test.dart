// «Sin cortes»: las reglas, sin pantalla. Mismo reloj y misma semilla, misma
// partida.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/juegos/sin_cortes/motor.dart';

/// Casillas alcanzables desde la salida.
Set<(int, int)> _alcanzables(Laberinto lab, (int, int) desde) {
  final vistos = <(int, int)>{desde}, cola = [desde];
  while (cola.isNotEmpty) {
    final (x, y) = cola.removeLast();
    for (final r in lab.salidas(x, y)) {
      final n = (x + r.dx, y + r.dy);
      if (vistos.add(n)) cola.add(n);
    }
  }
  return vistos;
}

/// Pasan [segundos], fotograma a fotograma (un `avanza` enorme cuenta como un
/// cuarto de segundo: así lo quiere el motor).
void _pasa(Motor m, double segundos) {
  for (var i = 0; i < (segundos * 60).round(); i++) {
    m.avanza(1 / 60);
  }
}

/// Lleva al cabezal, sin cortes que estorben, a recoger todo el nivel.
void _recogeTodo(Motor m) {
  final nivel = m.nivel;
  var pasos = 0;
  while (m.nivel == nivel && m.fase == Fase.jugando && pasos++ < 200000) {
    m.hielo = 10; // los cortes, quietos
    // El cruce al que va a llegar (o en el que está parado).
    final voy = m.yo.rumbo;
    final nodo = voy == null
        ? (m.yo.x, m.yo.y)
        : (m.yo.x + voy.dx, m.yo.y + voy.dy);
    final alli = m.marcos[nodo.$2 * m.lab.ancho + nodo.$1];
    if (voy == null || alli != Marco.fotograma) {
      // Desde ahí, hacia el fotograma más cercano (búsqueda en anchura).
      final previo = <(int, int), (int, int)>{};
      final cola = [nodo];
      (int, int)? meta;
      for (var i = 0; i < cola.length && meta == null; i++) {
        final (x, y) = cola[i];
        for (final r in m.lab.salidas(x, y)) {
          final n = (x + r.dx, y + r.dy);
          if (n == nodo || previo.containsKey(n)) continue;
          previo[n] = (x, y);
          if (m.marcos[n.$2 * m.lab.ancho + n.$1] == Marco.fotograma) {
            meta = n;
            break;
          }
          cola.add(n);
        }
      }
      if (meta == null) break;
      var paso = meta;
      while (previo[paso] != nodo) {
        paso = previo[paso]!;
      }
      m.girar(Rumbo.values.firstWhere(
          (r) => nodo.$1 + r.dx == paso.$1 && nodo.$2 + r.dy == paso.$2));
    }
    m.avanza(Motor.paso);
  }
}

void main() {
  group('laberinto', () {
    test('misma semilla, mismo laberinto; otra semilla, otro', () {
      String cara(Laberinto l) => [
            for (var y = 0; y < l.alto; y++)
              for (var x = 0; x < l.ancho; x++) l.abierta(x, y) ? '.' : '#',
          ].join();
      expect(cara(Laberinto.generar(7)), cara(Laberinto.generar(7)));
      expect(cara(Laberinto.generar(7)), isNot(cara(Laberinto.generar(8))));
    });

    test('todo conectado, sin callejones sin salida, con borde cerrado', () {
      for (var semilla = 0; semilla < 200; semilla++) {
        final lab = Laberinto.generar(semilla);
        expect(lab.ancho, 19);
        expect(lab.alto, 11);
        final abiertas = [
          for (var y = 0; y < lab.alto; y++)
            for (var x = 0; x < lab.ancho; x++)
              if (lab.abierta(x, y)) (x, y),
        ];
        expect(_alcanzables(lab, abiertas.first).length, abiertas.length,
            reason: 'semilla $semilla: hay pistas aisladas');
        for (final (x, y) in abiertas) {
          expect(lab.salidas(x, y).length, greaterThanOrEqualTo(2),
              reason: 'semilla $semilla: callejón en $x,$y');
          expect(x > 0 && y > 0 && x < lab.ancho - 1 && y < lab.alto - 1,
              isTrue);
        }
        // Fuera de la rejilla no hay pista (nadie se sale).
        expect(lab.abierta(-1, 1), isFalse);
        expect(lab.abierta(1, lab.alto), isFalse);
      }
    });
  });

  group('partida', () {
    test('empieza con tres de señal, un búfer y los cortes en las esquinas',
        () {
      final m = Motor(semilla: 1);
      expect(m.senal, 3);
      expect(m.bufers, 1);
      expect(m.nivel, 1);
      expect(m.puntos, 0);
      expect(m.cortes, hasLength(2));
      expect((m.yo.x, m.yo.y), (9, 9));
      expect(m.marcos[9 * m.lab.ancho + 9], Marco.nada,
          reason: 'la salida no tiene fotograma');
      expect(m.marcos.where((x) => x == Marco.bufer), hasLength(2));
      expect(m.quedan, m.marcos.where((x) => x == Marco.fotograma).length);
      expect(m.quedan, greaterThan(60));
    });

    test('sin tocar nada, el cabezal no se mueve', () {
      final m = Motor(semilla: 1);
      _pasa(m, 0.2);
      expect((m.yo.px, m.yo.py), (9.0, 9.0));
      expect(m.puntos, 0);
    });

    test('las letras de los fotogramas son las del título, en orden', () {
      final m = Motor(semilla: 3, titulos: ['El año: 2026 ¡ya!']);
      expect(m.titulo, 'El año: 2026 ¡ya!');
      final letras = m.letras.where((l) => l.isNotEmpty).toList();
      expect(letras.take(11).join(), 'ELAÑO2026YA');
      expect(letras.length, m.quedan);
      expect(letras[11], 'E', reason: 'al acabarse el título, vuelve a empezar');
    });

    test('sin historial (o con títulos sin letras), el tema genérico', () {
      expect(Motor(semilla: 1).titulo, Motor.sinTitulo);
      final m = Motor(semilla: 1, titulos: ['  ', '¿?', '…']);
      expect(m.titulo, Motor.sinTitulo);
      expect(m.letras.where((l) => l.isNotEmpty).take(5).join(), 'RENSI');
    });

    test('moverse recoge fotogramas y suma puntos', () {
      final m = Motor(semilla: 1);
      final r = m.lab.salidas(9, 9).first;
      m.girar(r);
      m.avanza(0.25); // 1,3 casillas
      expect(m.puntos, Motor.puntosFotograma);
      expect(m.marcos[(9 + r.dy) * m.lab.ancho + 9 + r.dx], Marco.nada);
      expect(m.mira, r);
    });

    test('contra una pared se para; la orden se recuerda hasta el cruce', () {
      final m = Motor(semilla: 1)..hielo = 100;
      final cerrada =
          Rumbo.values.firstWhere((r) => !m.lab.abierta(9 + r.dx, 9 + r.dy));
      m.girar(cerrada);
      m.avanza(0.25);
      expect((m.yo.x, m.yo.y), (9, 9));
      expect(m.yo.rumbo, isNull);
    });

    test('dar la vuelta es inmediato, sin saltos', () {
      final m = Motor(semilla: 1)..hielo = 100;
      final r = m.lab.salidas(9, 9).first;
      m.girar(r);
      m.avanza(0.1); // a media casilla
      final antes = (m.yo.px, m.yo.py);
      m.girar(r.contrario);
      expect(m.yo.px, closeTo(antes.$1, 1e-9));
      expect(m.yo.py, closeTo(antes.$2, 1e-9));
      m.avanza(0.05);
      final dx = (m.yo.px - 9).abs() + (m.yo.py - 9).abs();
      expect(dx, lessThan((antes.$1 - 9).abs() + (antes.$2 - 9).abs()));
    });

    test('un búfer congela los cortes unos segundos y se gasta', () {
      final m = Motor(semilla: 1);
      _pasa(m, Motor.hieloRespiro + 0.5);
      final antes = [for (final c in m.cortes) (c.px, c.py)];
      expect(antes, isNot([for (final c in m.cortes) (c.x + 0.0, c.y + 0.0)]),
          reason: 'pasado el respiro, los cortes se mueven');
      final donde = [for (final c in m.cortes) (c.px, c.py)];
      expect(m.usarBufer(), isTrue);
      expect(m.bufers, 0);
      _pasa(m, Motor.hieloBufer - 0.1);
      expect([for (final c in m.cortes) (c.px, c.py)], donde);
      _pasa(m, 0.5);
      expect([for (final c in m.cortes) (c.px, c.py)], isNot(donde));
      expect(m.usarBufer(), isFalse, reason: 'no queda ninguno');
    });

    test('recoger un búfer lo suma, hasta tres', () {
      final m = Motor(semilla: 1)..bufers = 2;
      final y = 5;
      m.yo.a(2, y); // junto al búfer de la izquierda (1, 5)
      expect(m.marcos[y * m.lab.ancho + 1], Marco.bufer);
      if (!m.lab.abierta(2, y)) return; // esta semilla no tiene ese pasillo
      m.girar(Rumbo.izquierda);
      m.avanza(0.25);
      expect(m.bufers, 3);
      expect(m.puntos, greaterThanOrEqualTo(Motor.puntosBufer));
    });

    test('un corte que te alcanza quita señal, y todos vuelven a su sitio',
        () {
      final m = Motor(semilla: 1)..hielo = 0;
      m.cortes.first.a(m.yo.x, m.yo.y);
      m.avanza(Motor.paso);
      expect(m.fase, Fase.cortado);
      expect(m.senal, 2);
      expect(m.limpio, isFalse);
      // Mientras carga, nadie se mueve ni responde.
      m.girar(Rumbo.arriba);
      expect(m.usarBufer(), isFalse);
      _pasa(m, Motor.esperaCorte + 0.05);
      expect(m.fase, Fase.jugando);
      expect((m.yo.x, m.yo.y), (9, 9));
      expect((m.cortes.first.x, m.cortes.first.y), (1, 1));
      expect(m.hielo, greaterThan(0), reason: 'un respiro al volver');
    });

    test('congelados no alcanzan', () {
      final m = Motor(semilla: 1)..hielo = 2;
      m.cortes.first.a(m.yo.x, m.yo.y);
      _pasa(m, 1);
      expect(m.fase, Fase.jugando);
      expect(m.senal, 3);
    });

    test('sin señal, se acabó: el motor ya no cambia', () {
      final m = Motor(semilla: 1);
      for (var i = 0; i < 3; i++) {
        m.hielo = 0;
        m.cortes.first.a(m.yo.x, m.yo.y);
        m.avanza(Motor.paso);
        _pasa(m, Motor.esperaCorte + 0.05);
      }
      expect(m.senal, 0);
      expect(m.fase, Fase.fin);
      final puntos = m.puntos, reloj = m.reloj;
      m.girar(Rumbo.arriba);
      _pasa(m, 5);
      expect(m.usarBufer(), isFalse);
      expect((m.puntos, m.reloj, m.fase), (puntos, reloj, Fase.fin));
    });

    test('con todos los fotogramas, nivel montado y empieza el siguiente', () {
      final m = Motor(semilla: 5, titulos: ['Uno', 'Dos']);
      final fotogramas = m.quedan;
      _recogeTodo(m);
      expect(m.fase, Fase.montada);
      expect(m.quedan, 0);
      expect(
          m.puntos,
          greaterThanOrEqualTo(fotogramas * Motor.puntosFotograma +
              300 +
              Motor.puntosLimpio));
      final version = m.versionNivel;
      _pasa(m, Motor.esperaMontada + 0.05);
      expect(m.fase, Fase.jugando);
      expect(m.nivel, 2);
      expect(m.titulo, 'Dos');
      expect(m.versionNivel, version + 1);
      expect(m.quedan, greaterThan(60));
      expect(m.senal, 3, reason: 'la señal no se repone sola');
    });

    test('cada nivel aprieta un poco: más cortes y más rápidos, con tope',
        () {
      final m = Motor(semilla: 1);
      expect((m.cuantosCortes, m.velocidadCortes), (2, 3.4));
      m.nivel = 3;
      expect(m.cuantosCortes, 3);
      m.nivel = 40;
      expect(m.cuantosCortes, 4);
      expect(m.velocidadCortes, 4.8);
      expect(m.velocidadCortes, lessThan(Motor.velocidad),
          reason: 'siempre se puede escapar corriendo');
    });

    test('misma semilla y mismas órdenes: misma partida', () {
      String juega() {
        final m = Motor(semilla: 42, titulos: ['Prueba']);
        for (var i = 0; i < 600; i++) {
          if (i % 37 == 0) m.girar(Rumbo.values[(i ~/ 37) % 4]);
          if (i == 300) m.usarBufer();
          m.avanza(1 / 60);
        }
        return '${m.puntos} ${m.yo.px} ${m.yo.py} '
            '${[for (final c in m.cortes) (c.px, c.py)]} ${m.senal}';
      }

      expect(juega(), juega());
    });

    test('un fotograma lento no deja que nadie atraviese a nadie', () {
      // Cabezal y corte frente a frente en un pasillo: con un paso de 250 ms
      // (4 fotogramas por segundo) se encuentran igual.
      final m = Motor(semilla: 1)..hielo = 0;
      final r = m.lab.salidas(9, 9).first;
      m.cortes.first.a(9 + r.dx * 2, 9 + r.dy * 2);
      if (!m.lab.abierta(9 + r.dx * 2, 9 + r.dy * 2)) return;
      m.cortes.first.rumbo = r.contrario;
      m.girar(r);
      m.avanza(0.25);
      expect(m.fase, Fase.cortado);
    });

    test('tiempos absurdos no rompen nada', () {
      final m = Motor(semilla: 1)
        ..avanza(double.nan)
        ..avanza(-1)
        ..avanza(double.infinity)
        ..avanza(0);
      expect(m.reloj, 0);
      m.avanza(1000);
      expect(m.reloj, closeTo(0.25, 1e-9),
          reason: 'un salto enorme cuenta como un cuarto de segundo');
    });
  });
}
