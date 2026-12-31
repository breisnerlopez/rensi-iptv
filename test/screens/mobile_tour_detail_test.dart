// Fichas y guía a los tamaños de teléfono y tableta, en vertical y apaisado, y
// girando con la pantalla abierta.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';

import 'detail/detail_harness.dart';
import 'epg/guide_support.dart';

const _sizes = {
  '360x800': Size(360, 800),
  '412x915': Size(412, 915),
  '800x1280': Size(800, 1280),
  '800x360': Size(800, 360),
  '915x412': Size(915, 412),
  '1280x800': Size(1280, 800),
};

FakeServices _services() => FakeServices(
      info: movieInfo,
      tmdbResult: movieTmdb,
      similar: similarMovies,
      fetched: seriesDetail({1: 8, 2: 10, 3: 6}),
    );

Future<void> _toEnd(WidgetTester t, String where) async {
  final view = find.byType(CustomScrollView).evaluate().isEmpty
      ? find.byType(Scrollable)
      : find.byType(CustomScrollView);
  for (var i = 0; i < 5; i++) {
    await t.drag(view.first, const Offset(0, -300), warnIfMissed: false);
    await calm(t);
    expect(t.takeException(), isNull, reason: where);
  }
}

void _cut(WidgetTester t, String where) {
  final out = {
    for (final e in find.byType(RichText).evaluate())
      if (e.renderObject case final RenderParagraph p when p.didExceedMaxLines)
        p.text.toPlainText(),
  };
  if (out.isNotEmpty) debugPrint('CORTADO $where: $out');
}

void main() {
  setUpAll(loadFonts);

  group('fichas', () {
    tearDown(tearDownDetail);
    for (final MapEntry(key: name, value: size) in _sizes.entries) {
      for (final (screen, build) in [
        ('pelicula', () => MovieScreen(contentItem: movieItem())),
        ('serie', () => SeriesScreen(contentItem: seriesItem())),
      ]) {
        testWidgets('$name · $screen', (t) async {
          await setUpDetail(_services()..rows['m1'] = seen('m1', 67, 125),
              tv: false);
          await openDetail(t, build(), dp: size);
          expect(t.takeException(), isNull);
          _cut(t, '$name $screen');
          await shot(t, 'recorrido/ficha-${screen}_$name.png');
          await _toEnd(t, '$name $screen');
          await shot(t, 'recorrido/ficha-${screen}_${name}_fin.png');
          // Girar con la ficha abierta no la cierra ni desborda.
          t.view.physicalSize = size.flipped * 2;
          await calm(t);
          expect(t.takeException(), isNull, reason: 'al girar');
          expect(find.text('ORIGEN'), findsNothing);
        });
      }
    }
  });

  group('guía', () {
    for (final MapEntry(key: name, value: size) in _sizes.entries) {
      testWidgets(name, (t) async {
        await setUpHarness(tv: false);
        await t.runAsync(() => setUpGuide(channels: 40));
        addTearDown(() => t.runAsync(tearDownGuide));
        t.view
          ..devicePixelRatio = 2
          ..physicalSize = size * 2
          ..padding = const FakeViewPadding(top: 64, bottom: 48);
        addTearDown(t.view.reset);
        final store = FakeEpgStore();
        await pumpScreen(
          t,
          EpgGuideScreen(
              store: store, clock: () => guideNow, tune: (_, __) {}),
          size: null,
        );
        await calm(t);
        expect(t.takeException(), isNull);
        _cut(t, '$name guía');
        await shot(t, 'recorrido/guia_$name.png');
        await t.dragFrom(
            Offset(size.width / 2, size.height * 0.7), const Offset(-120, -200));
        await calm(t);
        expect(t.takeException(), isNull);
        t.view.physicalSize = size.flipped * 2;
        await calm(t);
        expect(t.takeException(), isNull, reason: 'al girar');
        await shot(t, 'recorrido/guia_${name}_girada.png');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 31));
      });
    }
  });
}
