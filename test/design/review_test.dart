// Fallos encontrados en la revisión del sistema de diseño: cada prueba falla sin
// su arreglo.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

import 'design_harness.dart';

void main() {
  setUpAll(loadDesignFonts);
  tearDown(() => RensiDisplay.instance.debugSet());

  // Bricolage es variable y su corte por defecto es 800: un `wght` 400 heredado
  // del tema dejaba finos todos los títulos.
  group('la negrita de las pantallas antiguas se ve', () {
    double width(WidgetTester t, String k) =>
        t.getSize(find.byKey(ValueKey(k))).width;

    for (final (name, theme, wrap) in [
      ('oscuro', AppThemes.themeFor(Brightness.dark), false),
      ('claro', AppThemes.themeFor(Brightness.light), false),
      ('TV', AppThemes.applyTvOverrides(AppThemes.themeFor(Brightness.dark)),
          false),
      ('dentro de RensiScreen', AppThemes.themeFor(Brightness.dark), true),
    ]) {
      testWidgets(name, (tester) async {
        const title = TextStyle(
            fontFamily: RensiFonts.display,
            fontSize: 28,
            fontWeight: FontWeight.w800);
        Text sample(String key, TextStyle style) =>
            Text('El último invierno', key: ValueKey(key), style: style);
        TextStyle axis(TextStyle s, double w) =>
            s.copyWith(fontVariations: [FontVariation('wght', w)]);
        await pumpDesign(
          tester,
          Column(children: [
            sample('titulo', title),
            sample('titulo-800', axis(title, 800)),
            sample('titulo-400', axis(title, 400)),
          ]),
          surface: phoneSurface,
          raw: !wrap,
          theme: theme,
        );
        expect(width(tester, 'titulo-800'),
            greaterThan(width(tester, 'titulo-400')));
        expect(width(tester, 'titulo'), width(tester, 'titulo-800'));
      });
    }

    test('ningún estilo del tema lleva el eje de peso', () {
      final t = AppThemes.darkTheme.textTheme;
      for (final s in [
        t.displayLarge, t.headlineSmall, t.titleLarge, t.titleMedium, //
        t.bodyLarge, t.bodyMedium, t.bodySmall, t.labelLarge, t.labelSmall,
      ]) {
        expect((s!.fontVariations ?? const []).where((v) => v.axis == 'wght'),
            isEmpty);
      }
    });
  });

  group('el anillo se distingue sobre blanco', () {
    Future<List<Color>> scan(WidgetTester tester, Widget ring) async {
      const boundary = ValueKey('captura');
      await pumpDesign(
        tester,
        RepaintBoundary(
          key: boundary,
          child: ColoredBox(color: Colors.white, child: Center(child: ring)),
        ),
        raw: true,
      );
      await tester.pumpAndSettle();
      final render = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(boundary));
      final box = tester.getRect(find.byKey(const ValueKey('blanco')));
      late ByteData data;
      late int w;
      await tester.runAsync(() async {
        final image = await render.toImage(pixelRatio: 2);
        w = image.width;
        data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      });
      // De 10 dp fuera del hijo hasta 2 dp dentro, a media altura.
      final y = (box.center.dy * 2).round();
      return [
        for (var x = ((box.left - 10) * 2).round();
            x < ((box.left + 2) * 2).round();
            x++)
          Color.fromARGB(255, data.getUint8((y * w + x) * 4),
              data.getUint8((y * w + x) * 4 + 1),
              data.getUint8((y * w + x) * 4 + 2)),
      ];
    }

    void check(List<Color> line) {
      final cream = RensiColors.dark().focus;
      bool dark(Color c) => rensiContrast(c, cream) > 7;
      final first = line.indexWhere(dark);
      final last = line.lastIndexWhere(dark);
      expect(first, isNonNegative, reason: 'sin línea oscura: $line');
      // Entre las dos líneas oscuras queda la crema, de 3 dp (6 px).
      final between = [
        for (var i = first; i <= last; i++)
          if (rensiContrast(line[i], cream) < 1.1) line[i],
      ];
      expect(between.length, inInclusiveRange(5, 7), reason: '$line');
    }

    Widget white() => const ColoredBox(
        key: ValueKey('blanco'),
        color: Colors.white,
        child: SizedBox(width: 160, height: 60));

    testWidgets('FocusHighlight', (tester) async {
      check(await scan(
        tester,
        FocusHighlight(child: Focus(autofocus: true, child: white())),
      ));
    });

    testWidgets('RensiFocusable', (tester) async {
      check(await scan(
        tester,
        RensiFocusable(
          kind: RensiFocusKind.ring,
          autofocus: true,
          onPressed: () {},
          child: white(),
        ),
      ));
    });
  });

  group('la cruceta no se salta una fila corta', () {
    String? where() {
      String? card;
      FocusManager.instance.primaryFocus!.context!.visitAncestorElements((e) {
        final w = e.widget;
        if (w is RensiPosterCard) card = w.title;
        return card == null;
      });
      return card;
    }

    Widget rail(String id, int n) => RensiCarousel.posters(
          id: 'corto:$id',
          title: id,
          itemCount: n,
          itemBuilder: (_, i) => RensiPosterCard(
            title: '$id$i',
            autofocus: id == 'A' && i == 0,
            onPressed: () {},
          ),
        );

    for (final lazy in [false, true]) {
      testWidgets('carril de uno en medio (perezosa: $lazy)', (tester) async {
        for (final id in ['A', 'B', 'C']) {
          RensiFocusMemory.forget('corto:$id');
        }
        final rails = [rail('A', 12), rail('B', 1), rail('C', 12)];
        await pumpDesign(
          tester,
          lazy
              ? ListView(children: rails)
              : SingleChildScrollView(child: Column(children: rails)),
        );
        for (var i = 0; i < 5; i++) {
          await press(tester, LogicalKeyboardKey.arrowRight);
        }
        expect(where(), 'A5');
        await press(tester, LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(where(), 'B0');
        await press(tester, LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(where(), startsWith('C'));
        await press(tester, LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(where(), 'B0');
        await press(tester, LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(where(), 'A5');
      });
    }

    testWidgets('una columna vecina no cuenta como fila intermedia',
        (tester) async {
      Widget button(String id, {bool first = false}) => RensiButton(
          key: ValueKey(id), label: id, autofocus: first, onPressed: () {});
      await pumpDesign(
        tester,
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 200,
            child: Column(children: [
              button('i1', first: true),
              const SizedBox(height: 120),
              button('i2'),
            ]),
          ),
          SizedBox(
            width: 200,
            child: Column(children: [
              const SizedBox(height: 60),
              button('d1'),
            ]),
          ),
        ]),
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedRect(tester),
          rectMoreOrLessEquals(tester.getRect(find.byKey(const ValueKey('i2')))));
    });
  });

  testWidgets('con raíl, volver atrás deja la tarjeta alineada con su cabecera',
      (tester) async {
    RensiFocusMemory.forget('margen');
    await pumpDesign(
      tester,
      Row(children: [
        const SizedBox(width: 64),
        Expanded(
          child: RensiCarousel.posters(
            id: 'margen',
            itemCount: 20,
            leading: 16,
            itemBuilder: (_, i) => RensiPosterCard(
                title: '$i', autofocus: i == 0, onPressed: () {}),
          ),
        ),
      ]),
    );
    final start = focusedRect(tester).left;
    for (var i = 0; i < 9; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    for (var i = 0; i < 7; i++) {
      await press(tester, LogicalKeyboardKey.arrowLeft);
    }
    await tester.pumpAndSettle();
    expect(focusedRect(tester).left, closeTo(start, 0.5));
  });

  for (final factor in [0.85, 2.0]) {
    testWidgets('tableta apaisada: el texto del sistema (×$factor) manda',
        (tester) async {
      late double drawn;
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(
            size: const Size(1280, 800), textScaler: TextScaler.linear(factor)),
        child: RensiLegacyTextBridge(
          child: Builder(builder: (context) {
            drawn = MediaQuery.textScalerOf(context).scale(14);
            return const SizedBox();
          }),
        ),
      ));
      expect(drawn, 14 * factor);
    });
  }

  for (final (surface, scale) in [
    (const Size(360, 800), 1.3),
    (phoneSurface, 1.0),
    (tvSurface, 1.3),
  ]) {
    testWidgets('fila con valor largo: no desborda en $surface',
        (tester) async {
      RensiDisplay.instance.debugSet(tvTextScale: scale);
      await pumpDesign(
        tester,
        MediaQuery(
          data: MediaQueryData(
              size: surface,
              textScaler: TextScaler.linear(scale),
              navigationMode: surface == tvSurface
                  ? NavigationMode.directional
                  : NavigationMode.traditional),
          child: Center(
            child: SizedBox(
              width: surface == tvSurface ? 320 : surface.width - 32,
              child: RensiListRow.stepper(
                title: 'Decodificación de vídeo',
                value: 'Automático (recomendado) con respaldo',
                onStep: (_) {},
              ),
            ),
          ),
        ),
        surface: surface,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('un diálogo largo se lee entero con la cruceta', (tester) async {
    await pumpDesign(tester, Builder(builder: (context) {
      return RensiButton(
        label: 'abrir',
        autofocus: true,
        onPressed: () => showRensiDialog<bool>(
          context,
          title: 'Condiciones',
          message: List.filled(60, 'Un renglón que hay que poder leer.').join(' '),
          actions: const [RensiDialogAction(label: 'Vale', value: true)],
        ),
      );
    }));
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position;
    expect(position.maxScrollExtent, greaterThan(100));
    for (var i = 0; i < 20; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(position.pixels, position.maxScrollExtent);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(position.pixels, lessThan(position.maxScrollExtent));
    // El foco no salió del botón: OK cierra.
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('Condiciones'), findsNothing);
  });

  testWidgets('sobre vídeo, Material también es oscuro con tema claro',
      (tester) async {
    late ThemeData theme;
    late Color icon;
    await pumpDesign(
      tester,
      RensiDarkScope(child: Builder(builder: (context) {
        theme = Theme.of(context);
        icon = IconTheme.of(context).color!;
        return const SizedBox();
      })),
      theme: AppThemes.themeFor(Brightness.light, accent: RensiAccents.all[2]),
      surface: phoneSurface,
      raw: true,
    );
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.onSurface.computeLuminance(), greaterThan(0.7));
    expect(icon.computeLuminance(), greaterThan(0.3));
    expect(theme.extension<RensiColors>()!.accent, RensiAccents.all[2].accent);
  });

  testWidgets('menú: con la primera apagada y el resto destructivo hay foco',
      (tester) async {
    await pumpDesign(tester, Builder(builder: (context) {
      return RensiButton(
        label: 'abrir',
        autofocus: true,
        onPressed: () => showRensiMenu<int>(context, items: const [
          RensiMenuItem(label: 'Compartir', value: 0, enabled: false),
          RensiMenuItem(label: 'Borrar', value: 1, destructive: true),
        ]),
      );
    }));
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
        focusedRect(tester).center,
        tester.getRect(find.byKey(const ValueKey('f:menu:1'))).center);
  });
}
