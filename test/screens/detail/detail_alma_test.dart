// «Detalles con alma» en las fichas: una frase junto al botón principal, o
// ninguna. Encendido y apagado, prioridad, «sin dato, nada», sin saltos, sin
// frases cortadas.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/screens/detail/detail_alma.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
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

/// La frase pintada cabe entera: sin puntos suspensivos.
void _expectWhole(WidgetTester tester, String reason) {
  final p = tester.renderObject<RenderParagraph>(
    find.descendant(of: find.byKey(_line), matching: find.byType(RichText)),
  );
  expect(p.didExceedMaxLines, isFalse, reason: '$reason: «${_text(tester)}»');
}

/// El historial tarda: la ficha se pinta antes de tenerlo.
class _Slow extends FakeServices {
  _Slow({super.info, super.tmdbResult});
  final ready = Completer<void>();

  @override
  Future<WatchHistory?> history(String streamId) async {
    await ready.future;
    return super.history(streamId);
  }
}

/// TMDb conoce los episodios de cada temporada.
class _Known extends FakeServices {
  _Known(this.counts, {super.fetched, super.tmdbResult});
  final Map<int, int> counts;

  @override
  Future<List<TmdbEpisodeInfo>> tmdbSeason(
    int tmdbId,
    int season,
    Locale locale,
  ) async => [
    for (var n = 1; n <= (counts[season] ?? 0); n++)
      TmdbEpisodeInfo(number: n, name: 'E$n'),
  ];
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
}) async {
  await setUpDetail(s, tv: tv);
  if (!on) await almaDetalles.write(false);
  await openDetail(
    tester,
    MovieScreen(contentItem: movieItem()),
    dp: tv ? tvDp : phoneDp,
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
  setUp(() {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    debugDetailAlmaNow = null;
  });
  tearDown(() async {
    debugDetailAlmaNow = null;
    await tearDownDetail();
  });

  group('película', () {
    testWidgets('sin ver: la hora a la que acabaría', (tester) async {
      await _openMovie(tester, _movie());
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
      expect(find.byKey(_line), findsOneWidget);
      _expectWhole(tester, 'película TV');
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

    for (final tv in [true, false]) {
      testWidgets('primera ficha de la sesión con el historial lento: nada '
          'salta cuando llega (${tv ? 'TV' : 'teléfono'})', (tester) async {
        final s = _Slow(info: movieInfo, tmdbResult: movieTmdb)
          ..rows['m1'] = seen(
            'm1',
            67,
            125,
            at: DateTime.now().subtract(const Duration(days: 30)),
          );
        // Nadie ha leído aún los interruptores en esta sesión.
        expect(AlmaSwitches.now.detalles, isFalse);
        await _openMovie(tester, s, tv: tv);
        expect(AlmaSwitches.now.detalles, isTrue, reason: 'leído ya');
        expect(
          find.text('Reproducir'),
          findsOneWidget,
          reason: 'sin historial',
        );
        final play = _top(tester, 'f:ficha:reproducir');
        final list = _top(tester, 'f:ficha:mi-lista');

        s.ready.complete();
        await calm(tester);
        expect(find.text('Reanudar · quedan 58 min'), findsOneWidget);
        expect(_text(tester), startsWith('Lo dejaste hace 4 semanas'));
        expect(_top(tester, 'f:ficha:mi-lista'), list);
        expect(_top(tester, 'f:ficha:reproducir'), play);
      });
    }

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

    testWidgets('a medias hace un mes: cuándo se dejó, sin tapar la hora', (
      tester,
    ) async {
      final s = _movie()
        ..rows['m1'] = seen(
          'm1',
          67,
          125,
          at: DateTime.now().subtract(const Duration(days: 30)),
        );
      await _openMovie(tester, s);
      expect(
        _text(tester),
        matches(RegExp(r'^Lo dejaste hace 4 semanas · termina (mañana )?a ')),
      );
      expect(find.byKey(_line), findsOneWidget, reason: 'una sola frase');
      _expectWhole(tester, 'película TV');
    });

    testWidgets('vista: desde cuándo consta y la hora para verla otra vez; '
        'marcada a mano o sin fecha, solo la hora', (tester) async {
      final at = DateTime.now().subtract(const Duration(days: 400));
      await _openMovie(tester, _movie()..rows['m1'] = _done('m1', at: at));
      expect(
        _text(tester),
        startsWith(
          'Marcada como vista hace un año · si empiezas ahora, termina',
        ),
      );
      expect(find.text('Volver a ver'), findsOneWidget);
      _expectWhole(tester, 'película TV');

      await tearDownDetail();
      await _openMovie(
        tester,
        _movie()..rows['m1'] = _done('m1', at: at, byHand: true),
      );
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));

      await tearDownDetail();
      await _openMovie(tester, _movie()..rows['m1'] = seen('m1', 124, 125));
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
    });

    testWidgets('marcada a mano sin duración conocida: la duración de la fila '
        'es simbólica y NO da una hora', (tester) async {
      debugDetailAlmaNow = () => DateTime(2027, 1, 5, 19, 34);
      final at = DateTime(2026, 1, 3);
      // 1 h simbólica (ficha) y 1 min simbólico (catálogo).
      for (final minutes in const [60, 1]) {
        final row = seen('m1', minutes, minutes, at: at)..watchedAt = at;
        await _openMovie(tester, _movie(duration: false)..rows['m1'] = row);
        expect(find.text('Volver a ver'), findsOneWidget);
        expect(find.byKey(_line), findsNothing, reason: '$minutes min');
        await tearDownDetail();
      }
      // Reabierta unos segundos: la posición ya no delata el marcado, pero
      // sin duración en la ficha un total clavado en el simbólico no da hora.
      for (final total in const [60, 1]) {
        final row = WatchHistory(
          playlistId: 'lista',
          contentType: ContentType.vod,
          streamId: 'm1',
          title: 'm1',
          watchDuration: const Duration(seconds: 40),
          totalDuration: Duration(minutes: total),
          lastWatched: DateTime(2027, 1, 5, 19),
        )..watchedAt = at;
        await _openMovie(tester, _movie(duration: false)..rows['m1'] = row);
        // Puede decir desde cuándo consta como vista; la hora, nunca.
        expect(
          _text(tester) ?? '',
          isNot(contains('termina')),
          reason: 'total $total min',
        );
        await tearDownDetail();
      }
      // Con duración real de la ficha (2 h 5 min), la hora sale de ella.
      final row = seen('m1', 60, 60, at: at)..watchedAt = at;
      await _openMovie(tester, _movie()..rows['m1'] = row);
      expect(_text(tester), 'Si empiezas ahora, termina a las 21:39');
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
      expect(_text(tester), startsWith('Lo dejaste hace 4 semanas'));
      expect(focusKey(), 'f:ficha:reproducir');
      expect(_top(tester, 'f:ficha:mi-lista'), before);
    });

    testWidgets('la hora no se queda rancia: se recalcula cuando el botón '
        'recupera el foco y al volver a la ficha', (tester) async {
      var now = DateTime(2027, 1, 5, 20, 0);
      debugDetailAlmaNow = () => now;
      await _openMovie(tester, _movie());
      expect(_text(tester), 'Si empiezas ahora, termina a las 22:05');

      now = DateTime(2027, 1, 5, 20, 40);
      await tester.pump(const Duration(minutes: 1));
      expect(_text(tester), contains('22:05'), reason: 'sin temporizador');
      await key(tester, derecha);
      await key(tester, izquierda);
      expect(focusKey(), 'f:ficha:reproducir');
      expect(_text(tester), 'Si empiezas ahora, termina a las 22:45');

      // Otra pantalla encima y vuelta.
      now = DateTime(2027, 1, 5, 23, 0);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(
        nav.push(MaterialPageRoute<void>(builder: (_) => const Text('ENCIMA'))),
      );
      await calm(tester);
      await atras(tester);
      expect(_text(tester), 'Si empiezas ahora, termina mañana a la 1:05');
    });

    testWidgets('teléfono: bajo el botón; vuelve de otra pantalla con la hora '
        'al día; apagado, nada', (tester) async {
      var now = DateTime(2027, 1, 5, 20, 0);
      debugDetailAlmaNow = () => now;
      await _openMovie(tester, _movie(), tv: false);
      expect(_text(tester), 'Si empiezas ahora, termina a las 22:05');
      _expectWhole(tester, 'película teléfono');
      await shot(tester, 'fichas/alma_pelicula_movil.png');
      expect(tester.takeException(), isNull);

      now = DateTime(2027, 1, 5, 20, 40);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      unawaited(
        nav.push(MaterialPageRoute<void>(builder: (_) => const Text('ENCIMA'))),
      );
      await calm(tester);
      await atras(tester);
      expect(_text(tester), 'Si empiezas ahora, termina a las 22:45');

      await tearDownDetail();
      await _openMovie(tester, _movie(), tv: false, on: false);
      expect(find.byKey(_line), findsNothing);
    });
  });

  group('serie', () {
    testWidgets('sin empezar: hora de fin del primer episodio', (tester) async {
      await _openSeries(tester, _series(seriesDetail({1: 8, 2: 10})));
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
      _expectWhole(tester, 'serie TV');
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

    testWidgets('quedan dos de la temporada: gana a «lo dejaste»; con la '
        'temporada confirmada, «para acabar»', (tester) async {
      final old = DateTime.now().subtract(const Duration(days: 30));
      FakeServices fill(FakeServices s) {
        for (var n = 1; n <= 6; n++) {
          s.rows['s1e$n'] = _ep('s1e$n', 47, at: old);
        }
        s.rows['s1e7'] = _ep('s1e7', 20, at: old.add(const Duration(hours: 1)));
        return s;
      }

      await _openSeries(tester, fill(_series(seriesDetail({1: 8, 2: 10}))));
      expect(find.text('Continuar T1 E7'), findsOneWidget);
      // 27 min del 7 + 47 del 8; la lista no consta como completa.
      expect(
        _text(tester),
        'Te quedan 2 episodios de esta temporada en tu lista · 1 h 14 min',
      );
      _expectWhole(tester, 'serie TV');
      await shot(tester, 'fichas/alma_serie_tv_quedan.png');
      expect(tester.takeException(), isNull);

      await tearDownDetail();
      await _openSeries(
        tester,
        fill(
          _Known(
            {1: 8},
            fetched: seriesDetail({1: 8, 2: 10}),
            tmdbResult: movieTmdb,
          ),
        ),
      );
      expect(
        _text(tester),
        'Te quedan 2 episodios para acabar la temporada · 1 h 14 min',
      );

      await tearDownDetail();
      await _openSeries(
        tester,
        fill(
          _Known(
            {1: 10},
            fetched: seriesDetail({1: 8, 2: 10}),
            tmdbResult: movieTmdb,
          ),
        ),
      );
      expect(
        _text(tester),
        startsWith('Te quedan 2 episodios de esta temporada en tu lista'),
        reason: 'TMDb dice 10 y la lista tiene 8',
      );
    });

    testWidgets('a medias hace un mes, con la temporada por delante', (
      tester,
    ) async {
      final old = DateTime.now().subtract(const Duration(days: 30));
      final s = _series(seriesDetail({1: 8, 2: 10}))
        ..rows['s1e1'] = _ep('s1e1', 47, at: old)
        ..rows['s1e2'] = _ep('s1e2', 20, at: old.add(const Duration(hours: 1)));
      await _openSeries(tester, s);
      expect(
        _text(tester),
        matches(RegExp(r'^Lo dejaste hace 4 semanas · termina (mañana )?a ')),
      );
      _expectWhole(tester, 'serie TV');
      expect(find.byKey(const ValueKey('ficha:progreso')), findsOneWidget);
    });

    testWidgets('temporada terminada solo con la temporada confirmada; '
        'después, la lista entera', (tester) async {
      FakeServices fill(FakeServices s) {
        for (var n = 1; n <= 3; n++) {
          s.rows['s1e$n'] = _ep('s1e$n', 46, at: DateTime(2026, 5, n));
        }
        return s;
      }

      // Sin datos de la T1: no se afirma; queda la hora.
      await _openSeries(tester, fill(_series(seriesDetail({1: 3, 2: 2}))));
      expect(find.text('Siguiente episodio · T2 E1'), findsOneWidget);
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));

      // Con la T1 cargada de TMDb (se carga al mirarla).
      await tearDownDetail();
      final s = fill(
        _Known(
          {1: 3, 2: 2},
          fetched: seriesDetail({1: 3, 2: 2}),
          tmdbResult: movieTmdb,
        ),
      );
      await _openSeries(tester, s);
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));
      await key(tester, izquierda);
      await key(tester, arriba);
      await tester.pump(const Duration(seconds: 1));
      await calm(tester);
      expect(_text(tester), 'Temporada 1 terminada');

      // Marcada vista en bloque (posición clavada en la duración): no se dice.
      for (var n = 1; n <= 3; n++) {
        s.rows['s1e$n'] = _ep('s1e$n', 47, at: DateTime(2026, 5, 9));
      }
      EventBus().emit('history_changed', null);
      await calm(tester);
      expect(_text(tester), startsWith('Si empiezas ahora, termina'));

      await tearDownDetail();
      for (var n = 1; n <= 2; n++) {
        s.rows['s2e$n'] = _ep('s2e$n', 47, at: DateTime(2026, 6, n));
      }
      await _openSeries(tester, s);
      expect(_text(tester), 'Has visto todo lo que tiene tu lista');
      await shot(tester, 'fichas/alma_serie_tv_terminada.png');
    });

    testWidgets('episodio sin duración propia y con un total clavado en la '
        'simbólica de «Marcar vista» (45 min, o la habitual de la serie): sin '
        'hora', (tester) async {
      debugDetailAlmaNow = () => DateTime(2027, 1, 5, 19, 34);
      SeriesDetail bare(int? runTime) => SeriesDetail(
        id: 'serie1',
        name: 'La costa',
        episodeRunTime: runTime,
        seasons: buildSeasons([
          for (var n = 1; n <= 8; n++)
            EpisodeView(
              id: 's1e$n',
              historyKey: 's1e$n',
              season: 1,
              number: n,
              title: 'Capítulo $n',
              plot: 'Algo pasa.',
              image: 'http://example.test/$n.jpg',
              content: episode(1, n).content,
            ),
        ]),
      );
      // Marcado a mano y reabierto diez minutos, hace un rato.
      WatchHistory half(int total) =>
          seen('s1e1', 10, total, at: DateTime(2027, 1, 5, 19));

      for (final (runTime, total) in const [(null, 45), (50, 50)]) {
        final s = _series(bare(runTime))..rows['s1e1'] = half(total);
        await _openSeries(tester, s);
        expect(find.text('Continuar T1 E1'), findsOneWidget);
        expect(
          find.byKey(_line),
          findsNothing,
          reason: 'total $total min, habitual $runTime',
        );
        await tearDownDetail();
      }
      // Un total que no es el simbólico sí vale: 44 − 10 min.
      final s = _series(bare(50))..rows['s1e1'] = half(44);
      await _openSeries(tester, s);
      expect(_text(tester), 'Si sigues ahora, termina a las 20:08');
    });

    testWidgets('1000 episodios: el recorrido se hace una vez, no en cada '
        'pintado', (tester) async {
      final s = _series(seriesDetail({for (var n = 1; n <= 10; n++) n: 100}));
      for (var n = 1; n <= 97; n++) {
        s.rows['s1e$n'] = _ep('s1e$n', 47, at: DateTime(2026, 5, 1, 0, n));
      }
      await _openSeries(tester, s);
      expect(
        _text(tester),
        'Te quedan 3 episodios de esta temporada en tu lista · 2 h 21 min',
      );
      final runs = AlmaHechos.debugSerieRuns;
      final clock = Stopwatch()..start();
      await key(tester, abajo, times: 3);
      await key(tester, izquierda, times: 3);
      await key(tester, derecha, times: 2);
      clock.stop();
      expect(
        AlmaHechos.debugSerieRuns,
        runs,
        reason: 'sin cambios, sin cálculo',
      );
      expect(_text(tester), isNotNull);

      // Cambia el historial: se calcula otra vez, una.
      s.rows['s1e98'] = _ep('s1e98', 47, at: DateTime(2026, 5, 2));
      EventBus().emit('history_changed', null);
      await calm(tester);
      expect(AlmaHechos.debugSerieRuns, runs + 1);
      expect(
        _text(tester),
        'Te quedan 2 episodios de esta temporada en tu lista · 1 h 34 min',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('teléfono: la frase bajo el botón, entera', (tester) async {
      final old = DateTime.now().subtract(const Duration(days: 3));
      final s = _series(seriesDetail({1: 8, 2: 10}));
      for (var n = 1; n <= 6; n++) {
        s.rows['s1e$n'] = _ep('s1e$n', 47, at: old);
      }
      await _openSeries(tester, s, tv: false);
      expect(
        _text(tester),
        'Te quedan 2 episodios de esta temporada en tu lista · 1 h 34 min',
      );
      _expectWhole(tester, 'serie teléfono');
      await shot(tester, 'fichas/alma_serie_movil.png');
      expect(tester.takeException(), isNull);
    });
  });

  group('sin frases cortadas', () {
    // Las frases de cada pieza, de la completa a la corta, con los valores
    // más largos: quien pinta elige la primera que cabe, y la última tiene
    // que caber siempre.
    List<List<String>> pieces(Alma a) {
      final l = a.loc;
      const long = Duration(hours: 11, minutes: 34);
      final out = <List<String>>[
        [a.startEnds(const Duration(hours: 2))!],
        [a.startEnds(const Duration(hours: 5))!],
        [a.startEnds(const Duration(hours: 2), resume: true)!],
        [a.startEnds(const Duration(hours: 5), resume: true)!],
        [l.fic_alma_season_done(12)],
        [l.fic_alma_series_done],
        for (final n in const [1, 2, 3, 4]) ...[
          [
            l.fic_alma_season_left_time(n, a.duration(long)!),
            l.fic_alma_season_left(n),
          ],
          [
            l.fic_alma_list_left_time(n, a.duration(long)!),
            l.fic_alma_list_left(n),
          ],
        ],
      ];
      // «Lo dejaste…» en todos sus días y momentos, y «Marcada como vista…»
      // en todas sus unidades, cada una con su hora detrás.
      final now = a.now();
      for (final back in const [13, 26, 40, 64, 88, 112, 136, 160, 200, 400]) {
        for (final h in const [2, 9, 15, 19, 22]) {
          final t = now.subtract(Duration(hours: back));
          out.add(
            a.fichaPelicula(
              watched: false,
              resume: true,
              left: const Duration(hours: 5),
              lastWatched: DateTime(t.year, t.month, t.day, h),
            ),
          );
        }
      }
      for (final days in const [0, 1, 11, 23, 59, 330, 4000]) {
        out.add(
          a.fichaPelicula(
            watched: true,
            resume: false,
            left: const Duration(hours: 5),
            watchedAt: now.subtract(Duration(days: days, minutes: 1)),
          ),
        );
      }
      return out;
    }

    for (final lang in const [
      'ar',
      'de',
      'en',
      'es',
      'fr',
      'hi',
      'pt',
      'ru',
      'tr',
      'zh',
    ]) {
      for (final scale in const [1.0, 1.3]) {
        testWidgets('$lang al ${(scale * 100).round()} %: todas las piezas, en '
            'las cuatro fichas', (tester) async {
          // 22:30 y reloj de 12 h donde toque: «mañana a las 11:47 PM» no
          // existe, así que la hora más larga es la de hoy con AM/PM.
          debugDetailAlmaNow = () => DateTime(2027, 1, 5, 18, 17);
          final old = DateTime(2027, 1, 2, 22);
          FakeServices series() {
            final s = _series(seriesDetail({1: 8, 2: 10}));
            for (var n = 1; n <= 6; n++) {
              s.rows['s1e$n'] = _ep('s1e$n', 47, at: old);
            }
            return s;
          }

          for (final tv in [true, false]) {
            for (final movie in [true, false]) {
              final where =
                  '$lang ${tv ? 'TV' : 'teléfono'} '
                  '${movie ? 'película' : 'serie'}';
              movie
                  ? await _openMovie(
                      tester,
                      _movie(),
                      tv: tv,
                      locale: Locale(lang),
                      textScale: scale,
                    )
                  : await _openSeries(
                      tester,
                      series(),
                      tv: tv,
                      locale: Locale(lang),
                      textScale: scale,
                    );
              expect(find.byKey(_line), findsOneWidget, reason: where);
              expect(tester.takeException(), isNull, reason: where);
              _expectWhole(tester, where);

              // Con el ancho, la letra y las líneas de ESTA ficha, todas las
              // demás piezas.
              final context = tester.element(find.byKey(_line));
              final widget = tester.widget<Text>(find.byKey(_line));
              final width = tester.getSize(find.byType(DetailAlmaLine)).width;
              final alma = Alma.of(context, now: debugDetailAlmaNow);
              for (final texts in pieces(alma)) {
                expect(texts, isNotEmpty, reason: where);
                final shown = DetailAlmaLine.fit(
                  texts,
                  style: widget.style!,
                  width: width,
                  lines: widget.maxLines!,
                  scaler: MediaQuery.textScalerOf(context),
                  direction: Directionality.of(context),
                )!;
                final painter = TextPainter(
                  text: TextSpan(text: shown, style: widget.style),
                  maxLines: widget.maxLines,
                  textScaler: MediaQuery.textScalerOf(context),
                  textDirection: Directionality.of(context),
                )..layout(maxWidth: width);
                expect(
                  painter.didExceedMaxLines,
                  isFalse,
                  reason: '$where, ${width.round()} dp: «$shown» se corta',
                );
                painter.dispose();
              }
              await tearDownDetail();
            }
          }
        });
      }
    }

    testWidgets('reloj de 12 horas', (tester) async {
      await _openMovie(tester, _movie(), locale: const Locale('en'));
      expect(_text(tester), matches(RegExp(r'ends (tomorrow )?at \d')));
      expect(_text(tester), matches(RegExp(r'[AP]M$')));
      _expectWhole(tester, 'en 12 h');
      expect(tester.takeException(), isNull);
    });

    test('las frases no nacen en otro idioma', () async {
      final es = await AppLocalizations.delegate.load(const Locale('es'));
      expect(es.fic_alma_marked('years', 1), 'Marcada como vista hace un año');
    });
  });
}
