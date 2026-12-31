import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/epg/epg_grid.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_controller.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/widgets/epg_guide_sheet.dart';

import '../../design/design_harness.dart';
import 'guide_support.dart';

const _up = LogicalKeyboardKey.arrowUp, _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _ok = LogicalKeyboardKey.select;

/// Anota lo que pinta una fila: rayas de 2 dp y cajas de texto.
class _Record implements Canvas {
  final List<Rect> lines = [], titles = [];

  @override
  void drawRect(Rect rect, Paint paint) {
    if (rect.width == 2) lines.add(rect);
  }

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) => titles
      .add(offset & Size(paragraph.longestLine, paragraph.height));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  late FakeEpgStore store;
  late List<String> tuned;

  setUpAll(loadDesignFonts);
  setUp(() {
    store = FakeEpgStore();
    tuned = [];
    EpgRowPainter.painted.clear();
  });

  /// La base responde fuera del reloj falso de los tests.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Size surface = tvSurface,
    int channels = 300,
    String? channelId,
    Locale locale = const Locale('es'),
  }) async {
    await tester.runAsync(() => setUpGuide(channels: channels));
    addTearDown(() => tester.runAsync(tearDownGuide));
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => EpgGuideScreen(
                channelId: channelId,
                store: store,
                clock: () => guideNow,
                tune: (_, item) => tuned.add(item.name),
              ),
            )),
            child: const Text('abrir'),
          ),
        ),
      ),
      surface: surface,
      raw: true,
      locale: locale,
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await settle(tester);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  EpgGuideController controller(WidgetTester tester) =>
      tester.widget<EpgGrid>(find.byType(EpgGrid)).controller;
  String? title(WidgetTester tester) =>
      controller(tester).focusedCell?.programme?.title;
  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Future<void> hold(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(key);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(key);
    await settle(tester);
  }

  group('TV 960×540', () {
    testWidgets('foco inicial en ahora; solo pinta lo visible', (tester) async {
      await open(tester);
      expect(title(tester), 'P1-20');
      expect(tester.widget<EpgGrid>(find.byType(EpgGrid)).focused, isTrue);
      expect(controller(tester).rows, 8);
      // Ocho filas y como mucho la que asoma; de cada una, solo sus celdas.
      expect(EpgRowPainter.painted.length, inInclusiveRange(8, 9));
      expect(EpgRowPainter.painted.values.every((n) => n <= 4), isTrue);
      expect(find.text('P1-20'), findsOneWidget, reason: 'cabecera');
      expect(find.text('Sinopsis de P1-20'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('el nombre del canal tiene dos líneas y no se sale de su fila',
        (tester) async {
      await open(tester);
      final name = find.descendant(
          of: find.byType(EpgGrid), matching: find.textContaining('Canal'));
      expect(name, findsWidgets);
      for (final text in tester.widgetList<Text>(name)) {
        expect(text.maxLines, 2);
        expect(text.style!.fontSize, greaterThanOrEqualTo(13));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('la línea de «ahora» no pasa por encima de ningún título',
        (tester) async {
      await open(tester);
      var cut = 0;
      for (final e in find
          .byWidgetPredicate(
              (w) => w is CustomPaint && w.painter is EpgRowPainter)
          .evaluate()) {
        final canvas = _Record();
        (e.widget as CustomPaint)
            .painter!
            .paint(canvas, (e.renderObject! as RenderBox).size);
        expect(canvas.lines, isNotEmpty);
        if (canvas.lines.length == 2) cut++;
        for (final line in canvas.lines) {
          expect(canvas.titles.any(line.overlaps), isFalse);
        }
      }
      expect(cut, greaterThan(0), reason: 'a las 20:10 cae sobre «P1-20»');
    });

    testWidgets('la cruceta recorre programas y canales', (tester) async {
      await open(tester);
      await press(tester, _right);
      expect(title(tester), 'P1-21');
      await press(tester, _down);
      await settle(tester);
      expect(title(tester), 'P2-21');
      await press(tester, LogicalKeyboardKey.channelDown);
      await settle(tester);
      expect(title(tester), 'P10-21');
      await press(tester, LogicalKeyboardKey.channelUp);
      await press(tester, _up);
      expect(title(tester), 'P1-21');
      // Recorrer 100 canales no deja filas montadas.
      for (var i = 0; i < 100; i++) {
        await tester.sendKeyEvent(_down);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await settle(tester);
      expect(controller(tester).focus.value.row, 100);
      expect(
          find.byWidgetPredicate((w) =>
              w is CustomPaint && w.painter is EpgRowPainter),
          findsAtLeastNWidgets(8));
      expect(
          find
              .byWidgetPredicate(
                  (w) => w is CustomPaint && w.painter is EpgRowPainter)
              .evaluate()
              .length,
          lessThanOrEqualTo(9));
      expect(tester.takeException(), isNull);
    });

    testWidgets('OK en emisión sintoniza sin preguntar', (tester) async {
      await open(tester);
      await press(tester, _down);
      await press(tester, _ok);
      await settle(tester);
      expect(tuned, ['Canal 2']);
    });

    testWidgets('OK en lo futuro abre la ficha con «Recordar»',
        (tester) async {
      await open(tester);
      await press(tester, _right);
      await press(tester, _ok);
      await settle(tester);
      expect(find.text('Recordar'), findsOneWidget);
      expect(find.text('Ver canal'), findsOneWidget);
      expect(tuned, isEmpty);
      await back(tester);
      expect(find.text('Recordar'), findsNothing);
      expect(tester.widget<EpgGrid>(find.byType(EpgGrid)).focused, isTrue,
          reason: 'el foco vuelve a la rejilla');
      expect(title(tester), 'P1-21');
    });

    testWidgets('OK mantenido y MENÚ abren las opciones', (tester) async {
      await open(tester);
      await hold(tester, _ok);
      expect(find.text('Asignar guía'), findsOneWidget);
      expect(tuned, isEmpty, reason: 'soltar no cuenta como pulsar');
      await back(tester);
      await press(tester, LogicalKeyboardKey.contextMenu);
      await settle(tester);
      expect(find.text('Asignar guía'), findsOneWidget);
    });

    testWidgets('ATRÁS: ahora, y después sale', (tester) async {
      await open(tester);
      for (var i = 0; i < 4; i++) {
        await press(tester, _right);
      }
      expect(controller(tester).isHome, isFalse);
      await back(tester);
      expect(controller(tester).isHome, isTrue);
      await back(tester);
      expect(find.byType(EpgGuideScreen), findsNothing);
    });

    testWidgets('izquierda en el canal abre los grupos y filtra al pasar',
        (tester) async {
      await open(tester);
      await press(tester, _left);
      expect(controller(tester).focus.value.onChannel, isTrue);
      await press(tester, _left);
      await settle(tester);
      final current = find.byKey(const ValueKey('f:guia:grupo:all'));
      expect(current, findsOneWidget);
      expect(
          focusedRect(tester).overlaps(tester.getRect(current)), isTrue,
          reason: 'el foco empieza en el grupo actual');
      await press(tester, _down);
      await settle(tester);
      expect(controller(tester).group!.name, 'Nacionales');
      await press(tester, _ok);
      await settle(tester);
      expect(current, findsNothing);
      expect(tester.widget<EpgGrid>(find.byType(EpgGrid)).focused, isTrue);
      expect(controller(tester).channels, hasLength(150));
      expect(tester.takeException(), isNull);
    });

    testWidgets('las acciones de la guía están encima de los grupos',
        (tester) async {
      await open(tester);
      await press(tester, _left);
      await press(tester, _left);
      await settle(tester);
      for (var i = 0; i < 12; i++) {
        await press(tester, _up);
      }
      expect(find.text('Elegir día'), findsOneWidget);
      await press(tester, _ok);
      await settle(tester);
      expect(find.text('Mañana'), findsOneWidget);
      await tester.tap(find.text('Mañana'));
      await settle(tester);
      expect(controller(tester).viewStart.value,
          epgSeconds(DateTime(2026, 8, 16, 20)));
    });

    testWidgets('dígitos: va al canal', (tester) async {
      await open(tester);
      await press(tester, LogicalKeyboardKey.digit4);
      await press(tester, LogicalKeyboardKey.digit2);
      expect(find.text('42'), findsWidgets);
      await press(tester, _ok);
      await settle(tester);
      expect(controller(tester).focusedChannel!.name, 'Canal 42');
      expect(tuned, isEmpty);
    });

    testWidgets('abre en el canal pedido', (tester) async {
      await open(tester, channelId: '250');
      expect(title(tester), 'P250-20');
    });

    testWidgets('sin guía: «Sin información», y OK pone el canal',
        (tester) async {
      store.empty = true;
      await open(tester);
      expect(title(tester), isNull);
      expect(find.text('Canal 1'), findsWidgets);
      await press(tester, _ok);
      await settle(tester);
      expect(tuned, ['Canal 1']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lista sin canales: lo dice y se puede salir', (tester) async {
      await open(tester, channels: 0);
      expect(find.byType(RensiStateView), findsOneWidget);
      await press(tester, _ok);
      await settle(tester);
      expect(find.byType(EpgGuideScreen), findsNothing);
    });

    testWidgets('árabe: el tiempo crece hacia la izquierda', (tester) async {
      await open(tester, locale: const Locale('ar'));
      await press(tester, _left);
      expect(title(tester), 'P1-21');
      expect(tester.takeException(), isNull);
    });
  });

  group('móvil 390×844', () {
    testWidgets('arrastra en los dos ejes y tocar abre la ficha',
        (tester) async {
      await open(tester, surface: phoneSurface);
      expect(tester.takeException(), isNull);
      final c = controller(tester);
      final grid = tester.getRect(find.byType(EpgGrid));
      final before = c.viewStart.value;
      await tester.dragFrom(grid.center, const Offset(-200, 0));
      await settle(tester);
      expect(c.viewStart.value - before, closeTo(3600, 700));
      await tester.dragFrom(grid.center, const Offset(0, -300));
      await settle(tester);
      expect(c.topRow, greaterThanOrEqualTo(4));
      await tester.tapAt(grid.center);
      await settle(tester);
      expect(find.text('Ver canal'), findsOneWidget);
      expect(tuned, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('vista de lista: ahora y después, y la programación',
        (tester) async {
      await open(tester, surface: phoneSurface);
      await tester.tap(find.byIcon(RensiIcons.viewDetail));
      await settle(tester);
      expect(find.text('P1-20'), findsOneWidget);
      expect(find.text('P1-21'), findsOneWidget);
      await tester.tap(find.text('1 · Canal 1'));
      await settle(tester);
      expect(find.byType(EpgGuideSheet), findsOneWidget);
      expect(find.text('Hoy'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
