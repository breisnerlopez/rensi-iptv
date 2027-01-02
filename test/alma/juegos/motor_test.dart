// «Sin destripes»: las reglas, sin pantalla. Mismo reloj y misma semilla, misma
// partida.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/juegos/acomodador/motor.dart';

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

/// Lleva al acomodador, sin destripes que estorben, a recoger todo el nivel.
void _recogeTodo(Motor m) {
  final nivel = m.nivel;
  var pasos = 0;
  while (m.nivel == nivel && m.fase == Fase.jugando && pasos++ < 200000) {
    m.hielo = 10; // los destripes, quietos
    // El cruce al que va a llegar (o en el que está parado).
    final voy = m.yo.rumbo;
    final nodo = voy == null
        ? (m.yo.x, m.yo.y)
        : (m.yo.x + voy.dx, m.yo.y + voy.dy);
    final alli = m.marcos[nodo.$2 * m.lab.ancho + nodo.$1];
    if (voy == null || alli != Marco.entrada) {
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
          if (m.marcos[n.$2 * m.lab.ancho + n.$1] == Marco.entrada) {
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
    test('empieza en el centro, con tres pilas, un silencio y sin destripes', () {
      final m = Motor(semilla: 1);
      expect(m.pilas, 3);
      expect(m.silencios, 1);
      expect(m.nivel, 1);
      expect(m.puntos, 0);
      expect(m.cadencia, 1);
      expect(m.destripes, isEmpty);
      expect((m.yo.x, m.yo.y), (9, 5));
      expect(m.marcos[5 * m.lab.ancho + 9], Marco.nada,
          reason: 'la salida no tiene fotograma');
      expect(m.marcos.where((x) => x == Marco.silencio), hasLength(2));
      expect(m.quedan, m.marcos.where((x) => x == Marco.entrada).length);
      expect(m.quedan, greaterThan(60));
    });

    test('sin tocar nada, el acomodador no se mueve', () {
      final m = Motor(semilla: 1);
      _pasa(m, 0.2);
      expect((m.yo.px, m.yo.py), (9.0, 5.0));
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

    test('una letra con sus marcas es UN fotograma (hindi, árabe, acentos)',
        () {
      // «हिंदी»: हि + ं y दी van con su vocal; nunca una marca suelta.
      expect(Motor.letrasDe('हिंदी फ़िल्म'), ['हिं', 'दी', 'फ़ि', 'ल्म']);
      // Árabe con vocales: cada letra lleva las suyas.
      expect(Motor.letrasDe('مَرْحَبًا'), ['مَ', 'رْ', 'حَ', 'بً', 'ا']);
      // Acento en dos códigos (e + ´): una letra.
      expect(Motor.letrasDe('Cafe\u0301!'), ['C', 'A', 'F', 'E\u0301']);
      // Ni puntuación, ni espacios, ni una marca sin letra.
      expect(Motor.letrasDe(' ¿…? \u0301 — 3×2 '), ['3', '2']);
      for (final t in ['हिंदी फ़िल्म', 'مَرْحَبًا', 'Cafe\u0301']) {
        for (final l in Motor.letrasDe(t)) {
          final r = l.runes.first;
          expect(r < 0x300 || r > 0x36F, isTrue);
          expect(const [0x93C, 0x902, 0x94D, 0x64E, 0x652].contains(r), isFalse,
              reason: 'ningún fotograma empieza por una marca');
        }
      }
    });

    test('sin títulos (o con títulos sin letras), palabras propias', () {
      final m = Motor(semilla: 1, titulos: ['  ', '¿?', '…']);
      expect(m.titulo, Motor.neutros.first);
      expect(m.letras.where((l) => l.isNotEmpty).take(5).join(), 'RENSI');
      m.nivel = 2;
      expect(m.titulo, Motor.neutros[1]);
      for (final palabra in Motor.neutros) {
        expect(Motor.letrasDe(palabra).join(), palabra);
      }
      expect(Motor.neutros.toSet(), hasLength(Motor.neutros.length));
    });

    test('un fotograma vale la cadencia, que sube con la racha y tiene tope',
        () {
      final m = Motor(semilla: 1)..hielo = 100;
      final r = m.lab.salidas(9, 5).first;
      m.girar(r);
      m.avanza(0.25); // 1,3 casillas
      expect(m.puntos, 1);
      expect(m.marcos[(5 + r.dy) * m.lab.ancho + 9 + r.dx], Marco.nada);
      expect(m.mira, r);

      final otro = Motor(semilla: 5);
      final total = otro.quedan;
      _recogeTodo(otro);
      // 12 a ×1, 12 a ×2, 12 a ×3, 12 a ×4 y el resto a ×5.
      var esperado = 0;
      for (var i = 0; i < total; i++) {
        esperado += (1 + i ~/ Motor.rachaPorCadencia)
            .clamp(1, Motor.cadenciaMax);
      }
      expect(otro.cadencia, Motor.cadenciaMax);
      expect(otro.puntos,
          esperado + Motor.premioSesion * 1 + Motor.premioLimpio);
    });

    test('contra una pared se para; la orden se recuerda hasta el cruce', () {
      final m = Motor(semilla: 1)..hielo = 100;
      final cerrada =
          Rumbo.values.firstWhere((r) => !m.lab.abierta(9 + r.dx, 5 + r.dy));
      m.girar(cerrada);
      m.avanza(0.25);
      expect((m.yo.x, m.yo.y), (9, 5));
      expect(m.yo.rumbo, isNull);
    });

    test('dar la vuelta es inmediato, sin saltos', () {
      final m = Motor(semilla: 1)..hielo = 100;
      final r = m.lab.salidas(9, 5).first;
      m.girar(r);
      m.avanza(0.1); // a media casilla
      final antes = (m.yo.px, m.yo.py);
      m.girar(r.contrario);
      expect(m.yo.px, closeTo(antes.$1, 1e-9));
      expect(m.yo.py, closeTo(antes.$2, 1e-9));
      m.avanza(0.05);
      final dx = (m.yo.px - 9).abs() + (m.yo.py - 5).abs();
      expect(dx, lessThan((antes.$1 - 9).abs() + (antes.$2 - 5).abs()));
    });

    test('los destripes aparecen de uno en uno, lejos, y antes se anuncian', () {
      final m = Motor(semilla: 1);
      _pasa(m, 1.9);
      expect(m.destripes, isEmpty, reason: 'una sesión empieza despejada');
      _pasa(m, 0.2);
      expect(m.destripes, hasLength(1));
      final c = m.destripes.single;
      expect(m.lab.abierta(c.x, c.y), isTrue);
      expect((c.x - 9).abs() + (c.y - 5).abs(),
          greaterThanOrEqualTo(Motor.lejos));
      expect(c.nace, greaterThan(0));
      final donde = (c.px, c.py);
      _pasa(m, Motor.anuncio - 0.3);
      expect((c.px, c.py), donde, reason: 'anunciándose no se mueve');
      _pasa(m, 0.5);
      expect((c.px, c.py), isNot(donde));
      // El segundo tarda lo suyo; nunca hay más de los de la sesión.
      _pasa(m, m.cadaCuanto - 1.5);
      expect(m.destripes, hasLength(1));
      m.hielo = 0;
      for (var i = 0; i < 40 && m.fase == Fase.jugando; i++) {
        for (final c in m.destripes) {
          c.a(1, 1); // lejos del acomodador
        }
        _pasa(m, 0.5);
      }
      expect(m.destripes, hasLength(m.cuantosDestripes));
    });

    test('dónde aparecen depende de la semilla: no salen siempre del mismo sitio',
        () {
      (int, int) primero(int semilla) {
        final m = Motor(semilla: semilla);
        _pasa(m, 2.1);
        return (m.destripes.single.x, m.destripes.single.y);
      }

      expect(primero(3), primero(3));
      expect({for (var s = 0; s < 12; s++) primero(s)}.length, greaterThan(6),
          reason: 'no salen siempre de los mismos sitios');
    });

    test('un destripe anunciándose no alcanza', () {
      final m = Motor(semilla: 1);
      _pasa(m, 2.1);
      m.destripes.single.a(m.yo.x, m.yo.y);
      _pasa(m, Motor.anuncio - 0.3);
      expect(m.fase, Fase.jugando);
      expect(m.pilas, 3);
    });

    test('un silencio congela los destripes unos segundos y se gasta', () {
      final m = Motor(semilla: 1);
      _pasa(m, 2.1 + Motor.anuncio + 0.3);
      m.destripes.single.a(1, 1);
      _pasa(m, 0.1);
      final donde = [for (final c in m.destripes) (c.px, c.py)];
      expect(m.callar(), isTrue);
      expect(m.silencios, 0);
      _pasa(m, Motor.hieloSilencio - 0.1);
      expect([for (final c in m.destripes) (c.px, c.py)], donde);
      _pasa(m, 0.5);
      expect([for (final c in m.destripes) (c.px, c.py)], isNot(donde));
      expect(m.callar(), isFalse, reason: 'no queda ninguno');
    });

    test('recoger un silencio lo suma, hasta tres; lleno, se gasta en el acto',
        () {
      final m = Motor(semilla: 1)..silencios = 2;
      final i = m.marcos.indexOf(Marco.silencio);
      final x = i % m.lab.ancho, y = i ~/ m.lab.ancho;
      final r = m.lab.salidas(x, y).first;
      m.yo.a(x + r.dx, y + r.dy);
      m.girar(r.contrario);
      m.avanza(0.25);
      expect(m.silencios, 3);
      expect(m.marcos[i], Marco.nada);
      expect(m.hielo, 0);

      final j = m.marcos.indexOf(Marco.silencio);
      final x2 = j % m.lab.ancho, y2 = j ~/ m.lab.ancho;
      final r2 = m.lab.salidas(x2, y2).first;
      m.yo.a(x2 + r2.dx, y2 + r2.dy);
      m.girar(r2.contrario);
      m.avanza(0.25);
      expect(m.silencios, 3);
      expect(m.hielo, greaterThan(0));
    });

    test('un destripe que te alcanza quita una pila y la cadencia, y despeja las pistas',
        () {
      final m = Motor(semilla: 1)..cadencia = 4;
      _pasa(m, 2.1 + Motor.anuncio);
      final donde = (m.yo.x, m.yo.y);
      m.destripes.single.a(m.yo.x, m.yo.y);
      m.avanza(Motor.paso);
      expect(m.fase, Fase.destripado);
      expect(m.pilas, 2);
      expect(m.cadencia, 1);
      expect(m.limpio, isFalse);
      // Mientras carga, nadie se mueve ni responde.
      m.girar(Rumbo.arriba);
      expect(m.callar(), isFalse);
      _pasa(m, Motor.esperaDestripe + 0.05);
      expect(m.fase, Fase.jugando);
      expect((m.yo.x, m.yo.y), donde, reason: 'sigues donde estabas');
      expect(m.destripes, isEmpty);
      _pasa(m, 1.5);
      expect(m.destripes, isEmpty, reason: 'un respiro antes del siguiente');
    });

    test('congelados no alcanzan', () {
      final m = Motor(semilla: 1);
      _pasa(m, 2.1 + Motor.anuncio);
      m.hielo = 2;
      m.destripes.single.a(m.yo.x, m.yo.y);
      _pasa(m, 1);
      expect(m.fase, Fase.jugando);
      expect(m.pilas, 3);
    });

    test('sin pilas, se acabó: el motor ya no cambia', () {
      final m = Motor(semilla: 1);
      for (var i = 0; i < 3; i++) {
        _pasa(m, 2.1 + Motor.anuncio);
        m.destripes.first.a(m.yo.x, m.yo.y);
        m.avanza(Motor.paso);
        _pasa(m, Motor.esperaDestripe + 0.05);
      }
      expect(m.pilas, 0);
      expect(m.fase, Fase.fin);
      final puntos = m.puntos, reloj = m.reloj;
      m.girar(Rumbo.arriba);
      _pasa(m, 5);
      expect(m.callar(), isFalse);
      expect((m.puntos, m.reloj, m.fase), (puntos, reloj, Fase.fin));
    });

    test('con todas las entradas, sala acomodada y empieza la siguiente sesión', () {
      final m = Motor(semilla: 5, titulos: ['Uno', 'Dos']);
      _recogeTodo(m);
      expect(m.fase, Fase.acomodada);
      expect(m.quedan, 0);
      final version = m.versionNivel;
      _pasa(m, Motor.esperaAcomodada + 0.05);
      expect(m.fase, Fase.jugando);
      expect(m.nivel, 2);
      expect(m.titulo, 'Dos');
      expect(m.versionNivel, version + 1);
      expect(m.quedan, greaterThan(60));
      expect(m.destripes, isEmpty);
      expect(m.cadencia, Motor.cadenciaMax,
          reason: 'la cadencia se conserva de una sesión a otra');
    });

    test('una sesión sin destripes devuelve una pila; con destripes, no', () {
      final limpio = Motor(semilla: 5)..pilas = 1;
      _recogeTodo(limpio);
      expect(limpio.fase, Fase.acomodada);
      expect(limpio.pilas, 2);

      final lleno = Motor(semilla: 5);
      _recogeTodo(lleno);
      expect(lleno.pilas, Motor.pilasMax, reason: 'nunca más de tres');

      final sucio = Motor(semilla: 5)
        ..pilas = 1
        ..limpio = false;
      _recogeTodo(sucio);
      expect(sucio.fase, Fase.acomodada);
      expect(sucio.pilas, 1);
      expect(limpio.puntos - sucio.puntos, Motor.premioLimpio);
    });

    test('cada sesión aprieta a su manera: más destripes, antes y más rápidos',
        () {
      final m = Motor(semilla: 1);
      expect((m.cuantosDestripes, m.velocidadDestripes, m.cadaCuanto), (2, 3.1, 7));
      m.nivel = 3;
      expect(m.cuantosDestripes, 3);
      expect(m.cadaCuanto, closeTo(5.8, 1e-9));
      m.nivel = 40;
      expect(m.cuantosDestripes, 5);
      expect(m.velocidadDestripes, 4.7);
      expect(m.cadaCuanto, 2.8);
      expect(m.velocidadDestripes, lessThan(Motor.velocidad),
          reason: 'siempre se puede escapar corriendo');
    });

    test('misma semilla y mismas órdenes: misma partida', () {
      String juega() {
        final m = Motor(semilla: 42, titulos: ['Prueba']);
        for (var i = 0; i < 900; i++) {
          if (i % 37 == 0) m.girar(Rumbo.values[(i ~/ 37) % 4]);
          if (i == 500) m.callar();
          m.avanza(1 / 60);
        }
        return '${m.puntos} ${m.yo.px} ${m.yo.py} '
            '${[for (final c in m.destripes) (c.px, c.py)]} ${m.pilas}';
      }

      expect(juega(), juega());
    });

    test('un fotograma lento no deja que nadie atraviese a nadie', () {
      // Cabezal y destripe frente a frente en un pasillo: con un paso de 250 ms
      // (4 fotogramas por segundo) se encuentran igual.
      final m = Motor(semilla: 1);
      _pasa(m, 2.1 + Motor.anuncio);
      final r = m.lab.salidas(m.yo.x, m.yo.y).first;
      final x = m.yo.x + r.dx * 2, y = m.yo.y + r.dy * 2;
      if (!m.lab.abierta(x, y)) return;
      m.destripes.first
        ..a(x, y)
        ..rumbo = r.contrario;
      m.girar(r);
      m.avanza(0.25);
      expect(m.fase, Fase.destripado);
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
