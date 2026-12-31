import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/navigation/tv_nav_rail.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart'
    show PlayerDestination;
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player/player_app_links.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';

import 'nav_harness.dart';

/// Una sección de mentira: rejilla de 3×2 con claves `f:<sección>:<fila><col>`.
/// Con [layer] tiene además una capa que ATRÁS cierra.
class _Page extends StatefulWidget {
  const _Page(this.section, {this.pressed});
  final AppSection section;
  final List<String>? pressed;

  static bool layerOpen = false;

  /// Primer elemento de Material, como en Ajustes: a diferencia de
  /// `RensiFocusable`, se activa también con la tecla repetida.
  static bool material = false;
  static int inits = 0;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    _Page.inits++;
  }

  @override
  Widget build(BuildContext context) => SectionBack(
        onBack: () {
          if (!_Page.layerOpen) return false;
          _Page.layerOpen = false;
          return true;
        },
        child: Column(children: [
          if (_Page.material)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                autofocus: true,
                onPressed: () => widget.pressed?.add('material'),
                child: const Text('material'),
              ),
            ),
          for (var r = 0; r < 3; r++)
            Row(children: [
              for (var c = 0; c < 2; c++)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: RensiFocusable(
                    key: ValueKey('f:${widget.section.name}:$r$c'),
                    autofocus: !_Page.material && r == 0 && c == 0,
                    onPressed: () =>
                        widget.pressed?.add('${widget.section.name}$r$c'),
                    child: const SizedBox(width: 120, height: 60),
                  ),
                ),
            ]),
        ]),
      );
}

Widget _app({
  List<AppSection> sections = AppSection.values,
  AppSection initial = AppSection.home,
  List<String>? log,
  String name = 'Mi lista',
}) =>
    HomeShell(
      playlist: Playlist(
        id: 'p1',
        name: name,
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
      ),
      sections: sections,
      initialSection: initial,
      onSearch: () => log?.add('search'),
      onDownloads: () => log?.add('downloads'),
      pageBuilder: (_, s) => _Page(s, pressed: log),
    );

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  tearDown(tearDownHarness);

  group('raíl (TV 960×540)', () {
    setUp(() async {
      await setUpHarness();
      _Page.layerOpen = false;
      _Page.inits = 0;
    });

    testWidgets('orden del plan: Buscar, Inicio, Películas, Series, TV, Lista',
        (tester) async {
      await pumpAt(tester, _app(), tv960);
      final ys = [
        for (final n in [
          'source', 'search', 'home', 'movies', 'series', 'live', 'myList',
          'settings', //
        ])
          tester.getCenter(find.byKey(ValueKey('f:rail:$n'))).dy,
      ];
      expect(ys, orderedEquals([...ys]..sort()));
      expect(find.text('Explorar'), findsNothing);
      // Ajustes, anclado abajo y dentro de la zona segura.
      final settings =
          tester.getRect(find.byKey(const ValueKey('f:rail:settings')));
      expect(settings.bottom, closeTo(508, 1));
    });

    testWidgets('IZQUIERDA desde el borde entra por la sección ACTIVA',
        (tester) async {
      await pumpAt(tester, _app(initial: AppSection.series), tv960);
      expect(focusedKey(), 'f:series:00');
      await key(tester, kDown, times: 2);
      await key(tester, kRight);
      expect(focusedKey(), 'f:series:21');
      await key(tester, kLeft);
      expect(focusedKey(), 'f:series:20', reason: 'aún hay vecino a la izq.');
      await key(tester, kLeft);
      expect(focusedKey(), 'f:rail:series');
    });

    testWidgets('DERECHA vuelve al último elemento enfocado', (tester) async {
      await pumpAt(tester, _app(), tv960);
      await key(tester, kDown, times: 2);
      await key(tester, kLeft);
      await key(tester, kUp, times: 2); // pasearse no cambia nada
      await key(tester, kRight);
      expect(focusedKey(), 'f:home:20');
    });

    testWidgets('ABAJO en el último y ARRIBA en el primero no sacan el foco',
        (tester) async {
      await pumpAt(tester, _app(), tv960);
      await key(tester, kLeft);
      await key(tester, kDown, times: 12);
      expect(focusedKey(), 'f:rail:settings');
      await key(tester, kUp, times: 12);
      expect(focusedKey(), 'f:rail:source');
      await key(tester, kLeft);
      expect(focusedKey(), 'f:rail:source');
    });

    testWidgets('mover el foco por el raíl NO cambia de sección; OK sí',
        (tester) async {
      final log = <String>[];
      await pumpAt(tester, _app(log: log), tv960);
      await key(tester, kLeft);
      await key(tester, kDown);
      expect(focusedKey(), 'f:rail:movies');
      expect(shell(tester).current, AppSection.home);
      await key(tester, kOk);
      expect(shell(tester).current, AppSection.movies);
      expect(focusedKey(), 'f:movies:00',
          reason: 'OK lleva el foco al contenido');
      expect(log, isEmpty, reason: 'el mismo OK no pulsa la primera tarjeta');
    });

    testWidgets('OK mantenido en el raíl no pulsa el contenido',
        (tester) async {
      _Page.material = true;
      addTearDown(() => _Page.material = false);
      final log = <String>[];
      await pumpAt(tester, _app(log: log), tv960);
      await key(tester, kLeft);
      await key(tester, kDown);
      await tester.sendKeyDownEvent(kOk);
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(kOk);
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.sendKeyUpEvent(kOk);
      await tester.pump(const Duration(milliseconds: 700));
      expect(log, isEmpty);
    });

    testWidgets('cada sección conserva su estado y su foco', (tester) async {
      await pumpAt(tester, _app(), tv960);
      await key(tester, kDown);
      await key(tester, kRight);
      expect(focusedKey(), 'f:home:11');
      shell(tester).goTo(AppSection.live);
      await tester.pump(const Duration(milliseconds: 300));
      expect(focusedKey(), 'f:live:00');
      final built = _Page.inits;
      expect(built, 2, reason: 'solo se construyen las secciones visitadas');
      shell(tester).goTo(AppSection.home);
      await tester.pump(const Duration(milliseconds: 300));
      expect(focusedKey(), 'f:home:11');
      expect(_Page.inits, built, reason: 'volver no reconstruye la sección');
    });

    testWidgets('se despliega por encima: el contenido no se mueve',
        (tester) async {
      await pumpAt(tester, _app(), tv960);
      Rect rail() => tester.getRect(find.byType(TvNavRail));
      final before =
          tester.getRect(find.byKey(const ValueKey('f:home:00'))).left;
      expect(rail().width, TvNavRail.width);
      expect(find.text('Películas'), findsNothing);
      await key(tester, kLeft);
      expect(rail().width, TvNavRail.expandedWidth);
      expect(find.text('Películas'), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('f:home:00'))).left,
          before);
      await key(tester, kRight);
      expect(rail().width, TvNavRail.width);
    });

    testWidgets('los iconos caen dentro del margen del 5 %', (tester) async {
      for (final locale in const [Locale('es'), Locale('ar')]) {
        await pumpAt(tester, _app(), tv960, locale: locale);
        for (final open in [false, true]) {
          if (open) {
            await key(tester, locale.languageCode == 'ar' ? kRight : kLeft);
          }
          final marks = find.descendant(
              of: find.byType(TvNavRail), matching: find.byType(Icon));
          expect(marks, findsWidgets);
          for (final e in marks.evaluate()) {
            final r = tester.getRect(find.byWidget(e.widget).first);
            expect(r.left, greaterThanOrEqualTo(48));
            expect(r.right, lessThanOrEqualTo(960 - 48));
          }
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('en árabe el raíl está a la derecha y las flechas se invierten',
        (tester) async {
      await pumpAt(tester, _app(), tv960, locale: const Locale('ar'));
      expect(tester.getRect(find.byType(TvNavRail)).right, 960);
      await key(tester, kRight);
      expect(focusedKey(), 'f:rail:home');
      await key(tester, kLeft);
      expect(focusedKey(), 'f:home:00');
    });

    testWidgets('la tecla TV del mando abre TV en vivo', (tester) async {
      await pumpAt(tester, _app(), tv960);
      await tester.sendKeyEvent(LogicalKeyboardKey.tv,
          physicalKey: PhysicalKeyboardKey.f1);
      await tester.pump(const Duration(milliseconds: 300));
      expect(shell(tester).current, AppSection.live);
      expect(focusedKey(), 'f:live:00');
    });

    testWidgets('sin películas no hay entrada de Películas (M3U)',
        (tester) async {
      await pumpAt(
          tester,
          _app(sections: const [
            AppSection.home,
            AppSection.live,
            AppSection.myList,
            AppSection.settings,
          ]),
          tv960);
      expect(find.byKey(const ValueKey('f:rail:movies')), findsNothing);
      expect(find.byKey(const ValueKey('f:rail:series')), findsNothing);
      await key(tester, kLeft);
      await key(tester, kDown);
      expect(focusedKey(), 'f:rail:live');
    });
  });

  group('ATRÁS (TV)', () {
    setUp(() async {
      await setUpHarness();
      _Page.layerOpen = false;
    });

    testWidgets('capa → raíl → aviso → salir, un nivel por pulsación',
        (tester) async {
      final exits = recordExits(tester);
      await pumpAt(tester, _app(initial: AppSection.movies), tv960);
      _Page.layerOpen = true;

      await androidBack(tester);
      expect(_Page.layerOpen, isFalse);
      expect(focusedKey(), 'f:movies:00', reason: 'solo cierra la capa');

      await androidBack(tester);
      expect(focusedKey(), 'f:rail:movies');
      expect(find.byKey(const ValueKey('exit_notice')), findsNothing);

      await androidBack(tester);
      expect(find.byKey(const ValueKey('exit_notice')), findsOneWidget);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsNothing);
      expect(exits, isEmpty);

      await androidBack(tester);
      expect(exits, hasLength(1));
    });

    testWidgets('el aviso caduca a los 3 s y también al volver al contenido',
        (tester) async {
      final exits = recordExits(tester);
      await pumpAt(tester, _app(), tv960);
      await androidBack(tester);
      await androidBack(tester);
      expect(shell(tester).exitArmed, isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(shell(tester).exitArmed, isFalse);
      await androidBack(tester);
      expect(shell(tester).exitArmed, isTrue);
      await key(tester, kRight);
      expect(shell(tester).exitArmed, isFalse);
      expect(exits, isEmpty);
    });

    testWidgets('ESCAPE hace lo mismo que ATRÁS', (tester) async {
      await pumpAt(tester, _app(), tv960);
      await key(tester, LogicalKeyboardKey.escape);
      expect(focusedKey(), 'f:rail:home');
      await key(tester, LogicalKeyboardKey.escape);
      expect(shell(tester).exitArmed, isTrue);
    });

    testWidgets('con una pantalla encima, ATRÁS solo la cierra a ella',
        (tester) async {
      await pumpAt(tester, _app(), tv960);
      Navigator.of(tester.element(find.byType(HomeShell))).push(
          MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('ficha'))));
      await tester.pumpAndSettle();
      await androidBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('ficha'), findsNothing);
      expect(focusedKey(), 'f:home:00');
    });

    testWidgets('«Ir a…» del reproductor cierra lo de encima y abre la sección',
        (tester) async {
      final log = <String>[];
      await pumpAt(tester, _app(log: log), tv960);
      Future<void> apila() async {
        Navigator.of(tester.element(find.byType(HomeShell, skipOffstage: false)))
            .push(MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('ficha'))));
        await tester.pumpAndSettle();
      }

      await PlayerAppLinks.install();
      addTearDown(() {
        PlayerCategoryGate.accessOf = null;
        PlayerCategoryGate.unlock = null;
        PlayerLinks.openSection = null;
      });
      await apila();
      PlayerLinks.openSection!(PlayerDestination.live);
      await tester.pumpAndSettle();
      expect(find.text('ficha', skipOffstage: false), findsNothing);
      expect(shell(tester).current, AppSection.live);
      expect(focusedKey(), 'f:live:00');

      // La tecla Live TV en una película; sin historial se queda en la sección.
      shell(tester).goTo(AppSection.home);
      await tester.pumpAndSettle();
      await apila();
      PlayerLinks.openSection!(PlayerDestination.lastChannel);
      await tester.pumpAndSettle();
      expect(find.text('ficha', skipOffstage: false), findsNothing);
      expect(shell(tester).current, AppSection.live);

      await apila();
      PlayerLinks.openSection!(PlayerDestination.search);
      await tester.pumpAndSettle();
      expect(find.text('ficha', skipOffstage: false), findsNothing);
      expect(log, ['search']);
    });

    testWidgets('no pide el foco si se abre otra pantalla justo entonces',
        (tester) async {
      await pumpAt(tester, _app(), tv960);
      final encima = FocusNode(debugLabel: 'encima');
      addTearDown(encima.dispose);
      shell(tester).goTo(AppSection.home);
      Navigator.of(tester.element(find.byType(HomeShell)))
          .push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                  body: Focus(
                      autofocus: true,
                      focusNode: encima,
                      child: const SizedBox(width: 9, height: 9)))));
      await tester.pumpAndSettle();
      expect(encima.hasPrimaryFocus, isTrue,
          reason: '${FocusManager.instance.primaryFocus}');
    });

    testWidgets('abrir una ficha desde fuera: ATRÁS vuelve a Inicio',
        (tester) async {
      await pumpAt(tester, _app(initial: AppSection.live), tv960);
      final nav = Navigator.of(tester.element(find.byType(HomeShell)));
      nav.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('vieja 1'))));
      nav.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('vieja 2'))));
      await tester.pumpAndSettle();

      AppNavigation.prepareForExternalLink();
      nav.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('enlace'))));
      await tester.pumpAndSettle();
      expect(find.text('enlace'), findsOneWidget);

      await androidBack(tester);
      await tester.pumpAndSettle();
      expect(find.text('vieja 2', skipOffstage: false), findsNothing);
      expect(shell(tester).current, AppSection.home);
      expect(focusedKey(), 'f:home:00');
    });
  });

  group('teléfono 390×844', () {
    setUp(() => setUpHarness(tv: false));

    testWidgets('barra de cinco y Ajustes arriba, como pantalla',
        (tester) async {
      final log = <String>[];
      await pumpAt(tester, _app(log: log), phone390);
      final bar =
          tester.widget<BottomNavigationBar>(find.byType(BottomNavigationBar));
      expect([for (final i in bar.items) i.label],
          ['Inicio', 'Películas', 'Series', 'TV en vivo', 'Mi lista']);
      expect(find.text('Mi lista'), findsNWidgets(2),
          reason: 'la fuente activa se llama igual que la sección');
      await tester.tap(find.byTooltip('Buscar'));
      await tester.tap(find.byTooltip('Descargas'));
      expect(log, ['search', 'downloads']);
      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('f:settings:00')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ATRÁS en otra sección va a Inicio; en Inicio es del sistema',
        (tester) async {
      final exits = recordExits(tester);
      await pumpAt(tester, _app(), phone390);
      await tester.tap(find.text('Series'));
      await tester.pumpAndSettle();
      expect(shell(tester).current, AppSection.series);
      await androidBack(tester);
      expect(shell(tester).current, AppSection.home);
      expect(exits, isEmpty);
      await androidBack(tester);
      expect(exits, hasLength(1));
      expect(find.byKey(const ValueKey('exit_notice')), findsNothing);
    });

    testWidgets('320 dp con un nombre de lista largo no desborda',
        (tester) async {
      await pumpAt(
          tester,
          _app(name: 'Una lista con un nombre larguísimo de verdad'),
          const Size(320, 640));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('tableta 800×1280: raíl de 72 con rótulos, sin desplegarse',
      (tester) async {
    await setUpHarness(tv: false);
    await pumpAt(tester, _app(), const Size(800, 1280));
    expect(tester.getSize(find.byType(TvNavRail)).width, 72);
    expect(find.text('Películas'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('f:rail:movies')));
    await tester.pumpAndSettle();
    expect(shell(tester).current, AppSection.movies);
    expect(tester.getSize(find.byType(TvNavRail)).width, 72);
    expect(tester.takeException(), isNull);
  });
}
