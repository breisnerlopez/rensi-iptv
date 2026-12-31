import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import 'design_harness.dart';

void main() {
  setUpAll(loadDesignFonts);

  testWidgets('la placa cambia el tono del contenido y no mueve nada',
      (tester) async {
    late RensiToneData tone;
    await pumpDesign(
      tester,
      Column(children: [
        RensiFocusable(
          key: const ValueKey('a'),
          autofocus: true,
          onPressed: () {},
          child: const SizedBox(width: 200, height: 44, child: Text('Uno')),
        ),
        RensiFocusable(
          key: const ValueKey('b'),
          onPressed: () {},
          child: Builder(builder: (c) {
            tone = RensiTone.of(c);
            return const SizedBox(width: 200, height: 44, child: Text('Dos'));
          }),
        ),
      ]),
    );
    final c = RensiColors.dark();
    expect(tone.primary, c.text);
    final before = tester.getRect(find.byKey(const ValueKey('b')));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(tone.primary, c.onFocus);
    expect(tone.secondary, c.onFocus2);
    expect(tone.onPlate, isTrue);
    expect(tester.getRect(find.byKey(const ValueKey('b'))), before);
    expect(before.size, const Size(200, 44));
  });

  testWidgets('el anillo reserva 5 dp por lado en TV y ninguno en móvil',
      (tester) async {
    Widget poster() => Center(
          child: RensiFocusable(
            key: const ValueKey('p'),
            kind: RensiFocusKind.ring,
            onPressed: () {},
            child: const SizedBox(width: 110, height: 165),
          ),
        );
    await pumpDesign(tester, poster());
    expect(tester.getSize(find.byKey(const ValueKey('p'))),
        const Size(120, 175));
    await pumpDesign(tester, poster(), surface: phoneSurface);
    expect(tester.getSize(find.byKey(const ValueKey('p'))),
        const Size(110, 165));
  });

  testWidgets('OK pulsa una vez aunque se mantenga; OK largo y MENU abren menú',
      (tester) async {
    var plain = 0, taps = 0, menus = 0;
    await pumpDesign(
      tester,
      Column(children: [
        RensiFocusable(
          autofocus: true,
          onPressed: () => plain++,
          child: const SizedBox(width: 200, height: 44),
        ),
        RensiFocusable(
          onPressed: () => taps++,
          onLongPress: () => menus++,
          child: const SizedBox(width: 200, height: 44),
        ),
      ]),
    );
    const ok = LogicalKeyboardKey.select;
    await tester.sendKeyDownEvent(ok);
    await tester.sendKeyRepeatEvent(ok);
    await tester.sendKeyRepeatEvent(ok);
    await tester.sendKeyUpEvent(ok);
    expect(plain, 1);

    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, ok);
    expect((taps, menus), (1, 0));

    await tester.sendKeyDownEvent(ok);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(ok);
    await tester.pump();
    expect((taps, menus), (1, 1), reason: 'el largo no pulsa al soltar');

    await press(tester, LogicalKeyboardKey.contextMenu);
    expect((taps, menus), (1, 2));
  });

  testWidgets('OK soltado aquí pero pulsado en otra pantalla no activa nada',
      (tester) async {
    var taps = 0;
    final node = FocusNode();
    addTearDown(node.dispose);
    await pumpDesign(
      tester,
      Column(children: [
        RensiFocusable(
          autofocus: true,
          onPressed: node.requestFocus,
          child: const SizedBox(width: 200, height: 44),
        ),
        RensiFocusable(
          focusNode: node,
          onPressed: () => taps++,
          onLongPress: () {},
          child: const SizedBox(width: 200, height: 44),
        ),
      ]),
    );
    await press(tester, LogicalKeyboardKey.select);
    expect(node.hasFocus, isTrue);
    expect(taps, 0);
  });

  testWidgets('un elemento deshabilitado no recibe el foco', (tester) async {
    await pumpDesign(
      tester,
      Column(children: [
        for (final i in [0, 1, 2])
          RensiFocusable(
            key: ValueKey(i),
            autofocus: i == 0,
            enabled: i != 1,
            onPressed: () {},
            child: const SizedBox(width: 200, height: 44),
          ),
      ]),
    );
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedRect(tester), tester.getRect(find.byKey(const ValueKey(2))));
  });

  testWidgets('al enfocar queda dentro de la zona segura de la PANTALLA',
      (tester) async {
    await pumpDesign(
      tester,
      ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        children: [
          for (var i = 0; i < 30; i++)
            RensiFocusable(
              autofocus: i == 0,
              onPressed: () {},
              child: SizedBox(height: 44, child: Text('$i')),
            ),
        ],
      ),
    );
    for (var i = 0; i < 20; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      final r = focusedRect(tester);
      expect(r.top, greaterThanOrEqualTo(24 - 5), reason: 'paso $i');
      expect(r.bottom, lessThanOrEqualTo(540 - 24 + 5), reason: 'paso $i');
    }
    for (var i = 0; i < 20; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
      final r = focusedRect(tester);
      expect(r.top, greaterThanOrEqualTo(24 - 5), reason: 'vuelta $i');
      expect(r.bottom, lessThanOrEqualTo(540 - 24 + 5), reason: 'vuelta $i');
    }
  });

  testWidgets('una sección con anchorTop deja su cabecera en y = 172',
      (tester) async {
    await pumpDesign(
      tester,
      ListView(children: [
        const SizedBox(height: 172),
        for (var s = 0; s < 5; s++)
          RensiFocusSection(
            key: ValueKey('s$s'),
            reveal: const RensiReveal.anchorTop(172),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 32, child: Text('Cabecera')),
                RensiFocusable(
                  autofocus: s == 0,
                  onPressed: () {},
                  child: const SizedBox(width: 110, height: 200),
                ),
              ],
            ),
          ),
        const SizedBox(height: 540),
      ]),
    );
    for (var s = 1; s < 4; s++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(tester.getTopLeft(find.byKey(ValueKey('s$s'))).dy,
          moreOrLessEquals(172, epsilon: 0.5));
    }
  });

  testWidgets('RensiTextScale anula el 0,65 heredado y aplica el ajuste',
      (tester) async {
    addTearDown(RensiDisplay.instance.debugSet);
    double sizeOf(String text) =>
        tester.renderObject<RenderBox>(find.text(text)).size.height;
    Widget legacy(Widget child) => Builder(
          builder: (c) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: const TextScaler.linear(0.65)),
            child: child,
          ),
        );
    const style = TextStyle(fontSize: 20, height: 1);
    await pumpDesign(
        tester,
        legacy(const Column(children: [
          Text('viejo', style: style),
          RensiTextScale(
              child: RensiTextScale(child: Text('nuevo', style: style))),
        ])),
        raw: true);
    expect(sizeOf('viejo'), 13);
    expect(sizeOf('nuevo'), 20);
    RensiDisplay.instance.debugSet(tvTextScale: 1.3);
    await tester.pump();
    expect(sizeOf('nuevo'), 26);
  });

  testWidgets('el peso cambia de verdad el dibujo en la fuente variable',
      (tester) async {
    final t = RensiType.tv.body;
    double width(TextStyle s) {
      final p = TextPainter(
          text: TextSpan(text: 'Películas y series', style: s),
          textDirection: TextDirection.ltr)
        ..layout();
      return p.width;
    }

    expect(width(t.weight(800)), greaterThan(width(t.weight(400))));
    debugPrint('solo fontWeight: '
        '${width(t.copyWith(fontWeight: FontWeight.w800))} vs ${width(t)}; '
        'sin ejes ${width(const TextStyle(fontFamily: RensiFonts.ui, fontSize: 14, fontWeight: FontWeight.w800))} '
        '${width(const TextStyle(fontFamily: RensiFonts.ui, fontSize: 14, fontWeight: FontWeight.w400))}');
  });
}
