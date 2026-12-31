import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/navigation/mobile/cast_entry.dart';
import 'package:rensi_iptv/navigation/mobile/phone_bars.dart';
import 'package:rensi_iptv/navigation/mobile/section_categories.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/navigation/tv_nav_rail.dart';

import 'nav_harness.dart';

/// Sección de mentira con lista larga, un contador que solo vive en su estado y
/// una capa que ATRÁS cierra.
class _Page extends StatefulWidget {
  const _Page(this.section);
  final AppSection section;

  static final Map<AppSection, int> inits = {};
  static final List<AppSection> categories = [];
  static final Set<AppSection> layers = {};

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _Page.inits.update(widget.section, (n) => n + 1, ifAbsent: () => 1);
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.section.name;
    return SectionBack(
      onBack: () => _Page.layers.remove(widget.section),
      child: SectionCategories(
        onOpen: () => _Page.categories.add(widget.section),
        child: Material(
          child: Column(children: [
            TextButton(
              key: ValueKey('f:$name:count'),
              onPressed: () => setState(() => _count++),
              child: Text('$name $_count'),
            ),
            Expanded(
              child: ListView.builder(
                key: ValueKey('list:$name'),
                itemExtent: 56,
                itemCount: 2000,
                itemBuilder: (_, i) => RensiFocusable(
                  key: ValueKey('f:$name:$i'),
                  onPressed: () {},
                  child: Text('$name fila $i'),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

Widget _app({
  AppSection initial = AppSection.home,
  List<String>? log,
  List<AppSection> sections = AppSection.values,
}) =>
    HomeShell(
      playlist: Playlist(
        id: 'p1',
        name: 'Casa',
        type: PlaylistType.xtream,
        createdAt: DateTime(2026),
      ),
      sections: sections,
      initialSection: initial,
      onSearch: () => log?.add('search'),
      onDownloads: () => log?.add('downloads'),
      pageBuilder: (_, s) => _Page(s),
    );

const _phones = [Size(360, 800), Size(412, 915), Size(360, 640)];
const _tablets = [Size(600, 960), Size(800, 1280), Size(1280, 800)];

/// Gira o pliega sin volver a montar nada.
Future<void> _resize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size * 2;
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _tapTab(WidgetTester tester, AppSection s) async {
  final icon = find.descendant(
      of: find.byType(PhoneBottomBar),
      matching: find.byWidgetPredicate((w) =>
          w is Icon && (w.icon == s.icon || w.icon == s.iconOutlined)));
  await tester.tap(icon.first);
  await tester.pumpAndSettle();
}

double _offset(WidgetTester tester, AppSection s) => tester
    .state<ScrollableState>(find.descendant(
        of: find.byKey(ValueKey('list:${s.name}'), skipOffstage: false),
        matching: find.byType(Scrollable, skipOffstage: false),
        skipOffstage: false))
    .position
    .pixels;

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    resetNavigation();
    await setUpHarness(tv: false);
    _Page.inits.clear();
    _Page.categories.clear();
    _Page.layers.clear();
  });
  tearDown(() async {
    CastEntry.openRemote = null;
    await tearDownHarness();
  });

  group('tamaños', () {
    for (final size in [..._phones, ..._tablets]) {
      testWidgets('${size.width.toInt()}×${size.height.toInt()}: navega las '
          'cinco secciones, objetivos de 48 y con nombre', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpAt(tester, _app(), size);
        final phone = size.width < 600;
        expect(find.byType(PhoneBottomBar), phone ? findsOne : findsNothing);
        expect(find.byType(TvNavRail), phone ? findsNothing : findsOne);
        if (!phone) {
          expect(tester.getSize(find.byType(TvNavRail)).width, 72);
        }
        for (final s in AppSection.values.reversed) {
          if (s == AppSection.settings) continue;
          if (phone) {
            await _tapTab(tester, s);
          } else {
            await tester.tap(find.byKey(ValueKey('f:rail:${s.name}')));
            await tester.pumpAndSettle();
          }
          expect(shell(tester).current, s);
          expect(find.text('${s.name} 0'), findsOne);
        }
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }

    testWidgets('texto al 200 % y rótulos largos no desbordan',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      for (final locale in ['de', 'ru', 'ar']) {
        for (final size in [const Size(320, 640), const Size(600, 960)]) {
          await pumpAt(tester, _app(), size, locale: Locale(locale));
          expect(tester.takeException(), isNull, reason: '$locale $size');
        }
      }
    });

    testWidgets('teléfono apaisado: raíl desplazable, todo alcanzable',
        (tester) async {
      await pumpAt(tester, _app(), const Size(915, 412));
      final settings = find.byKey(const ValueKey('f:rail:settings'));
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(shell(tester).current, AppSection.settings);
      expect(tester.takeException(), isNull);
    });

    testWidgets('la barra de brasa marca la sección activa', (tester) async {
      await pumpAt(tester, _app(), const Size(360, 800));
      final mark = find.byKey(const ValueKey('bottom_bar_mark'));
      expect(tester.getSize(mark), const Size(24, 3));
      expect(tester.getCenter(mark).dx, closeTo(36, 1));
      await _tapTab(tester, AppSection.myList);
      expect(tester.getCenter(mark).dx, closeTo(324, 1));
      expect(tester.getSize(find.byType(PhoneBottomBar)).height,
          PhoneBottomBar.height);
    });
  });

  group('bordes del sistema', () {
    testWidgets('teléfono: barras fuera de la muesca y del gesto',
        (tester) async {
      tester.view.padding = const FakeViewPadding(top: 80, bottom: 48);
      tester.view.viewPadding = const FakeViewPadding(top: 80, bottom: 48);
      await pumpAt(tester, _app(), const Size(412, 915));
      expect(tester.getTopLeft(find.byTooltip('Buscar')).dy,
          greaterThanOrEqualTo(40));
      expect(tester.getBottomLeft(find.text('Inicio')).dy,
          lessThanOrEqualTo(915 - 24));
    });

    for (final locale in ['es', 'ar']) {
      testWidgets('apaisado con la cámara del lado del raíl ($locale)',
          (tester) async {
        final rtl = locale == 'ar';
        tester.view.padding = FakeViewPadding(
            left: rtl ? 0 : 88, right: rtl ? 88 : 0, bottom: 48);
        await pumpAt(tester, _app(), const Size(915, 412),
            locale: Locale(locale));
        final rail = tester.getRect(find.byType(TvNavRail));
        final item = tester.getRect(find.byKey(const ValueKey('f:rail:home')));
        final page = tester.getRect(find.byKey(const ValueKey('list:home')));
        expect(rail.width, 72 + 44);
        expect(item.width, 64, reason: 'el recorte no estrecha los botones');
        if (rtl) {
          expect(item.right, lessThanOrEqualTo(915 - 44));
          expect(page.right, 915 - 116);
        } else {
          expect(item.left, greaterThanOrEqualTo(44));
          expect(page.left, 116);
        }
        expect(page.bottom, 412 - 24);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('iconos de las barras del sistema según el tema',
        (tester) async {
      await pumpAt(tester, _app(), const Size(412, 915));
      final style = SystemChrome.latestStyle!;
      expect(style.statusBarColor, Colors.transparent);
      expect(style.systemNavigationBarColor, Colors.transparent);
      expect(style.statusBarIconBrightness, Brightness.light);
    });
  });

  group('volver a tocar la sección activa', () {
    testWidgets('teléfono: sube al principio y después abre categorías',
        (tester) async {
      await pumpAt(tester, _app(), const Size(412, 915));
      await _tapTab(tester, AppSection.movies);
      final list = find.byKey(const ValueKey('list:movies'));
      await tester.fling(list, const Offset(0, -600), 4000);
      await tester.pumpAndSettle();
      expect(_offset(tester, AppSection.movies), greaterThan(500));

      await _tapTab(tester, AppSection.movies);
      expect(_offset(tester, AppSection.movies), 0);
      expect(_Page.categories, isEmpty);
      await _tapTab(tester, AppSection.movies);
      expect(_Page.categories, [AppSection.movies]);
    });

    testWidgets('desplazada otra vez, vuelve a subir en vez de abrir nada',
        (tester) async {
      await pumpAt(tester, _app(), const Size(412, 915));
      await _tapTab(tester, AppSection.home);
      await tester.drag(find.byKey(const ValueKey('list:home')),
          const Offset(0, -400));
      await tester.pumpAndSettle();
      await _tapTab(tester, AppSection.home);
      expect(_offset(tester, AppSection.home), 0);
      expect(_Page.categories, isEmpty);
    });

    testWidgets('un doble toque al cambiar de sección no abre categorías',
        (tester) async {
      await pumpAt(tester, _app(), const Size(412, 915));
      await _tapTab(tester, AppSection.series);
      await _tapTab(tester, AppSection.series);
      expect(_Page.categories, isEmpty);
    });

    testWidgets('tableta: igual desde el raíl', (tester) async {
      await pumpAt(
          tester, _app(initial: AppSection.series), const Size(800, 1280));
      await tester.drag(find.byKey(const ValueKey('list:series')),
          const Offset(0, -900));
      await tester.pumpAndSettle();
      final item = find.byKey(const ValueKey('f:rail:series'));
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(_offset(tester, AppSection.series), 0);
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(_Page.categories, [AppSection.series]);
    });
  });

  group('ATRÁS', () {
    for (final size in [const Size(412, 915), const Size(800, 1280)]) {
      testWidgets('${size.width.toInt()}: capa → Inicio → sistema',
          (tester) async {
        final exits = recordExits(tester);
        await pumpAt(tester, _app(initial: AppSection.live), size);
        _Page.layers.add(AppSection.live);
        await androidBack(tester);
        expect(shell(tester).current, AppSection.live);
        expect(_Page.layers, isEmpty);
        await androidBack(tester);
        expect(shell(tester).current, AppSection.home);
        expect(exits, isEmpty);
        await androidBack(tester);
        expect(exits, hasLength(1));
        expect(find.byKey(const ValueKey('exit_notice')), findsNothing);
      });

      testWidgets('${size.width.toInt()}: gesto predictivo solo en Inicio',
          (tester) async {
        // Con `false` el sistema anima la vuelta al lanzador él solo; con
        // `true` pregunta a la app.
        final handles = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
            handles.add(call.arguments);
          }
          return null;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await pumpAt(tester, _app(), size);
        expect(handles.last, false);
        shell(tester).goTo(AppSection.movies);
        await tester.pumpAndSettle();
        expect(handles.last, true);
        await androidBack(tester);
        await tester.pumpAndSettle();
        expect(handles.last, false);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    testWidgets('con el teclado abierto solo cierra el teclado',
        (tester) async {
      await pumpAt(
          tester, _app(initial: AppSection.live), const Size(412, 915));
      tester.view.viewInsets = const FakeViewPadding(bottom: 600);
      await tester.pump();
      await androidBack(tester);
      expect(shell(tester).current, AppSection.live);
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      await androidBack(tester);
      expect(shell(tester).current, AppSection.home);
    });
  });

  group('estado al cambiar de sección, girar y plegar', () {
    testWidgets('cada sección conserva desplazamiento y estado',
        (tester) async {
      await pumpAt(tester, _app(), const Size(412, 915));
      await tester.tap(find.text('home 0'));
      await tester.drag(find.byKey(const ValueKey('list:home')),
          const Offset(0, -500));
      await tester.pumpAndSettle();
      final before = _offset(tester, AppSection.home);
      await _tapTab(tester, AppSection.series);
      await _tapTab(tester, AppSection.home);
      expect(find.text('home 1'), findsOne);
      expect(_offset(tester, AppSection.home), before);
      expect(_Page.inits, {AppSection.home: 1, AppSection.series: 1});
    });

    testWidgets('teléfono → apaisado → teléfono → tableta: nada se rehace',
        (tester) async {
      await pumpAt(tester, _app(), const Size(412, 915));
      await _tapTab(tester, AppSection.movies);
      await tester.tap(find.text('movies 0'));
      await tester.drag(find.byKey(const ValueKey('list:movies')),
          const Offset(0, -500));
      await tester.pumpAndSettle();
      final before = _offset(tester, AppSection.movies);
      for (final size in const [
        Size(915, 412), Size(412, 915), Size(673, 841), Size(1280, 800), //
        Size(360, 800),
      ]) {
        await _resize(tester, size);
        expect(shell(tester).current, AppSection.movies, reason: '$size');
        expect(find.text('movies 1'), findsOne, reason: '$size');
        expect(_offset(tester, AppSection.movies), before, reason: '$size');
        expect(tester.takeException(), isNull, reason: '$size');
      }
      expect(_Page.inits, {AppSection.home: 1, AppSection.movies: 1});
    });

    testWidgets('plegar con Ajustes abierto no lo cierra', (tester) async {
      await pumpAt(tester, _app(), const Size(800, 1280));
      await tester.tap(find.byKey(const ValueKey('f:rail:settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('settings 0'));
      await _resize(tester, const Size(360, 800));
      expect(find.text('settings 1'), findsOne);
      expect(find.byType(PhoneTopBar), findsNothing);
      expect(find.byKey(const ValueKey('bottom_bar_mark')), findsNothing);
      expect(tester.takeException(), isNull);
      await _resize(tester, const Size(800, 1280));
      expect(find.text('settings 1'), findsOne);
      await _resize(tester, const Size(360, 800));
      await androidBack(tester);
      expect(shell(tester).current, AppSection.home);
      expect(find.byType(PhoneTopBar), findsOne);
    });

    testWidgets('abrir el plegable con Ajustes encima lo deja encima',
        (tester) async {
      await pumpAt(tester, _app(), const Size(360, 800));
      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('settings 0'));
      await _resize(tester, const Size(800, 1280));
      expect(find.text('settings 1'), findsOne);
      await androidBack(tester);
      await tester.pumpAndSettle();
      expect(shell(tester).current, AppSection.home);
    });

    testWidgets('arrancar en Ajustes en un teléfono es arrancar en Inicio',
        (tester) async {
      await pumpAt(
          tester, _app(initial: AppSection.settings), const Size(360, 800));
      expect(shell(tester).current, AppSection.home);
      expect(find.text('home 0'), findsOne);
    });
  });

  group('teclado físico', () {
    Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey k) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(k);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    for (final size in [const Size(412, 915), const Size(1280, 800)]) {
      testWidgets('${size.width.toInt()}: Ctrl+1…5, Ctrl+F y Ctrl+coma',
          (tester) async {
        final log = <String>[];
        await pumpAt(tester, _app(log: log), size);
        await ctrl(tester, LogicalKeyboardKey.digit4);
        expect(shell(tester).current, AppSection.live);
        await ctrl(tester, LogicalKeyboardKey.digit2);
        expect(shell(tester).current, AppSection.movies);
        await ctrl(tester, LogicalKeyboardKey.keyF);
        expect(log, ['search']);
        await ctrl(tester, LogicalKeyboardKey.comma);
        expect(find.text('settings 0'), findsOne);
        // Sin Ctrl son teclas normales.
        await key(tester, LogicalKeyboardKey.digit1);
        expect(find.text('settings 0'), findsOne);
        await key(tester, LogicalKeyboardKey.escape);
      });
    }

    testWidgets('en TV esos atajos no existen', (tester) async {
      await setUpHarness();
      await pumpAt(tester, _app(), tv960);
      await ctrl(tester, LogicalKeyboardKey.digit4);
      expect(shell(tester).current, AppSection.home);
    });

    testWidgets('teléfono: de la lista a las barras y vuelta con las flechas',
        (tester) async {
      await pumpAt(
          tester,
          _app(),
          const Size(412, 915));
      await key(tester, kDown);
      expect(FocusManager.instance.primaryFocus?.context, isNotNull);
      // Hacia arriba se llega a la barra superior.
      for (var i = 0; i < 4; i++) {
        await key(tester, kUp);
      }
      final node = FocusManager.instance.primaryFocus!;
      expect(node.rect.top, lessThan(56));
      await key(tester, kDown);
      expect(focusedKey(), startsWith('f:home:'));
    });

    testWidgets('tabulador: sale de la sección hacia las barras',
        (tester) async {
      await pumpAt(tester, _app(sections: const [
        AppSection.home, AppSection.settings, AppSection.movies, //
      ]), const Size(412, 915));
      // Hacia atrás desde el primer elemento.
      await key(tester, LogicalKeyboardKey.tab);
      for (var i = 0; i < 12; i++) {
        if (FocusManager.instance.primaryFocus!.rect.top < 56) break;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await key(tester, LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      expect(FocusManager.instance.primaryFocus!.rect.top, lessThan(56));
    });

    testWidgets('tableta: IZQUIERDA al raíl, INTRO entra en la sección',
        (tester) async {
      await pumpAt(tester, _app(), const Size(1280, 800));
      await key(tester, kDown, times: 2);
      expect(focusedKey(), startsWith('f:home:'));
      await key(tester, kLeft);
      expect(focusedKey(), 'f:rail:home');
      expect(tester.getSize(find.byType(TvNavRail)).width, 72);
      await key(tester, kDown);
      await key(tester, LogicalKeyboardKey.enter);
      expect(shell(tester).current, AppSection.movies);
      expect(focusedKey(), startsWith('f:movies:'));
    });

    testWidgets('ESC hace de ATRÁS', (tester) async {
      await pumpAt(
          tester, _app(initial: AppSection.series), const Size(1280, 800));
      await key(tester, kDown);
      await key(tester, LogicalKeyboardKey.escape);
      expect(shell(tester).current, AppSection.home);
    });
  });

  group('Enviar a la TV', () {
    testWidgets('sin función no hay botón; con ella, en barra y raíl',
        (tester) async {
      var opened = 0;
      Widget app() => ChangeNotifierProvider(
          create: (_) => CastSenderController(), child: _app());
      await pumpAt(tester, app(), const Size(360, 800));
      expect(find.byTooltip('Enviar a la TV'), findsNothing);
      CastEntry.openRemote = (_) async => opened++;
      await tester.pumpWidget(const SizedBox());
      await pumpAt(tester, app(), const Size(360, 800));
      await tester.tap(find.byTooltip('Enviar a la TV'));
      expect(opened, 1);
      expect(tester.takeException(), isNull);
      await _resize(tester, const Size(800, 1280));
      await tester.tap(find.byKey(const ValueKey('f:rail:cast')));
      expect(opened, 2);
      expect(tester.takeException(), isNull);
    });
  });
}
