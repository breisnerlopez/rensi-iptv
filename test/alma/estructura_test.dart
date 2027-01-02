// «No se carga nada hasta abrir», por estructura: quién puede importar qué de
// `lib/alma/`. Las reglas están en `estructura.dart`; aquí se aplican al
// proyecto y se comprueba, con un proyecto de mentira, que muerden.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'estructura.dart';

void main() {
  test('lib/ cumple las reglas de «Detalles con alma»', () {
    final g = Grafo(Directory.current.path);
    expect(g.fuentes, contains(puerta));
    expect(g.imports['lib/screens/settings/registry/external_entries.dart'],
        contains(puerta),
        reason: 'el grafo no está resolviendo los imports');
    final f = faltas(g);
    expect(f, isEmpty, reason: f.join('\n'));
    // La lectura del arranque entra por la puerta pequeña, y esta no llega al
    // filtro de Inicio ni a la base de datos.
    expect(g.imports['lib/design/rensi_display.dart'], contains(puertaArranque));
    final ligera = g.alcance([puertaArranque]);
    expect(ligera, contains('lib/alma/interruptores.dart'));
    expect(ligera, isNot(contains('lib/services/home_filter.dart')));
    expect(ligera.where((f) => f.startsWith('lib/database/')), isEmpty);
  });

  test('el reproductor y el arranque no alcanzan ningún juego', () {
    final g = Grafo(Directory.current.path);
    final todo = g.alcance([
      ...arranque,
      'lib/widgets/player_widget.dart',
    ], sinCruzar: {sala});
    expect(todo.length, greaterThan(200),
        reason: 'el recorrido de imports se quedó corto');
    expect(todo.where(esJuego), isEmpty);
  });

  group('las reglas muerden', () {
    late Directory tmp;

    setUp(() => tmp = Directory.systemTemp.createTempSync('alma_estructura'));
    tearDown(() => tmp.deleteSync(recursive: true));

    List<String> con(Map<String, String> archivos) {
      final base = {
        'lib/main.dart': "import 'package:rensi_iptv/pantalla.dart';",
        'lib/pantalla.dart': "import 'package:rensi_iptv/alma/alma.dart';",
        'lib/alma/alma.dart': "export 'interruptores.dart';",
        'lib/alma/interruptores.dart': 'class AlmaSwitches {}',
        ...archivos,
      };
      base.forEach((ruta, texto) {
        File('${tmp.path}/$ruta')
          ..createSync(recursive: true)
          ..writeAsStringSync(texto);
      });
      return faltas(Grafo(tmp.path));
    }

    test('un proyecto en regla no da faltas', () {
      expect(
          con({
            'lib/alma/sala.dart': "import 'juegos/orden/orden.dart';",
            'lib/alma/juegos/orden/orden.dart':
                "import 'dart:async';\nclass JuegoOrden extends StatefulWidget "
                    '{ Timer? t; }',
            'lib/acerca.dart': "import 'package:rensi_iptv/alma/alma.dart';",
          }),
          isEmpty);
    });

    test('importar un archivo interno de lib/alma desde fuera', () {
      expect(
          con({'lib/otra.dart': "import 'alma/interruptores.dart';"}).single,
          contains('solo se importa'));
    });

    test('la puerta que importa un juego', () {
      final f = con({
        'lib/alma/alma.dart': "export 'juegos/orden/orden.dart';",
        'lib/alma/juegos/orden/orden.dart': '',
      });
      expect(f.join('\n'), contains('un juego solo lo nombra'));
      expect(f.join('\n'), contains('se alcanza desde el arranque'));
    });

    test('la sala importada desde fuera de Ajustes, o desde la fachada', () {
      final f = con({
        'lib/alma/sala.dart': '',
        'lib/otra.dart': "import 'package:rensi_iptv/alma/sala.dart';",
        'lib/alma/alma.dart':
            "export 'interruptores.dart';\nexport 'sala.dart';",
      }).join('\n');
      expect(f, contains('lib/otra.dart importa lib/alma/sala.dart: la sala '
          'solo se abre desde Ajustes'));
      expect(f, contains('lib/alma/alma.dart importa lib/alma/sala.dart'));
    });

    test('la sala importada desde Ajustes está en regla', () {
      expect(
          con({
            'lib/alma/sala.dart': '',
            'lib/screens/settings/version.dart':
                "import 'package:rensi_iptv/alma/sala.dart';",
          }),
          isEmpty);
    });

    test('«Tu año» o su historial importados desde Inicio', () {
      final f = con({
        'lib/screens/alma/tu_anio_screen.dart':
            "import 'package:rensi_iptv/services/alma_recuerdos.dart';",
        'lib/services/alma_recuerdos.dart': '',
        'lib/navigation/home/home_tv.dart':
            "import 'package:rensi_iptv/screens/alma/tu_anio_screen.dart';\n"
                "import 'package:rensi_iptv/services/alma_recuerdos.dart';",
      }).join('\n');
      expect(f, contains('lib/navigation/home/home_tv.dart importa '
          'lib/screens/alma/tu_anio_screen.dart: «Tu año»'));
      expect(f, contains('lib/navigation/home/home_tv.dart importa '
          'lib/services/alma_recuerdos.dart: «Tu año»'));
      expect(f, contains('se alcanza desde el reproductor, Inicio o la '
          'fachada sin pasar por Ajustes'));
    });

    test('Inicio que llega a la sala a través de otra pantalla', () {
      final f = con({
        'lib/navigation/home/home_tv.dart':
            "import 'package:rensi_iptv/atajo.dart';",
        'lib/atajo.dart': "import 'package:rensi_iptv/alma/sala.dart';",
        'lib/alma/sala.dart': "import 'juegos/orden/orden.dart';",
        'lib/alma/juegos/orden/orden.dart': '',
      }).join('\n');
      expect(f, contains('lib/alma/sala.dart se alcanza desde el reproductor, '
          'Inicio o la fachada sin pasar por Ajustes'));
    });

    test('un juego importado desde el reproductor', () {
      final f = con({
        'lib/widgets/player/pausa.dart':
            "import '../../alma/juegos/orden/orden.dart';",
        'lib/alma/juegos/orden/orden.dart': '',
      });
      expect(f.join('\n'), contains('un juego solo lo nombra'));
    });

    test('el arranque que nombra alma', () {
      expect(
          con({
            'lib/main.dart': "import 'package:rensi_iptv/alma/alma.dart';\n"
                'void main() { AlmaSwitches.read(); }',
          }).join('\n'),
          contains('nada de esto se prepara al arrancar'));
    });

    test('el arranque que importa la fachada entera', () {
      final f = con({
        'lib/design/pantalla.dart': "import 'package:rensi_iptv/alma/alma.dart';",
      }).join('\n');
      expect(f, contains('el arranque solo importa lib/alma/arranque.dart'));
    });

    test('una pantalla que usa la puerta pequeña', () {
      final f = con({
        'lib/alma/arranque.dart': "export 'interruptores.dart';",
        'lib/otra.dart': "import 'package:rensi_iptv/alma/arranque.dart';",
      }).join('\n');
      expect(f, contains('la puerta pequeña es solo para el arranque'));
    });

    test('la puerta pequeña que engorda', () {
      final f = con({
        'lib/alma/arranque.dart':
            "export 'interruptores.dart';\nexport 'fondo_seguro.dart';",
        'lib/alma/fondo_seguro.dart':
            "import 'package:rensi_iptv/services/home_filter.dart';",
        'lib/services/home_filter.dart': '',
        'lib/design/pantalla.dart':
            "import 'package:rensi_iptv/alma/arranque.dart';",
      }).join('\n');
      expect(f, contains('lib/alma/arranque.dart alcanza lib/alma/fondo_seguro.dart'));
      expect(f, contains('lib/alma/arranque.dart alcanza lib/services/home_filter.dart'));
    });

    test('el arranque que importa la sala o un juego', () {
      final f = con({
        'lib/main.dart': "import 'package:rensi_iptv/sala_de_atras.dart';\n"
            "import 'alma/sala.dart';\nimport 'alma/juegos/orden/orden.dart';",
        'lib/sala_de_atras.dart': '',
        'lib/alma/sala.dart': '',
        'lib/alma/juegos/orden/orden.dart': '',
      }).join('\n');
      expect(f, contains('lib/main.dart importa lib/alma/sala.dart: el arranque'));
      expect(f, contains('lib/main.dart importa lib/alma/juegos/orden/orden.dart: '
          'el arranque'));
    });

    test('un temporizador, un oyente o un recurso en un detalle', () {
      for (final codigo in [
        "import 'dart:async';\nfinal t = Timer.periodic(d, f);",
        'void f() { AppLock.locked.addListener(g); }',
        "final i = Image.asset('assets/alma.png');",
        "import 'dart:io';",
        'class X extends State with SingleTickerProviderStateMixin {}',
        'Widget f() => ValueListenableBuilder(valueListenable: v, builder: b);',
        'Widget f() => ListenableBuilder(listenable: v, builder: b);',
        'Widget f() => StreamBuilder(stream: s, builder: b);',
        'Widget f() => FutureBuilder(future: s, builder: b);',
        'Widget f() => AnimatedOpacity(opacity: 1, duration: d);',
        'Widget f() => AnimatedSwitcher(duration: d);',
        'Widget f() => TweenAnimationBuilder(tween: t, duration: d);',
        'class X extends State with WidgetsBindingObserver {}',
        'final ahora = DateTime.now();',
      ]) {
        expect(con({'lib/alma/hechos.dart': codigo}).join('\n'),
            contains('funciones puras'),
            reason: codigo);
      }
      // En un comentario no cuenta.
      expect(con({'lib/alma/hechos.dart': '// sin Timer ni dart:io'}), isEmpty);
    });

    test('un widget de juego sin el prefijo Juego', () {
      expect(
          con({
            'lib/alma/juegos/orden/orden.dart':
                'class Tablero extends StatelessWidget {}',
          }).single,
          contains('debe llamarse Juego'));
    });
  });
}
