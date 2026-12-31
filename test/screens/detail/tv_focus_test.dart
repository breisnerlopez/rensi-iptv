import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';

import 'detail_harness.dart';

/// Lo que falló en una TV real de 55" (960×540 dp): foco apenas visible en el
/// botón principal, foco tapado por una barra fija y contenido inalcanzable.

const _play = 'f:ficha:reproducir';

FakeServices _services() => FakeServices(
  info: movieInfo,
  tmdbResult: movieTmdb,
  similar: similarMovies,
  fetched: seriesDetail({1: 12, 2: 8}),
);

Widget _screen(bool series) => series
    ? SeriesScreen(contentItem: seriesItem())
    : MovieScreen(contentItem: movieItem());

/// Dentro de la pantalla y sin nada pintado encima: ni barras fijas ni recorte.
void _expectUncovered(WidgetTester tester, String when) {
  expectFocusVisible();
  final box =
      FocusManager.instance.primaryFocus!.context!.findRenderObject()!
          as RenderBox;
  // La placa de la sinopsis sobresale 8 dp de su hueco, fuera del hit test.
  final r = focusRect().deflate(10);
  for (final p in [
    r.topLeft,
    r.topRight,
    r.center,
    r.bottomLeft,
    r.bottomRight,
  ]) {
    final hits = tester.hitTestOnBinding(p).path.map((e) => e.target);
    final inside = hits.any((t) {
      for (
        RenderObject? o = t is RenderObject ? t : null;
        o != null;
        o = o.parent
      ) {
        if (o == box) return true;
      }
      return false;
    });
    expect(inside, isTrue, reason: '$when: ${focusKey()} tapado en $p');
  }
}

Color _labelColor(WidgetTester tester) {
  final label = find.descendant(
    of: find.byKey(const ValueKey(_play)),
    matching: find.byType(RichText),
  );
  return tester.widgetList<RichText>(label).last.text.style!.color!;
}

void main() {
  tearDown(tearDownDetail);

  testWidgets('TV: el foco del botón principal es la placa clara', (
    tester,
  ) async {
    await setUpDetail(_services(), tv: true);
    await openDetail(tester, _screen(false));
    expect(focusKey(), _play);
    final context = tester.element(find.byType(MovieScreen));
    final plate = RensiToneData.plate(RensiColors.of(context)).primary;
    expect(_labelColor(tester), plate);
    await key(tester, derecha);
    expect(focusKey(), isNot(_play));
    expect(_labelColor(tester), isNot(plate));
  });

  for (final tv in [true, false]) {
    for (final series in [false, true]) {
      final name =
          '${series ? 'serie' : 'película'}, diseño ${tv ? 'de TV' : 'táctil'}';
      testWidgets('$name: la cruceta nunca deja el foco tapado', (
        tester,
      ) async {
        await setUpDetail(_services(), tv: tv);
        await openDetail(tester, _screen(series));
        for (final (k, n) in [(abajo, 'ABAJO'), (arriba, 'ARRIBA')]) {
          for (var i = 1; i <= 16; i++) {
            await key(tester, k);
            _expectUncovered(tester, '$n $i');
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('TV: ABAJO llega al final de la película', (tester) async {
    await setUpDetail(_services(), tv: true);
    await openDetail(tester, _screen(false));
    await key(tester, abajo, times: 6);
    expect(focusKey(), startsWith('f:ficha:similar:'));
    final page = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axis == Axis.vertical);
    // Solo puede quedar por debajo el margen de la página.
    expect(page.position.extentAfter, lessThan(48));
  });

  for (final series in [false, true]) {
    testWidgets(
      'TV: ATRÁS en el reproductor vuelve a la ficha (serie: $series)',
      (tester) async {
        await setUpDetail(_services(), tv: true);
        await openDetail(tester, _screen(series));
        final from = focusKey();
        await key(tester, okKey);
        expect(find.text('REPRODUCTOR'), findsOneWidget);
        await atras(tester);
        expect(find.text('REPRODUCTOR'), findsNothing);
        expect(find.text('ORIGEN'), findsNothing);
        expect(focusKey(), from);
      },
    );
  }
}
