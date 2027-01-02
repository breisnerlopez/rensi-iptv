// «Detalles con alma» en las fichas: una frase junto al botón principal, o
// ninguna. Encendido y apagado, prioridad, «sin dato, nada», sin saltos.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import '../../alma/cero_impacto.dart';
import 'detail_harness.dart';

const _line = ValueKey('ficha:alma');
const _playKey = ValueKey('f:ficha:reproducir');

String? _text(WidgetTester tester) {
  final f = find.byKey(_line);
  return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
}

FakeServices _movie({bool duration = true}) => FakeServices(
  info: duration ? movieInfo : null,
  tmdbResult: movieTmdb,
  similar: similarMovies,
);

Future<void> _openMovie(
  WidgetTester tester,
  FakeServices s, {
  bool tv = true,
  bool on = true,
  Locale? locale,
  double textScale = 1,
  Size? dp,
}) async {
  await setUpDetail(s, tv: tv);
  if (!on) await almaDetalles.write(false);
  await openDetail(
    tester,
    MovieScreen(contentItem: movieItem()),
    dp: dp ?? (tv ? tvDp : phoneDp),
    locale: locale,
    textScale: textScale,
  );
}

Future<void> _openSeries(
  WidgetTester tester,
  FakeServices s, {
  bool tv = true,
  bool on = true,
  Locale? locale,
  double textScale = 1,
}) async {
  await setUpDetail(s, tv: tv);
  if (!on) await almaDetalles.write(false);
  await openDetail(
    tester,
    SeriesScreen(contentItem: seriesItem()),
    dp: tv ? tvDp : phoneDp,
    locale: locale,
    textScale: textScale,
  );
}

FakeServices _series(SeriesDetail d) =>
    FakeServices(fetched: d, tmdbResult: movieTmdb);

WatchHistory _done(String id, {DateTime? at, bool byHand = false}) =>
    seen(id, byHand ? 125 : 124, 125, at: at ?? DateTime(2026, 5, 1))
      ..watchedAt = at ?? DateTime(2026, 5, 1);

WatchHistory _ep(String id, int minutes, {DateTime? at}) {
  final h = seen(id, minutes, 47, at: at ?? DateTime(2026, 5, 1));
  if (minutes >= 46) h.watchedAt = h.lastWatched;
  return h;
}

double _top(WidgetTester tester, String key) =>
    tester.getTopLeft(find.byKey(ValueKey(key))).dy;

void main() {
  setUp(() => AlmaSwitches.debugSet(AlmaSwitches.off));
  tearDown(tearDownDetail);

  group('película', () {
    testWidgets('sin ver: la hora a la que acabaría', (tester) async {
      await _openMovie(tester, _movie());
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
      expect(find.byKey(_line), findsOneWidget);
      await shot(tester, 'fichas/alma_pelicula_tv.png');
      expect(tester.takeException(), isNull);
    });

    testWidgets('apagado: ni frase ni hueco, la ficha como estaba', (
      tester,
    ) async {
      await _openMovie(tester, _movie(), on: false);
      expect(find.byKey(_line), findsNothing);
      expect(find.byType(AlmaVisible), findsNothing);
      expectSinJuegos(tester);
      final off = _top(tester, 'f:ficha:mi-lista');
      final play = _top(tester, 'f:ficha:reproducir');
      final m = tester.getSize(find.byKey(_playKey)).height;
      expect(off - play, m + 8, reason: 'los 8 px de siempre entre filas');
      final data = tester.getSemantics(find.byKey(_playKey)).getSemanticsData();
      expect(data.hint, isEmpty);
      expect(data.label, 'Reproducir');
    });

    testWidgets('sin duración: nada, pero el hueco no cambia', (tester) async {
      await _openMovie(tester, _movie(duration: false));
      expect(find.byKey(_line), findsNothing);
      final gap =
          _top(tester, 'f:ficha:mi-lista') - _top(tester, 'f:ficha:reproducir');
      await tearDownDetail();
      AlmaSwitches.debugSet(AlmaSwitches.off);
      await _openMovie(tester, _movie());
      expect(find.byKey(_line), findsOneWidget);
      expect(
        _top(tester, 'f:ficha:mi-lista') - _top(tester, 'f:ficha:reproducir'),
        gap,
        reason: 'con frase o sin ella, los botones en su sitio',
      );
    });

    testWidgets('a medias hace poco: con lo que queda', (tester) async {
      final s = _movie()
        ..rows['m1'] = seen(
          'm1',
          67,
          125,
          at: DateTime.now().subtract(const Duration(minutes: 20)),
        );
      await _openMovie(tester, s);
      expect(_text(tester), startsWith('Si sigues ahora, termina'));
      expect(find.text('Reanudar · quedan 58 min'), findsOneWidget);
    });

    testWidgets('a medias hace un mes: gana cuándo se dejó', (tester) async {
      final s = _movie()
        ..rows['m1'] = seen(
          'm1',
          67,
          125,
          at: DateTime.now().subtract(const Duration(days: 30)),
        );
      await _openMovie(tester, s);
      expect(_text(tester), 'Lo dejaste hace 4 semanas');
      expect(find.byKey(_line), findsOneWidget, reason: 'una sola frase');
    });

    testWidgets('vista hace más de un año: lo dice; a mano o sin fecha, no', (
      tester,
    ) async {
      final at = DateTime.now().subtract(const Duration(days: 400));
      await _openMovie(tester, _movie()..rows['m1'] = _done('m1', at: at));
      expect(_text(tester), 'La viste hace un año');
      expect(find.text('Volver a ver'), findsOneWidget);

      await tearDownDetail();
      await _openMovie(
        tester,
        _movie()..rows['m1'] = _done('m1', at: at, byHand: true),
      );
      expect(find.byKey(_line), findsNothing, reason: 'marcada a mano');

      await tearDownDetail();
      await _openMovie(tester, _movie()..rows['m1'] = seen('m1', 124, 125));
      expect(find.byKey(_line), findsNothing, reason: 'sin fecha');
    });

    testWidgets('la frase llega sin mover el foco y se lee con el botón', (
      tester,
    ) async {
      final s = _movie();
      await _openMovie(tester, s);
      expect(focusKey(), 'f:ficha:reproducir');
      final semantics = tester
          .getSemantics(find.byKey(_playKey))
          .getSemanticsData();
      expect(semantics.label, contains('Reproducir'));
      expect(semantics.hint, startsWith('Si empiezas ahora'));
      // Suelta no se repite.
      expect(find.bySemanticsLabel(RegExp('Si empiezas ahora')), findsNothing);

      // Cambia el historial con la ficha abierta: otra frase, mismo foco.
      s.rows['m1'] = seen(
        'm1',
        67,
        125,
        at: DateTime.now().subtract(const Duration(days: 30)),
      );
      final before = _top(tester, 'f:ficha:mi-lista');
      EventBus().emit('history_changed', null);
      await calm(tester);
      expect(_text(tester), 'Lo dejaste hace 4 semanas');
      expect(focusKey(), 'f:ficha:reproducir');
      expect(_top(tester, 'f:ficha:mi-lista'), before);
    });

    testWidgets('teléfono: bajo el botón, encendido y apagado', (tester) async {
      await _openMovie(tester, _movie(), tv: false);
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
      await shot(tester, 'fichas/alma_pelicula_movil.png');
      expect(tester.takeException(), isNull);
      await tearDownDetail();
      await _openMovie(tester, _movie(), tv: false, on: false);
      expect(find.byKey(_line), findsNothing);
    });
  });

  group('serie', () {
    testWidgets('sin empezar: hora de fin del primer episodio', (tester) async {
      await _openSeries(tester, _series(seriesDetail({1: 8, 2: 10})));
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
      await shot(tester, 'fichas/alma_serie_tv.png');
      expect(tester.takeException(), isNull);
    });

    testWidgets('apagado: nada', (tester) async {
      final s = _series(seriesDetail({1: 8, 2: 10}))
        ..rows['s1e1'] = _ep('s1e1', 47);
      await _openSeries(tester, s, on: false);
      expect(find.byKey(_line), findsNothing);
      expect(find.byType(AlmaVisible), findsNothing);
      expectSinJuegos(tester);
      expect(
        tester.getSemantics(find.byKey(_playKey)).getSemanticsData().hint,
        isEmpty,
      );
    });

    testWidgets('quedan dos de la temporada: gana a «lo dejaste»', (
      tester,
    ) async {
      final old = DateTime.now().subtract(const Duration(days: 30));
      final s = _series(seriesDetail({1: 8, 2: 10}));
      for (var n = 1; n <= 6; n++) {
        s.rows['s1e$n'] = _ep('s1e$n', 47, at: old);
      }
      s.rows['s1e7'] = _ep('s1e7', 20, at: old.add(const Duration(hours: 1)));
      await _openSeries(tester, s);
      expect(find.text('Continuar T1 E7'), findsOneWidget);
      // 27 min del 7 + 47 del 8; la lista no consta como completa.
      expect(
        _text(tester),
        'Te quedan 2 episodios de esta temporada en tu lista · 1 h 14 min',
      );
      await shot(tester, 'fichas/alma_serie_tv_quedan.png');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a medias hace un mes, con la temporada por delante', (
      tester,
    ) async {
      final old = DateTime.now().subtract(const Duration(days: 30));
      final s = _series(seriesDetail({1: 8, 2: 10}))
        ..rows['s1e1'] = _ep('s1e1', 47, at: old)
        ..rows['s1e2'] = _ep('s1e2', 20, at: old.add(const Duration(hours: 1)));
      await _openSeries(tester, s);
      expect(_text(tester), 'Lo dejaste hace 4 semanas');
      expect(find.byKey(const ValueKey('ficha:progreso')), findsOneWidget);
    });

    testWidgets('temporada terminada, y luego la serie', (tester) async {
      final s = _series(seriesDetail({1: 3, 2: 2}));
      for (var n = 1; n <= 3; n++) {
        s.rows['s1e$n'] = _ep('s1e$n', 47, at: DateTime(2026, 5, n));
      }
      await _openSeries(tester, s);
      expect(find.text('Siguiente episodio · T2 E1'), findsOneWidget);
      expect(_text(tester), 'Temporada 1 terminada');

      await tearDownDetail();
      for (var n = 1; n <= 2; n++) {
        s.rows['s2e$n'] = _ep('s2e$n', 47, at: DateTime(2026, 6, n));
      }
      await _openSeries(tester, s);
      expect(_text(tester), 'Has visto todo lo que tiene tu lista');
      await shot(tester, 'fichas/alma_serie_tv_terminada.png');
    });

    testWidgets('teléfono: la frase bajo el botón', (tester) async {
      final s = _series(seriesDetail({1: 3, 2: 2}));
      for (var n = 1; n <= 3; n++) {
        s.rows['s1e$n'] = _ep('s1e$n', 47, at: DateTime(2026, 5, n));
      }
      await _openSeries(tester, s, tv: false);
      expect(_text(tester), 'Temporada 1 terminada');
      await shot(tester, 'fichas/alma_serie_movil.png');
      expect(tester.takeException(), isNull);
    });
  });

  group('sin desbordes', () {
    for (final lang in const [
      'ar',
      'de',
      'en',
      'fr',
      'hi',
      'pt',
      'ru',
      'tr',
      'zh',
      'es',
    ]) {
      testWidgets('$lang: la frase más larga, letra al 130 %, TV y teléfono', (
        tester,
      ) async {
        final old = DateTime.now().subtract(const Duration(days: 3));
        FakeServices series() {
          final s = _series(seriesDetail({1: 8, 2: 10}));
          for (var n = 1; n <= 6; n++) {
            s.rows['s1e$n'] = _ep('s1e$n', 47, at: old);
          }
          return s;
        }

        for (final tv in [true, false]) {
          await _openSeries(
            tester,
            series(),
            tv: tv,
            locale: Locale(lang),
            textScale: 1.3,
          );
          expect(_text(tester), contains('1'), reason: 'con su tiempo');
          expect(tester.takeException(), isNull, reason: '$lang tv=$tv serie');
          await tearDownDetail();
          await _openMovie(
            tester,
            _movie(),
            tv: tv,
            locale: Locale(lang),
            textScale: 1.3,
          );
          expect(find.byKey(_line), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '$lang tv=$tv peli');
          await tearDownDetail();
        }
      });
    }

    testWidgets('reloj de 12 horas', (tester) async {
      await _openMovie(tester, _movie(), locale: const Locale('en'));
      expect(_text(tester), matches(RegExp(r'ends (tomorrow )?at \d')));
      expect(_text(tester), matches(RegExp(r'[AP]M$')));
      expect(tester.takeException(), isNull);
    });
  });
}
