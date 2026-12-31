import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';

import 'design_harness.dart';

const _ok = LogicalKeyboardKey.select;
const _down = LogicalKeyboardKey.arrowDown;
const _up = LogicalKeyboardKey.arrowUp;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;

/// ATRÁS del mando: en Android llega como pop del sistema.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

bool _focusOn(WidgetTester tester, Finder f) {
  final node = FocusManager.instance.primaryFocus!;
  return find
      .descendant(of: f, matching: find.byWidget(node.context!.widget))
      .evaluate()
      .isNotEmpty;
}

void main() {
  setUpAll(loadDesignFonts);
  tearDown(() {
    RensiToast.hide();
    RensiDisplay.instance.debugSet();
  });

  /// Un botón cuyo OK abre algo; devuelve lo que resolvió.
  Future<List<Object?>> opener(WidgetTester tester,
      Future<Object?> Function(BuildContext) open,
      {Size surface = tvSurface}) async {
    final results = <Object?>[];
    await pumpDesign(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Builder(
            builder: (context) => RensiButton(
              key: const ValueKey('abrir'),
              label: 'Abrir',
              autofocus: true,
              onPressed: () async => results.add(await open(context)),
            ),
          ),
        ),
      ),
      surface: surface,
    );
    return results;
  }

  const danger = [
    RensiDialogAction(
        label: 'Borrar', value: 1, style: RensiButtonStyle.destructive),
    RensiDialogAction(label: 'Conservar', value: 2),
  ];

  testWidgets('diálogo destructivo: foco en la opción segura, OK la devuelve',
      (tester) async {
    final r = await opener(
        tester,
        (c) => showRensiDialog<int>(c,
            title: '¿Borrar?', message: 'No se puede deshacer.', actions: danger));
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(_focusOn(tester, find.byKey(const ValueKey('f:dialogo:1'))), isTrue);
    await press(tester, _left);
    expect(_focusOn(tester, find.byKey(const ValueKey('f:dialogo:0'))), isTrue);
    await press(tester, _right);
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(r, [2]);
    expect(_focusOn(tester, find.byKey(const ValueKey('abrir'))), isTrue,
        reason: 'al cerrar, el foco vuelve a quien lo abrió');
  });

  testWidgets('ATRÁS cierra el diálogo con null', (tester) async {
    final r = await opener(tester,
        (c) => showRensiDialog<int>(c, title: '¿Borrar?', actions: danger));
    await press(tester, _ok);
    await tester.pumpAndSettle();
    await _back(tester);
    expect(r, [null]);
    expect(find.text('¿Borrar?'), findsNothing);
  });

  testWidgets('panel de opciones: abre en la activa aunque esté lejos',
      (tester) async {
    final r = await opener(
        tester,
        (c) => showRensiChoice<int>(c,
            title: 'Pista',
            current: 27,
            options: [for (var i = 0; i < 40; i++) (i, 'Pista $i')]));
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(_focusOn(tester, find.byKey(const ValueKey('f:opcion:27'))), isTrue);
    final rect = focusedRect(tester);
    expect(rect.right, lessThanOrEqualTo(960 - 32));
    for (var i = 0; i < 12; i++) {
      await press(tester, _down);
      expect(focusedRect(tester).bottom, lessThanOrEqualTo(540 - 24 + 5));
    }
    expect(_focusOn(tester, find.byKey(const ValueKey('f:opcion:39'))), isTrue);
    await press(tester, _up);
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(r, [38]);
  });

  testWidgets('menú contextual: junto al elemento, dentro de la zona segura',
      (tester) async {
    final r = await opener(
        tester,
        (c) => showRensiMenu<String>(c, items: const [
              RensiMenuItem(label: 'Borrar', value: 'x', destructive: true),
              RensiMenuItem(label: 'Reproducir', value: 'play'),
              RensiMenuItem(label: 'Vista', value: 'seen'),
            ]));
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(_focusOn(tester, find.byKey(const ValueKey('f:menu:1'))), isTrue,
        reason: 'nunca empieza en la destructiva');
    final button = tester.getRect(find.byKey(const ValueKey('abrir')));
    final row = tester.getRect(find.byKey(const ValueKey('f:menu:0')));
    expect(row.left, greaterThan(button.right));
    await press(tester, _down);
    await press(tester, _ok);
    await tester.pumpAndSettle();
    expect(r, ['seen']);
  });

  testWidgets('en móvil, panel y menú son hojas inferiores tocables',
      (tester) async {
    final r = await opener(
        tester,
        (c) => showRensiMenu<String>(c, title: 'Obra', items: const [
              RensiMenuItem(label: 'Reproducir', value: 'play'),
              RensiMenuItem(label: 'Vista', value: 'seen'),
            ]),
        surface: phoneSurface);
    await tester.tap(find.byKey(const ValueKey('abrir')));
    await tester.pumpAndSettle();
    final row = tester.getRect(find.byKey(const ValueKey('f:menu:1')));
    expect(row.bottom, greaterThan(700));
    expect(row.height, greaterThanOrEqualTo(48));
    await tester.tap(find.byKey(const ValueKey('f:menu:1')));
    await tester.pumpAndSettle();
    expect(r, ['seen']);
  });

  testWidgets('aviso: uno a la vez, no roba el foco y caduca', (tester) async {
    await opener(tester, (c) async => RensiToast.show(c, 'Uno'));
    await press(tester, _ok);
    expect(find.text('Uno'), findsOneWidget);
    expect(_focusOn(tester, find.byKey(const ValueKey('abrir'))), isTrue);
    await press(tester, _ok);
    expect(find.text('Uno'), findsOneWidget);
    await tester.pump(RensiMotion.toast);
    await tester.pump();
    expect(find.text('Uno'), findsNothing);
  });

  testWidgets('carril: recuerda el elemento por id y no se sale de pantalla',
      (tester) async {
    Widget rail(String id) => RensiCarousel.posters(
          id: id,
          title: id,
          itemCount: 200,
          itemId: (i) => '$id-$i',
          itemBuilder: (_, i) => RensiPosterCard(
            key: ValueKey('$id-$i'),
            title: '$id $i',
            autofocus: id == 'a' && i == 0,
            onPressed: () {},
          ),
        );
    RensiFocusMemory.forget('a');
    RensiFocusMemory.forget('b');
    await pumpDesign(tester, ListView(children: [rail('a'), rail('b')]));
    // La imagen se alinea con el margen, no el anillo.
    expect(tester.getRect(find.byType(RensiArtwork).first).left, 32);
    for (var i = 0; i < 10; i++) {
      await press(tester, _right);
      expect(focusedRect(tester).right, lessThanOrEqualTo(960 - 32 + 5.01));
    }
    expect(_focusOn(tester, find.byKey(const ValueKey('a-10'))), isTrue);
    await press(tester, _down);
    expect(RensiFocusMemory.lastOf('b'), isNotNull);
    for (var i = 0; i < 3; i++) {
      await press(tester, _left);
    }
    await press(tester, _up);
    expect(_focusOn(tester, find.byKey(const ValueKey('a-10'))), isTrue,
        reason: 'vuelve al recordado, no al más cercano');
    expect(find.byType(RensiPosterCard).evaluate().length, lessThan(60),
        reason: 'el carril es perezoso');
  });

  testWidgets('RensiFocusZone: ABAJO en la última no salta al panel vecino',
      (tester) async {
    Widget box(String k, {bool auto = false}) => RensiFocusable(
          key: ValueKey(k),
          autofocus: auto,
          onPressed: () {},
          child: const SizedBox(width: 200, height: 44),
        );
    await pumpDesign(
      tester,
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        RensiFocusZone(
            child: Column(children: [box('i0', auto: true), box('i1')])),
        RensiFocusZone(
            child: Column(children: [for (var i = 0; i < 6; i++) box('d$i')])),
      ]),
    );
    await press(tester, _down);
    await press(tester, _down);
    expect(_focusOn(tester, find.byKey(const ValueKey('i1'))), isTrue);
    await press(tester, _up);
    expect(_focusOn(tester, find.byKey(const ValueKey('i0'))), isTrue,
        reason: 'el rechazo no se come la siguiente pulsación');
    await press(tester, _right);
    expect(_focusOn(tester, find.byKey(const ValueKey('d0'))), isTrue);
  });

  testWidgets('fila con valor: IZQUIERDA y DERECHA ajustan, ABAJO sale',
      (tester) async {
    var v = 10;
    await pumpDesign(
      tester,
      StatefulBuilder(
        builder: (context, set) => Column(children: [
          RensiListRow.stepper(
              title: 'Salto',
              value: '$v s',
              autofocus: true,
              onStep: (d) => set(() => v += d * 5)),
          RensiListRow.toggle(
              key: const ValueKey('sw'),
              title: 'Otro',
              on: false,
              onChanged: (_) {}),
        ]),
      ),
    );
    await press(tester, _right);
    await press(tester, _right);
    await press(tester, _left);
    expect(find.text('15 s'), findsOneWidget);
    await press(tester, _down);
    expect(_focusOn(tester, find.byKey(const ValueKey('sw'))), isTrue);
  });

  testWidgets('la fila larga se desplaza solo con foco', (tester) async {
    await pumpDesign(
      tester,
      Column(children: [
        RensiListRow(title: 'corta', autofocus: true, onPressed: () {}),
        RensiListRow(title: 'larga ' * 60, onPressed: () {}),
      ]),
    );
    final moving = find.descendant(
        of: find.byType(RensiMarquee), matching: find.byType(Transform));
    expect(moving, findsNothing);
    await press(tester, _down);
    expect(moving, findsOneWidget);
    expect(tester.takeException(), isNull);
    await press(tester, _up);
    expect(moving, findsNothing);
  });

  testWidgets('medidas del plan en TV y en móvil', (tester) async {
    Future<Map<String, Size>> measure(Size surface) async {
      await pumpDesign(
        tester,
        ListView(children: [
          Wrap(children: [
            RensiButton(
                key: const ValueKey('boton'), label: 'Uno', onPressed: () {}),
            RensiIconButton(
                key: const ValueKey('icono'),
                icon: RensiIcons.play,
                label: 'Ver',
                onPressed: () {}),
            RensiPill(
                key: const ValueKey('pildora'), label: 'Uno', onPressed: () {}),
          ]),
          RensiListRow(
              key: const ValueKey('fila'), title: 'Uno', onPressed: () {}),
          RensiListRow(
              key: const ValueKey('alta'),
              title: 'Uno',
              subtitle: 'Ayuda',
              onPressed: () {}),
          Align(
              alignment: Alignment.topLeft,
              child: RensiPosterCard(
                  key: const ValueKey('poster'),
                  title: 'Uno',
                  onPressed: () {})),
        ]),
        surface: surface,
      );
      return {
        for (final k in ['boton', 'icono', 'pildora', 'fila', 'alta', 'poster'])
          k: tester.getSize(find.byKey(ValueKey(k))),
        'imagen': tester.getSize(find.byType(RensiArtwork)),
      };
    }

    final tv = await measure(tvSurface);
    expect(tv['boton']!.height, 44);
    expect(tv['icono'], const Size(44, 44));
    expect(tv['pildora']!.height, 32);
    expect(tv['fila']!.height, 44);
    expect(tv['alta']!.height, 60);
    expect(tv['imagen'], const Size(110, 165));
    expect(tv['poster'], const Size(120, 194));

    final phone = await measure(phoneSurface);
    expect(phone['boton']!.height, 48);
    expect(phone['icono'], const Size(48, 48));
    expect(phone['pildora']!.height, greaterThanOrEqualTo(48),
        reason: 'objetivo táctil');
    expect(phone['fila']!.height, 56);
    expect(phone['alta']!.height, 72);
    expect(phone['imagen'], const Size(112, 168));
  });

  testWidgets('estado de error: siempre hay algo que pulsar', (tester) async {
    var retries = 0;
    for (final s in [tvSurface, phoneSurface]) {
      await pumpDesign(
          tester,
          RensiStateView.error(
              message: 'La lista no respondió. ' * 6,
              onAction: () => retries++,
              onSecondary: () {}),
          surface: s);
      expect(tester.takeException(), isNull);
      await press(tester, _ok);
    }
    expect(retries, 2);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('sizeOf coincide con lo que miden las tarjetas a 1,0 y a 1,3',
      (tester) async {
    for (final scale in [1.0, 1.3]) {
      RensiDisplay.instance.debugSet(tvTextScale: scale);
      late Size poster, wide;
      await pumpDesign(
        tester,
        Builder(builder: (context) {
          poster = RensiPosterCard.sizeOf(context);
          wide = RensiLandscapeCard.sizeOf(context);
          return Wrap(children: [
            RensiPosterCard(title: 'Uno', onPressed: () {}),
            RensiLandscapeCard(title: 'Uno', subtitle: 'dos', onPressed: () {}),
          ]);
        }),
      );
      final p = tester.getSize(find.byType(RensiPosterCard));
      final w = tester.getSize(find.byType(RensiLandscapeCard));
      expect(p.width, poster.width);
      expect(w.width, wide.width);
      expect(p.height, lessThanOrEqualTo(poster.height));
      expect(w.height, lessThanOrEqualTo(wide.height));
      expect(poster.height - p.height, lessThan(2));
      expect(wide.height - w.height, lessThan(3));
    }
  });
}
