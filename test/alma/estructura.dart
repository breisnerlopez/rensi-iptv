// El grafo de imports de `lib/`, para las reglas de estructura de «Detalles
// con alma». Sin dependencias: lee los archivos y resuelve `import`, `export`
// y `part` (también los condicionales) dentro del paquete.
import 'dart:io';

const paquete = 'package:rensi_iptv/';

final _directiva = RegExp(
    r'''^\s*(?:import|export|part)\s+(?!of\b)[^;]*;''',
    multiLine: true);
final _cadena = RegExp(r'''['"]([^'"]+)['"]''');

class Grafo {
  Grafo(this.raiz) {
    final lib = Directory('$raiz/lib');
    for (final f in lib.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final rel = f.path.substring(raiz.length + 1).replaceAll('\\', '/');
      final texto = f.readAsStringSync();
      fuentes[rel] = texto;
      imports[rel] = {
        for (final d in _directiva.allMatches(texto))
          for (final c in _cadena.allMatches(d[0]!))
            if (_resolver(rel, c[1]!) case final destino?) destino,
      };
    }
  }

  /// Carpeta del proyecto (la que contiene `lib/`).
  final String raiz;

  /// `lib/…` → su texto.
  final Map<String, String> fuentes = {};

  /// `lib/…` → los `lib/…` que nombra.
  final Map<String, Set<String>> imports = {};

  static String? _resolver(String desde, String uri) {
    if (uri.startsWith(paquete)) return 'lib/${uri.substring(paquete.length)}';
    if (uri.contains(':')) return null; // dart:, package: de otros
    return Uri.parse(desde).resolve(uri).path;
  }

  /// Todo lo que alcanza [desde] siguiendo imports, sin pasar por [sinCruzar].
  Set<String> alcance(Iterable<String> desde,
      {Set<String> sinCruzar = const {}}) {
    final vistos = <String>{}, cola = [...desde];
    while (cola.isNotEmpty) {
      final f = cola.removeLast();
      if (!vistos.add(f) || sinCruzar.contains(f)) continue;
      cola.addAll(imports[f] ?? const {});
    }
    return vistos;
  }
}

const puerta = 'lib/alma/alma.dart';

/// La puerta pequeña: solo los interruptores, para lo que corre antes del
/// primer fotograma.
const puertaArranque = 'lib/alma/arranque.dart';

/// Quién lee los interruptores al arrancar: importa la puerta pequeña, nunca
/// la fachada entera.
bool leeAlArrancar(String f) => f.startsWith('lib/design/');

/// Lo único que puede alcanzar la puerta pequeña: los interruptores, la
/// declaración de preferencias y los textos.
bool ligero(String f) =>
    f == puertaArranque ||
    f == 'lib/alma/interruptores.dart' ||
    f.startsWith('lib/repositories/prefs/') ||
    f.startsWith('lib/l10n/');

/// El único archivo que puede nombrar un juego: el constructor de la ruta de
/// la sala de atrás.
const sala = 'lib/alma/sala.dart';

/// Quién puede abrir la sala: solo Ajustes (la fila de la versión). Ni
/// `alma.dart` la exporta: quien importa la fachada no arrastra la sala.
bool abreLaSala(String f) => f.startsWith('lib/screens/settings/');

/// «Tu año» y la lectura del historial que comparten con el juego: solo se
/// abren desde Ajustes y desde la sala. Nada del arranque, de Inicio ni del
/// reproductor los nombra.
bool esRecuerdo(String f) =>
    f.startsWith('lib/screens/alma/') ||
    f == 'lib/services/alma_recuerdos.dart';

bool esDeAlma(String f) => f.startsWith('lib/alma/');
bool esJuego(String f) =>
    f.startsWith('lib/alma/juegos/') || f.startsWith('lib/alma/games/');

/// Archivos del arranque: no se tocan para esto.
const arranque = [
  'lib/main.dart',
  'lib/main_tv.dart',
  'lib/services/service_locator.dart',
];

/// Lo que no cabe en los cimientos ni en los detalles (todo `lib/alma/` menos
/// los juegos y la sala): temporizadores, motores de fotogramas, oyentes, E/S
/// y recursos.
final prohibido = RegExp(
    r'\bTimer\b|\bTicker\b|TickerProvider|AnimationController|'
    r'\.addListener\(|addPostFrameCallback|scheduleFrameCallback|'
    r'Future\.delayed|Stream(?:Controller|Subscription)\b|\.listen\(|'
    r'''rootBundle|AssetImage|Image\.(?:asset|network|file)|'''
    r'''dart:io|package:http|getIt<|SharedPreferences\.getInstance|'''
    // Lo que se suscribe o anima sin decirlo, y el reloj sin inyectar.
    r'(?:ValueListenable|Listenable|Stream|Future|TweenAnimation|Animated)'
    r'Builder\b|\bAnimated[A-Z]\w*|\bImplicitlyAnimatedWidget\b|'
    r'WidgetsBindingObserver|\.addObserver\(|DateTime\.now\(');

String sinComentarios(String dart) =>
    dart.replaceAll(RegExp(r'//[^\n]*'), '');

/// Las faltas de [g], una por línea. Vacío = todo en regla.
List<String> faltas(Grafo g) {
  final out = <String>[];
  for (final e in g.imports.entries) {
    final f = e.key;
    for (final d in e.value) {
      // 1. Una sola puerta.
      if (!esDeAlma(f) &&
          esDeAlma(d) &&
          d != puerta &&
          d != puertaArranque &&
          d != sala) {
        out.add('$f importa $d: desde fuera de lib/alma/ solo se importa '
            '$puerta');
      }
      // 1a. La sala solo se abre desde Ajustes.
      if (d == sala && !abreLaSala(f)) {
        out.add('$f importa $d: la sala solo se abre desde Ajustes');
      }
      // 1d. «Tu año» y su lectura del historial: solo desde Ajustes o la sala.
      if (esRecuerdo(d) && !esRecuerdo(f) && f != sala && !abreLaSala(f)) {
        out.add('$f importa $d: «Tu año» y su historial solo se abren desde '
            'Ajustes o la sala');
      }
      // 1b. Lo que corre antes del primer fotograma no arrastra la fachada.
      if (leeAlArrancar(f) && d == puerta) {
        out.add('$f importa $d: el arranque solo importa $puertaArranque');
      }
      if (d == puertaArranque && !leeAlArrancar(f)) {
        out.add('$f importa $d: la puerta pequeña es solo para el arranque; '
            'las pantallas importan $puerta');
      }
      // 2. Los juegos solo los nombra la sala.
      if (esJuego(d) && !esJuego(f) && f != sala) {
        out.add('$f importa $d: un juego solo lo nombra $sala');
      }
    }
  }
  // 1c. La puerta pequeña es pequeña de verdad: ni el filtro de Inicio, ni la
  //     base de datos, ni servicios, ni widgets.
  for (final f in g.alcance([puertaArranque]).where((f) => !ligero(f))) {
    out.add('$puertaArranque alcanza $f: solo interruptores y preferencias');
  }
  // 3. Ni el arranque, ni el reproductor, ni Inicio, ni la propia puerta
  //    llegan a un juego si no es cruzando la sala.
  final raices = [
    ...arranque,
    puerta,
    for (final f in g.fuentes.keys)
      if (f == 'lib/widgets/player_widget.dart' ||
          f.startsWith('lib/widgets/player/') ||
          f.startsWith('lib/playback/') ||
          f.startsWith('lib/navigation/home/'))
        f,
  ].where(g.fuentes.containsKey);
  for (final f in g.alcance(raices, sinCruzar: {sala}).where(esJuego)) {
    out.add('$f se alcanza desde el arranque, el reproductor o Inicio sin '
        'pasar por $sala');
  }
  // 3b. El reproductor, Inicio y la fachada no llegan a la sala ni a «Tu año»
  //     de ninguna manera: ni siquiera a través de otra pantalla que importen.
  final quietas = [
    puerta,
    for (final f in g.fuentes.keys)
      if (f == 'lib/widgets/player_widget.dart' ||
          f.startsWith('lib/widgets/player/') ||
          f.startsWith('lib/playback/') ||
          f.startsWith('lib/navigation/home/'))
        f,
  ].where(g.fuentes.containsKey);
  final entradas = {
    for (final f in g.fuentes.keys)
      if (abreLaSala(f)) f,
  };
  for (final f in g
      .alcance(quietas, sinCruzar: entradas)
      .where((f) => f == sala || esRecuerdo(f) || esJuego(f))) {
    out.add('$f se alcanza desde el reproductor, Inicio o la fachada sin '
        'pasar por Ajustes');
  }
  // 4. El arranque no sabe que esto existe.
  for (final f in arranque) {
    final texto = sinComentarios(g.fuentes[f] ?? '');
    if (RegExp(r'\balma', caseSensitive: false).hasMatch(texto)) {
      out.add('$f nombra «alma»: nada de esto se prepara al arrancar');
    }
    for (final d in g.imports[f] ?? const <String>{}) {
      if (d == sala || esJuego(d)) {
        out.add('$f importa $d: el arranque no importa la sala ni un juego');
      }
    }
  }
  // 5. Fuera de los juegos, nada de temporizadores, motores, oyentes, E/S ni
  //    recursos.
  for (final e in g.fuentes.entries) {
    if (!esDeAlma(e.key) || esJuego(e.key) || e.key == sala) continue;
    for (final m in prohibido.allMatches(sinComentarios(e.value))) {
      out.add('${e.key} usa «${m[0]}»: los detalles son funciones puras '
          '(docs/dev/detalles-con-alma.md)');
    }
  }
  // 6. Los widgets de un juego se llaman `Juego…`: así los reconoce
  //    `expectSinJuegos`.
  final clase = RegExp(
      r'class\s+(\w+)\s+extends\s+(?:Stateless|Stateful)Widget');
  for (final e in g.fuentes.entries) {
    if (!esJuego(e.key)) continue;
    for (final m in clase.allMatches(e.value)) {
      if (!m[1]!.startsWith('Juego') && !m[1]!.startsWith('_Juego')) {
        out.add('${e.key}: el widget ${m[1]} debe llamarse Juego…');
      }
    }
  }
  return out;
}
