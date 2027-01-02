/// «El Acomodador»: las reglas, sin pantalla. Ni widgets, ni reloj, ni azar
/// sin semilla. Quien lo mueve le dice cuánto tiempo ha pasado
/// ([Motor.avanza]); con la misma semilla y las mismas órdenes, la partida es
/// la misma (así se prueba).
///
/// El juego: eres el acomodador de una sala a oscuras, con tu linterna, y
/// recorres los pasillos recogiendo las entradas de la sesión (cada una lleva
/// una letra del título que se proyecta). Cuantas más recoges seguidas, más
/// sube la CADENCIA (×1 a ×5) y más vale cada una. De vez en cuando entra en
/// la sala un Destripe, de los que cuentan el final: primero se anuncia,
/// luego te persigue. Si te alcanza, la linterna pierde una pila y tú la
/// cadencia, y la sala se despeja. Un «¡silencio!» (OK) los deja callados y
/// quietos unos segundos. Con todas las entradas, la sala queda acomodada; si
/// fue sin un solo destripe, recuperas una pila. Sin pilas, se acabó.
///
/// Diferencias con el diseño de producto («El Acomodador», C2): aquel es por
/// turnos, con niebla y entradas en orden de visionado; este es en tiempo
/// real y se recoge todo. Ver `docs/dev/detalles-con-alma.md`.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart' show StringCharacters;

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

  /// Un destripe recién aparecido: segundos que le quedan de anunciarse. Mientras
  /// tanto no se mueve ni alcanza a nadie.
  double nace = 0;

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

  /// Te alcanzó un destripe: un momento de carga antes de seguir.
  destripado,

  /// Nivel completo: un momento antes del siguiente.
  acomodada,

  /// Sin pilas.
  fin,
}

/// Qué hay en una casilla.
enum Marco { nada, entrada, silencio }

class Motor {
  Motor({required int semilla, List<String> titulos = const []})
      : _semilla = semilla,
        _azar = math.Random(semilla),
        _titulos = [
          for (final t in titulos)
            if (letrasDe(t).isNotEmpty) t.trim(),
        ] {
    _nivelNuevo();
  }

  // --- Las reglas, en cifras ------------------------------------------------

  static const int pilasMax = 3, silenciosMax = 3, cadenciaMax = 5;

  /// Fotogramas seguidos (sin que te alcance un destripe) que suben la cadencia.
  static const int rachaPorCadencia = 12;

  /// Una sesión acomodada vale esto por su número; sin un solo destripe, además
  /// [premioLimpio] y una pila.
  static const int premioSesion = 25, premioLimpio = 60;

  static const double hieloSilencio = 4;
  static const double esperaDestripe = 1.2, esperaAcomodada = 1.8;

  /// Lo que tarda en anunciarse un destripe antes de moverse.
  static const double anuncio = 1.2;

  /// Un destripe nunca aparece más cerca que esto del acomodador (en casillas).
  static const int lejos = 6;

  /// Más cerca que esto, un destripe te alcanza (en casillas).
  static const double alcance = 0.6;

  /// Paso máximo de la simulación: lo que tarde un fotograma se parte en
  /// trozos así, para que nadie atraviese a nadie.
  static const double paso = 1 / 60;

  /// Casillas por segundo.
  static const double velocidad = 5.2;
  double get velocidadDestripes => math.min(3.1 + 0.19 * (nivel - 1), 4.7);

  /// Cuántos destripes llega a haber a la vez en este sesión.
  int get cuantosDestripes => math.min(2 + nivel ~/ 3, 5);

  /// Cada cuánto aparece uno nuevo.
  double get cadaCuanto => math.max(7 - 0.6 * (nivel - 1), 2.8);
  static const List<double> _punteria = [0.7, 0.4, 0.55, 0.3, 0.65];

  /// Los sesiones de quien no tiene historial (o no quiere que se nombre).
  static const List<String> neutros = [
    'RENSI', 'PLAY', 'PIXEL', 'STEREO', 'ZOOM', 'FOCUS', 'TRAILER', 'CINEMA',
  ];

  // --- Estado ---------------------------------------------------------------

  final int _semilla;
  final math.Random _azar;
  final List<String> _titulos;

  int nivel = 1, puntos = 0, pilas = pilasMax, silencios = 1;

  /// Lo que vale ahora cada entrada (×1 a ×[cadenciaMax]).
  int cadencia = 1;
  int _racha = 0;
  Fase fase = Fase.jugando;

  /// Segundos que quedan de [Fase.destripado] o de [Fase.acomodada].
  double espera = 0;

  /// Segundos que los destripes siguen congelados.
  double hielo = 0;

  /// Segundos hasta que aparezca el próximo destripe.
  double proximo = 0;

  /// Segundos jugados (para animar sin otro reloj).
  double reloj = 0;

  /// No te ha alcanzado ningún destripe en este sesión.
  bool limpio = true;

  late Laberinto lab;
  late List<Marco> marcos;

  /// La letra de cada casilla con entrada.
  late List<String> letras;
  int quedan = 0;

  late Actor yo;
  final List<Actor> destripes = [];

  /// Hacia dónde mira el acomodador (lo último hacia donde se movió).
  Rumbo mira = Rumbo.derecha;
  Rumbo? _quiere;

  /// Suben cuando cambia lo que pinta cada capa: los pasillos y las entradas.
  int versionNivel = 0, versionMarcos = 0;

  String get titulo {
    final de = _titulos.isEmpty ? neutros : _titulos;
    return de[(nivel - 1) % de.length];
  }

  /// Las letras de un título, una por grafema (una letra con sus marcas es
  /// una sola: vale para el hindi, el árabe o un emoji compuesto). Fuera
  /// espacios, puntuación y símbolos.
  static List<String> letrasDe(String titulo) => [
        for (final g in titulo.characters)
          if (_esLetra(g.runes.first)) g.toUpperCase(),
      ];

  static bool _esLetra(int r) {
    if (r < 0x80) {
      return (r >= 0x30 && r <= 0x39) ||
          (r >= 0x41 && r <= 0x5A) ||
          (r >= 0x61 && r <= 0x7A);
    }
    // Fuera de ASCII: letras de cualquier alfabeto. No abren grafema las
    // marcas combinantes (latinas, árabes, hebreas, índicas), ni cuentan la
    // puntuación y los símbolos.
    if (r < 0xC0 || r == 0xD7 || r == 0xF7) return false;
    if (r >= 0x300 && r <= 0x36F) return false;
    if (r >= 0x2000 && r <= 0x2BFF) return false;
    if (r >= 0x3000 && r <= 0x303F) return false;
    if (r >= 0xFE00 && r <= 0xFE6F) return false;
    if (r >= 0xFF00 && r <= 0xFF0F) return false;
    return true;
  }

  void _nivelNuevo() {
    lab = Laberinto.generar(_semilla + nivel * 7919);
    final letrasTitulo = letrasDe(titulo);
    final n = lab.ancho * lab.alto;
    marcos = List<Marco>.filled(n, Marco.nada);
    letras = List<String>.filled(n, '');
    // Se sale del centro de las pistas.
    final sx = (lab.ancho ~/ 4) * 2 + 1, sy = (lab.alto ~/ 4) * 2 + 1;
    final abiertas = <int>[];
    for (var i = 0; i < n; i++) {
      final x = i % lab.ancho, y = i ~/ lab.ancho;
      if (lab.abierta(x, y) && !(x == sx && y == sy)) abiertas.add(i);
    }
    // Dos silencios por sesión, donde caigan, lejos de la salida.
    final paraBufer = [
      for (final i in abiertas)
        if ((i % lab.ancho - sx).abs() + (i ~/ lab.ancho - sy).abs() >= lejos)
          i,
    ];
    for (var k = 0; k < 2 && paraBufer.isNotEmpty; k++) {
      marcos[paraBufer.removeAt(_azar.nextInt(paraBufer.length))] =
          Marco.silencio;
    }
    quedan = 0;
    for (final i in abiertas) {
      if (marcos[i] == Marco.silencio) continue;
      marcos[i] = Marco.entrada;
      letras[i] = letrasTitulo[quedan++ % letrasTitulo.length];
    }
    yo = Actor(sx, sy);
    destripes.clear();
    _quiere = null;
    limpio = true;
    hielo = 0;
    proximo = 2;
    fase = Fase.jugando;
    versionNivel++;
    versionMarcos++;
  }

  /// Aparece un destripe, anunciándose, lejos del acomodador.
  void _aparece() {
    final px = yo.px.round(), py = yo.py.round();
    final sitios = <int>[];
    for (var y = 0; y < lab.alto; y++) {
      for (var x = 0; x < lab.ancho; x++) {
        if (lab.abierta(x, y) && (x - px).abs() + (y - py).abs() >= lejos) {
          sitios.add(y * lab.ancho + x);
        }
      }
    }
    if (sitios.isEmpty) return;
    final i = sitios[_azar.nextInt(sitios.length)];
    destripes.add(Actor(i % lab.ancho, i ~/ lab.ancho)..nace = anuncio);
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

  /// OK: gasta un silencio y congela los destripes. Falso si no queda ninguno.
  bool callar() {
    if (fase != Fase.jugando || silencios <= 0) return false;
    silencios--;
    hielo = hieloSilencio;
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
    if (fase == Fase.destripado) {
      espera -= h;
      if (espera <= 0) {
        // Las pistas se despejan y sigues donde estabas.
        destripes.clear();
        proximo = 2;
        fase = pilas <= 0 ? Fase.fin : Fase.jugando;
      }
      return;
    }
    if (fase == Fase.acomodada) {
      espera -= h;
      if (espera <= 0) {
        nivel++;
        _nivelNuevo();
      }
      return;
    }
    _mover(yo, velocidad * h, _rumboMio, _llego);
    mira = yo.rumbo ?? mira;
    if (fase != Fase.jugando) return;
    if (hielo > 0) {
      hielo = math.max(0, hielo - h);
      return;
    }
    proximo -= h;
    if (proximo <= 0 && destripes.length < cuantosDestripes) {
      _aparece();
      proximo = cadaCuanto;
    }
    final v = velocidadDestripes * h;
    for (final (i, c) in destripes.indexed) {
      if (c.nace > 0) {
        c.nace -= h;
        continue;
      }
      _mover(c, v, (a) => _rumboDestripe(a, _punteria[i % _punteria.length]), null);
      final dx = c.px - yo.px, dy = c.py - yo.py;
      if (dx * dx + dy * dy < alcance * alcance) {
        pilas--;
        limpio = false;
        cadencia = 1;
        _racha = 0;
        fase = Fase.destripado;
        espera = esperaDestripe;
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

  Rumbo? _rumboDestripe(Actor a, double punteria) {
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
    final que = marcos[i];
    if (que == Marco.nada) return;
    if (que == Marco.entrada) {
      // Cada entrada vale la cadencia, que sube con la racha.
      puntos += cadencia;
      quedan--;
      if (++_racha % rachaPorCadencia == 0 && cadencia < cadenciaMax) {
        cadencia++;
      }
    } else if (silencios < silenciosMax) {
      silencios++;
    } else {
      // Con la reserva llena, el silencio se gasta en el acto.
      hielo = hieloSilencio;
    }
    marcos[i] = Marco.nada;
    versionMarcos++;
    if (quedan <= 0) {
      puntos += premioSesion * nivel;
      if (limpio) {
        puntos += premioLimpio;
        if (pilas < pilasMax) pilas++;
      }
      fase = Fase.acomodada;
      espera = esperaAcomodada;
    }
  }
}
