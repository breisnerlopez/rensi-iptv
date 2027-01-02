/// «Sin cortes»: las reglas, sin pantalla. Dart puro: ni widgets, ni reloj, ni
/// azar sin semilla. Quien lo mueve le dice cuánto tiempo ha pasado
/// ([Motor.avanza]); con la misma semilla y las mismas órdenes, la partida es
/// la misma (así se prueba).
///
/// El juego: eres el cabezal de reproducción y recorres las pistas de un
/// laberinto recogiendo los fotogramas de un título de tu historial (cada uno
/// lleva una letra suya). Por las pistas rondan los «cortes», ruedas de carga
/// que te quitan señal si te alcanzan. Un búfer (OK) los congela unos
/// segundos. Con todos los fotogramas, el título queda montado y empieza el
/// siguiente, un poco más rápido. Sin señal, se acabó.
library;

import 'dart:math' as math;

enum Rumbo {
  arriba(0, -1),
  abajo(0, 1),
  izquierda(-1, 0),
  derecha(1, 0);

  const Rumbo(this.dx, this.dy);
  final int dx, dy;

  Rumbo get contrario => switch (this) {
        arriba => abajo,
        abajo => arriba,
        izquierda => derecha,
        derecha => izquierda,
      };
}

/// Las pistas de un nivel: una rejilla de casillas abiertas o cerradas.
/// Generada con semilla, sin callejones sin salida (siempre hay por dónde
/// escapar). No copia ningún laberinto: cada nivel es distinto.
class Laberinto {
  Laberinto._(this.ancho, this.alto, this._abierta);

  /// [columnas] × [filas] cruces; la rejilla mide el doble más uno.
  factory Laberinto.generar(int semilla, {int columnas = 9, int filas = 5}) {
    final azar = math.Random(semilla);
    final ancho = columnas * 2 + 1, alto = filas * 2 + 1;
    final abierta = List<bool>.filled(ancho * alto, false);
    void abre(int x, int y) => abierta[y * ancho + x] = true;
    bool esta(int x, int y) => abierta[y * ancho + x];

    // Árbol por profundidad sobre los cruces…
    final visto = List<bool>.filled(columnas * filas, false);
    final pila = <(int, int)>[(columnas ~/ 2, filas - 1)];
    visto[(filas - 1) * columnas + columnas ~/ 2] = true;
    abre(pila.first.$1 * 2 + 1, pila.first.$2 * 2 + 1);
    while (pila.isNotEmpty) {
      final (cx, cy) = pila.last;
      final libres = [
        for (final r in Rumbo.values)
          if (cx + r.dx >= 0 &&
              cx + r.dx < columnas &&
              cy + r.dy >= 0 &&
              cy + r.dy < filas &&
              !visto[(cy + r.dy) * columnas + cx + r.dx])
            r,
      ];
      if (libres.isEmpty) {
        pila.removeLast();
        continue;
      }
      final r = libres[azar.nextInt(libres.length)];
      final nx = cx + r.dx, ny = cy + r.dy;
      visto[ny * columnas + nx] = true;
      abre(cx * 2 + 1 + r.dx, cy * 2 + 1 + r.dy);
      abre(nx * 2 + 1, ny * 2 + 1);
      pila.add((nx, ny));
    }
    // …y luego se abren los callejones y algún atajo más.
    for (var cy = 0; cy < filas; cy++) {
      for (var cx = 0; cx < columnas; cx++) {
        final x = cx * 2 + 1, y = cy * 2 + 1;
        final cerradas = [
          for (final r in Rumbo.values)
            if (cx + r.dx >= 0 &&
                cx + r.dx < columnas &&
                cy + r.dy >= 0 &&
                cy + r.dy < filas &&
                !esta(x + r.dx, y + r.dy))
              r,
        ];
        final salidas =
            Rumbo.values.where((r) => esta(x + r.dx, y + r.dy)).length;
        if (cerradas.isEmpty) continue;
        if (salidas <= 1 || azar.nextInt(9) == 0) {
          final r = cerradas[azar.nextInt(cerradas.length)];
          abre(x + r.dx, y + r.dy);
        }
      }
    }
    return Laberinto._(ancho, alto, abierta);
  }

  final int ancho, alto;
  final List<bool> _abierta;

  bool abierta(int x, int y) =>
      x >= 0 && x < ancho && y >= 0 && y < alto && _abierta[y * ancho + x];

  /// Por dónde se puede salir de una casilla.
  Iterable<Rumbo> salidas(int x, int y) =>
      Rumbo.values.where((r) => abierta(x + r.dx, y + r.dy));
}

/// Algo que se mueve por las pistas: está en ([x], [y]) y ha recorrido [t]
/// (de 0 a 1) del paso hacia [rumbo].
class Actor {
  Actor(this.x, this.y);
  int x, y;
  Rumbo? rumbo;
  double t = 0;

  double get px => x + (rumbo?.dx ?? 0) * t;
  double get py => y + (rumbo?.dy ?? 0) * t;

  void a(int nx, int ny) {
    x = nx;
    y = ny;
    rumbo = null;
    t = 0;
  }
}

enum Fase {
  /// En marcha.
  jugando,

  /// Te alcanzó un corte: un momento de carga antes de seguir.
  cortado,

  /// Nivel completo: un momento antes del siguiente.
  montada,

  /// Sin señal.
  fin,
}

/// Qué hay en una casilla.
enum Marco { nada, fotograma, bufer }

class Motor {
  Motor({required int semilla, List<String> titulos = const []})
      : _semilla = semilla,
        _azar = math.Random(semilla),
        _titulos = [
          for (final t in titulos)
            if (_letrasDe(t).isNotEmpty) t.trim(),
        ] {
    _nivelNuevo();
  }

  // --- Las reglas, en cifras ------------------------------------------------

  static const int senalMax = 3, bufersMax = 3;
  static const double hieloBufer = 4, hieloRespiro = 1.5;
  static const double esperaCorte = 1.2, esperaMontada = 1.8;
  static const int puntosFotograma = 10, puntosBufer = 50, puntosLimpio = 500;

  /// Más cerca que esto, un corte te alcanza (en casillas).
  static const double alcance = 0.6;

  /// Paso máximo de la simulación: lo que tarde un fotograma se parte en
  /// trozos así, para que nadie atraviese a nadie.
  static const double paso = 1 / 60;

  /// Casillas por segundo.
  static const double velocidad = 5.2;
  double get velocidadCortes => math.min(3.4 + 0.22 * (nivel - 1), 4.8);
  int get cuantosCortes => math.min(2 + (nivel - 1) ~/ 2, 4);
  static const List<double> _punteria = [0.75, 0.45, 0.6, 0.3];

  /// El título de quien aún no tiene historial (o no se puede nombrar).
  static const String sinTitulo = 'RENSI';

  // --- Estado ---------------------------------------------------------------

  final int _semilla;
  final math.Random _azar;
  final List<String> _titulos;

  int nivel = 1, puntos = 0, senal = senalMax, bufers = 1;
  Fase fase = Fase.jugando;

  /// Segundos que quedan de [Fase.cortado] o de [Fase.montada].
  double espera = 0;

  /// Segundos que los cortes siguen congelados.
  double hielo = hieloRespiro;

  /// Segundos jugados (para animar sin otro reloj).
  double reloj = 0;

  /// No te ha alcanzado ningún corte en este nivel.
  bool limpio = true;

  late Laberinto lab;
  late List<Marco> marcos;

  /// La letra de cada casilla con fotograma.
  late List<String> letras;
  int quedan = 0;

  late Actor yo;
  late List<Actor> cortes;

  /// Hacia dónde mira el cabezal (lo último hacia donde se movió).
  Rumbo mira = Rumbo.derecha;
  Rumbo? _quiere;

  /// Suben cuando cambia lo que pinta cada capa: las pistas y los fotogramas.
  int versionNivel = 0, versionMarcos = 0;

  String get titulo =>
      _titulos.isEmpty ? sinTitulo : _titulos[(nivel - 1) % _titulos.length];

  static List<String> _letrasDe(String titulo) => [
        for (final r in titulo.runes)
          if (_esLetra(r)) String.fromCharCode(r).toUpperCase(),
      ];

  static bool _esLetra(int r) {
    if (r < 0x30) return false; // espacios y puntuación
    if (r < 0x80) {
      return (r >= 0x30 && r <= 0x39) ||
          (r >= 0x41 && r <= 0x5A) ||
          (r >= 0x61 && r <= 0x7A);
    }
    // Fuera de ASCII: letras de cualquier alfabeto; no marcas ni símbolos.
    return r >= 0xC0 && !(r >= 0x2000 && r <= 0x2BFF) && r != 0xD7 && r != 0xF7;
  }

  (int, int) get _salida => ((lab.ancho ~/ 4) * 2 + 1, lab.alto - 2);

  List<(int, int)> get _esquinas => [
        (1, 1),
        (lab.ancho - 2, 1),
        (1, lab.alto - 2),
        (lab.ancho - 2, lab.alto - 2),
      ];

  void _nivelNuevo() {
    lab = Laberinto.generar(_semilla + nivel * 7919);
    final letrasTitulo = _letrasDe(titulo);
    marcos = List<Marco>.filled(lab.ancho * lab.alto, Marco.nada);
    letras = List<String>.filled(lab.ancho * lab.alto, '');
    final (sx, sy) = _salida;
    final medio = (lab.alto ~/ 4) * 2 + 1;
    quedan = 0;
    var n = 0;
    for (var y = 0; y < lab.alto; y++) {
      for (var x = 0; x < lab.ancho; x++) {
        if (!lab.abierta(x, y) || (x == sx && y == sy)) continue;
        final i = y * lab.ancho + x;
        if (y == medio && (x == 1 || x == lab.ancho - 2)) {
          marcos[i] = Marco.bufer;
          continue;
        }
        marcos[i] = Marco.fotograma;
        letras[i] = letrasTitulo[n++ % letrasTitulo.length];
        quedan++;
      }
    }
    yo = Actor(sx, sy);
    cortes = [
      for (final (x, y) in _esquinas.take(cuantosCortes)) Actor(x, y),
    ];
    _quiere = null;
    limpio = true;
    hielo = hieloRespiro;
    fase = Fase.jugando;
    versionNivel++;
    versionMarcos++;
  }

  void _aSusSitios() {
    final (sx, sy) = _salida;
    yo.a(sx, sy);
    for (final (i, (x, y)) in _esquinas.take(cortes.length).indexed) {
      cortes[i].a(x, y);
    }
    _quiere = null;
    hielo = hieloRespiro;
  }

  // --- Órdenes --------------------------------------------------------------

  /// Cruceta: hacia dónde quieres ir. Se recuerda hasta el próximo cruce; dar
  /// la vuelta es inmediato.
  void girar(Rumbo r) {
    if (fase != Fase.jugando) return;
    _quiere = r;
    final voy = yo.rumbo;
    if (voy != null && r == voy.contrario && yo.t > 0) {
      yo
        ..x += voy.dx
        ..y += voy.dy
        ..t = 1 - yo.t
        ..rumbo = r;
    }
  }

  /// OK: gasta un búfer y congela los cortes. Falso si no queda ninguno.
  bool usarBufer() {
    if (fase != Fase.jugando || bufers <= 0) return false;
    bufers--;
    hielo = hieloBufer;
    return true;
  }

  // --- El tiempo ------------------------------------------------------------

  /// Pasan [dt] segundos.
  void avanza(double dt) {
    if (!dt.isFinite || dt <= 0) return;
    var resto = math.min(dt, 0.25);
    while (resto > 0 && fase != Fase.fin) {
      final h = math.min(resto, paso);
      resto -= h;
      _paso(h);
    }
  }

  void _paso(double h) {
    reloj += h;
    switch (fase) {
      case Fase.fin:
        return;
      case Fase.cortado:
        espera -= h;
        if (espera <= 0) {
          if (senal <= 0) {
            fase = Fase.fin;
          } else {
            _aSusSitios();
            fase = Fase.jugando;
          }
        }
        return;
      case Fase.montada:
        espera -= h;
        if (espera <= 0) {
          nivel++;
          _nivelNuevo();
        }
        return;
      case Fase.jugando:
        break;
    }
    _mover(yo, velocidad * h, _rumboMio, _llego);
    mira = yo.rumbo ?? mira;
    if (fase != Fase.jugando) return;
    if (hielo > 0) {
      hielo = math.max(0, hielo - h);
      return;
    }
    final v = velocidadCortes * h;
    for (final (i, c) in cortes.indexed) {
      _mover(c, v, (a) => _rumboCorte(a, _punteria[i % _punteria.length]), null);
      final dx = c.px - yo.px, dy = c.py - yo.py;
      if (dx * dx + dy * dy < alcance * alcance) {
        senal--;
        limpio = false;
        fase = Fase.cortado;
        espera = esperaCorte;
        return;
      }
    }
  }

  void _mover(Actor a, double d, Rumbo? Function(Actor) elegir,
      void Function(Actor)? llegar) {
    while (d > 0) {
      a.rumbo ??= elegir(a);
      final r = a.rumbo;
      if (r == null) return;
      final falta = 1 - a.t;
      if (d < falta) {
        a.t += d;
        return;
      }
      d -= falta;
      a
        ..x += r.dx
        ..y += r.dy
        ..t = 0;
      llegar?.call(a);
      a.rumbo = elegir(a);
    }
  }

  Rumbo? _rumboMio(Actor a) {
    final q = _quiere;
    if (q != null && lab.abierta(a.x + q.dx, a.y + q.dy)) return q;
    final r = a.rumbo;
    if (r != null && lab.abierta(a.x + r.dx, a.y + r.dy)) return r;
    return null;
  }

  Rumbo? _rumboCorte(Actor a, double punteria) {
    var salidas = [
      for (final r in lab.salidas(a.x, a.y))
        if (r != a.rumbo?.contrario) r,
    ];
    if (salidas.isEmpty) salidas = lab.salidas(a.x, a.y).toList();
    if (salidas.isEmpty) return null;
    if (salidas.length == 1 || _azar.nextDouble() >= punteria) {
      return salidas[_azar.nextInt(salidas.length)];
    }
    Rumbo? mejor;
    var menos = double.infinity;
    for (final r in salidas) {
      final dx = a.x + r.dx - yo.px, dy = a.y + r.dy - yo.py;
      final d = dx * dx + dy * dy;
      if (d < menos) {
        menos = d;
        mejor = r;
      }
    }
    return mejor;
  }

  void _llego(Actor a) {
    final i = a.y * lab.ancho + a.x;
    switch (marcos[i]) {
      case Marco.nada:
        return;
      case Marco.fotograma:
        puntos += puntosFotograma;
        quedan--;
      case Marco.bufer:
        puntos += puntosBufer;
        if (bufers < bufersMax) bufers++;
    }
    marcos[i] = Marco.nada;
    versionMarcos++;
    if (quedan <= 0) {
      puntos += 200 + 100 * nivel + (limpio ? puntosLimpio : 0);
      fase = Fase.montada;
      espera = esperaMontada;
    }
  }
}
