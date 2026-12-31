import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';

import 'detail_harness.dart';

const _play = 'f:ficha:reproducir';
String _ep(int s, int e) => 'f:ficha:episodio:s${s}e$e';
String _season(int s) => 'f:ficha:temporada:$s';

FakeServices _with(SeriesDetail? d, {SeriesDetail? cached}) => FakeServices(
  fetched: d,
  cached: cached,
  tmdbResult: movieTmdb,
  similar: const [],
);

Future<FakeServices> _open(
  WidgetTester tester,
  FakeServices s, {
  bool tv = true,
  Size? dp,
  double textScale = 1,
  Locale? locale,
}) async {
  await setUpDetail(s, tv: tv);
  await openDetail(
    tester,
    SeriesScreen(contentItem: seriesItem()),
    dp: dp ?? (tv ? tvDp : phoneDp),
    textScale: textScale,
    locale: locale,
  );
  return s;
}

void main() {
  tearDown(tearDownDetail);

  group('TV', () {
    testWidgets(
      'sin empezar: foco en T1 E1 y recorrido por las tres columnas',
      (tester) async {
        await _open(tester, _with(seriesDetail({1: 8, 2: 10, 3: 6})));
        await shot(tester, 'fichas/serie_tv.png');
        expect(focusKey(), _ep(1, 1));
        expect(find.text('Empezar T1 E1'), findsOneWidget);
        expectFocusVisible();

        final plot = find.descendant(
          of: find.byKey(ValueKey(_ep(1, 1))),
          matching: find.textContaining('La familia vuelve'),
        );
        expect(plot, findsOneWidget);
        expect(
          tester.widget<Text>(plot).style!.fontSize,
          greaterThanOrEqualTo(13),
          reason: 'la sinopsis se lee a tres metros',
        );

        await key(tester, arriba);
        expect(focusKey(), _ep(1, 1), reason: 'el borde no pierde el foco');
        await key(tester, abajo, times: 3);
        expect(focusKey(), _ep(1, 4));
        // DERECHA: temporada siguiente; en la última, nada.
        await key(tester, derecha);
        expect(focusKey(), _ep(2, 1));
        await key(tester, derecha, times: 2);
        expect(focusKey(), _ep(3, 1));
        await key(tester, izquierda);
        expect(focusKey(), _season(3));
        await key(tester, arriba, times: 2);
        await key(tester, okKey);
        expect(focusKey(), _ep(1, 4));

        // Temporadas: enfocar cambia la lista; volver recuerda el episodio.
        await key(tester, izquierda);
        expect(focusKey(), _season(1));
        await key(tester, abajo);
        expect(focusKey(), _season(2));
        expect(find.byKey(ValueKey(_ep(2, 1))), findsOneWidget);
        await shot(tester, 'fichas/serie_tv_temporada2.png');
        await key(tester, okKey);
        expect(focusKey(), _ep(2, 1));
        await key(tester, izquierda);
        await key(tester, arriba);
        await key(tester, derecha);
        expect(focusKey(), _ep(1, 4));

        // Información.
        await key(tester, izquierda, times: 2);
        expect(focusKey(), _play);
        await key(tester, arriba);
        expect(focusKey(), 'f:ficha:sinopsis');
        expectFocusVisible();
        await key(tester, arriba);
        expect(focusKey(), 'f:ficha:sinopsis');
        await key(tester, abajo, times: 2);
        expect(focusKey(), 'f:ficha:mi-lista');
        await key(tester, abajo);
        expect(focusKey(), 'f:ficha:trailer');
        expectFocusVisible();
        await key(tester, abajo);
        expect(focusKey(), 'f:ficha:trailer');
        await key(tester, arriba);
        await key(tester, izquierda);
        expect(focusKey(), 'f:ficha:mi-lista');
        await key(tester, derecha);
        expect(focusKey(), 'f:ficha:mas');
        await key(tester, derecha);
        expect(focusKey(), _season(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a TMDb se le pregunta sin el prefijo de la plataforma', (
      tester,
    ) async {
      for (final (raw, asked) in [
        ('NF | Una Serie', 'Una Serie'),
        ('EXYU | Una Serie (2020)', 'Una Serie'),
        ('WWE | RAW', 'WWE | RAW'),
        // Como siempre: la estrella solo se quita de lo que se enseña.
        ('★ Una Serie ★ (2020)', 'Una Serie ★'),
      ]) {
        final item = ContentItem('serie1', raw, '', ContentType.series);
        final s = _with(null);
        // Sin id: la consulta va por nombre.
        s.fetched = s.seriesFromParts(item, null, const []);
        await setUpDetail(s, tv: true);
        await openDetail(tester, SeriesScreen(contentItem: item), dp: tvDp);
        expect(s.tmdbTitles, isNotEmpty);
        expect(s.tmdbTitles.last, asked, reason: raw);
        expect(s.tmdbIds.last, isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a medias: foco en su episodio, OK reproduce con cola', (
      tester,
    ) async {
      final s = _with(seriesDetail({0: 2, 1: 8, 2: 10}))
        ..rows['s2e5'] = seen('s2e5', 35, 47);
      await _open(tester, s);
      await shot(tester, 'fichas/serie_tv_a_medias.png');
      expect(focusKey(), _ep(2, 5));
      expectFocusVisible();
      expect(find.text('Continuar T2 E5'), findsOneWidget);
      expect(find.text('12 min restantes'), findsWidgets);

      await key(tester, okKey);
      final p = s.played.single;
      expect(p.item.id, 's2e5');
      expect(p.item.name, 'La costa · T2 E5 · Capítulo de prueba 5');
      expect(p.start, isNull);
      expect(p.queue.length, 18, reason: 'los especiales no encadenan');

      // Terminado: al volver, el siguiente pasa a ser el que toca.
      s.rows['s2e5'] = seen('s2e5', 47, 47);
      await atras(tester);
      expect(focusKey(), _ep(2, 5));
      expect(find.text('Siguiente episodio · T2 E6'), findsOneWidget);
    });

    testWidgets('acciones del episodio con OK largo y con MENU', (
      tester,
    ) async {
      final s = _with(seriesDetail({1: 8}));
      await _open(tester, s);
      expect(
        find.byKey(ValueKey(_season(1))),
        findsNothing,
        reason: 'con una temporada no hay columna de temporadas',
      );
      await key(tester, abajo, times: 2);

      await tester.sendKeyDownEvent(okKey);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyUpEvent(okKey);
      await calm(tester);
      await shot(tester, 'fichas/serie_tv_menu.png');
      expect(focusKey(), 'f:menu:reproducir');
      expect(s.played, isEmpty);
      await key(tester, abajo, times: 2);
      expect(focusKey(), 'f:menu:hasta-aqui');
      await key(tester, okKey);
      expect(s.rows.keys, unorderedEquals(['s1e1', 's1e2', 's1e3']));
      expect(focusKey(), _ep(1, 3));
      expect(find.text('Siguiente episodio · T1 E4'), findsOneWidget);

      await key(tester, menuKey);
      await key(tester, abajo);
      expect(focusKey(), 'f:menu:visto');
      await key(tester, okKey);
      expect(s.rows.keys, unorderedEquals(['s1e1', 's1e2']));
      await atras(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('marcar la serie pide confirmación; la temporada, no', (
      tester,
    ) async {
      final s = _with(seriesDetail({1: 14, 2: 3}));
      await _open(tester, s);
      await key(tester, izquierda);
      await key(tester, izquierda);
      while (focusKey() != 'f:ficha:mas') {
        await key(tester, focusKey() == _play ? abajo : derecha);
      }
      await key(tester, okKey);
      while (focusKey() != 'f:menu:serie-vista') {
        await key(tester, abajo);
      }
      await key(tester, okKey);
      await shot(tester, 'fichas/serie_tv_confirmar.png');
      expect(focusedLabel(), 'Cancelar');
      await key(tester, okKey);
      expect(s.rows, isEmpty);

      await key(tester, derecha);
      expect(focusKey(), _season(1));
      await key(tester, menuKey);
      expect(focusKey(), 'f:menu:temporada-vista');
      await key(tester, okKey);
      expect(s.rows.length, 14);
      expect(focusKey(), _season(1));
      expect(find.text('Siguiente episodio · T2 E1'), findsOneWidget);

      await key(tester, menuKey);
      while (focusKey() != 'f:menu:deshacer') {
        await key(tester, abajo);
      }
      await key(tester, okKey);
      expect(s.rows, isEmpty);
    });

    testWidgets('marcar lo anterior no mueve el episodio que toca', (
      tester,
    ) async {
      final s = _with(seriesDetail({1: 8}))
        ..rows['s1e6'] = seen('s1e6', 20, 47);
      await _open(tester, s);
      await key(tester, arriba); // E5
      await key(tester, menuKey);
      await key(tester, abajo, times: 2);
      await key(tester, okKey);
      expect(s.rows.length, 6);
      expect(find.text('Continuar T1 E6'), findsOneWidget);
    });

    testWidgets('900 episodios: perezoso, CH salta seis e «Ir al episodio»', (
      tester,
    ) async {
      final s = _with(seriesDetail({1: 900}))
        ..rows['s1e450'] = seen('s1e450', 20, 47);
      await _open(tester, s);
      expect(focusKey(), _ep(1, 450));
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'f:ficha:episodio:',
              ),
        ),
        findsAtLeastNWidgets(5),
      );
      expect(find.byKey(ValueKey(_ep(1, 1))), findsNothing);
      await key(tester, LogicalKeyboardKey.channelDown);
      expect(focusKey(), _ep(1, 456));
      expectFocusVisible();
      await key(tester, LogicalKeyboardKey.channelUp);
      expect(focusKey(), _ep(1, 450));

      // Dígito del mando: abre el teclado con la cifra puesta.
      await key(tester, LogicalKeyboardKey.digit7);
      await key(tester, LogicalKeyboardKey.digit3);
      await key(tester, LogicalKeyboardKey.digit2);
      await shot(tester, 'fichas/serie_tv_ir.png');
      expect(focusKey(), 'f:ir:ir');
      await key(tester, okKey);
      expect(focusKey(), _ep(1, 732));
      expectFocusVisible();

      // Con la cruceta: 999 no existe y lo dice; ATRÁS vuelve.
      await key(tester, izquierda);
      await key(tester, abajo, times: 2);
      expect(focusKey(), 'f:ficha:ir');
      await key(tester, okKey);
      expect(focusKey(), 'f:ir:1');
      await key(tester, derecha, times: 2);
      await key(tester, abajo, times: 2);
      expect(focusKey(), 'f:ir:9');
      await key(tester, okKey, times: 3);
      expect(focusKey(), 'f:ir:ir');
      await key(tester, okKey);
      expect(find.textContaining('999'), findsWidgets);
      expect(focusKey(), 'f:ir:ir');
      await atras(tester);
      expect(focusKey(), 'f:ficha:ir');

      final watch = Stopwatch()..start();
      await key(tester, derecha, times: 2); // pasa por Tráiler
      expect(focusKey(), _ep(1, 732));
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    testWidgets('cargando, y al llegar los datos el foco va a su episodio', (
      tester,
    ) async {
      final gate = Completer<void>();
      final s = _with(seriesDetail({1: 8}))..gate = gate.future;
      await _open(tester, s);
      expect(focusKey(), _play);
      await shot(tester, 'fichas/serie_tv_cargando.png');
      gate.complete();
      await calm(tester);
      expect(focusKey(), _ep(1, 1));
    });

    testWidgets('el refresco de red no mueve un foco que ya se movió', (
      tester,
    ) async {
      final gate = Completer<void>();
      final s = _with(seriesDetail({1: 9}), cached: seriesDetail({1: 8}))
        ..gate = gate.future;
      await _open(tester, s);
      await key(tester, abajo, times: 3);
      expect(focusKey(), _ep(1, 4));
      gate.complete();
      await calm(tester);
      expect(focusKey(), _ep(1, 4));
      expect(find.textContaining('9 episodios'), findsOneWidget);
    });

    testWidgets('error: foco en Reintentar, y reintentar carga', (
      tester,
    ) async {
      final s = await _open(tester, _with(null));
      await shot(tester, 'fichas/serie_tv_error.png');
      expect(focusedLabel(), 'Reintentar');
      // Otra acción repinta la ficha: el foco no salta de vuelta a Reintentar.
      await key(tester, izquierda);
      await key(tester, okKey);
      expect(focusKey(), startsWith('f:ficha:'));
      if (focusKey() != 'f:ficha:mi-lista') await atras(tester);
      expect(focusKey(), startsWith('f:ficha:'));
      await key(tester, derecha, times: 2);
      expect(focusedLabel(), 'Reintentar');
      s.fetched = seriesDetail({1: 3});
      await key(tester, okKey);
      expect(s.fetches, 2);
      expect(focusKey(), _ep(1, 1));
    });

    testWidgets('error con algo guardado: se queda con lo guardado', (
      tester,
    ) async {
      await _open(tester, _with(null, cached: seriesDetail({1: 3})));
      expect(focusKey(), _ep(1, 1));
      expect(find.text('Reintentar'), findsNothing);
    });

    testWidgets('sin episodios: estado vacío con salida', (tester) async {
      await _open(tester, _with(seriesDetail({}, plot: null)));
      await shot(tester, 'fichas/serie_tv_vacia.png');
      expect(focusedLabel(), 'Reintentar');
      await key(tester, izquierda);
      expect(focusKey(), startsWith('f:ficha:'));
      await key(tester, derecha, times: 2);
      expect(focusedLabel(), 'Reintentar');
      await atras(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('textos largos, letra al 130 % y árabe sin desbordes', (
      tester,
    ) async {
      final s = _with(
        seriesDetail(
          {1: 20, 2: 20},
          name:
              'La extraordinaria y larguísima historia de la costa que '
              'nadie quiso contar',
        ),
      )..rows['s1e5'] = seen('s1e5', 20, 47);
      await _open(tester, s, textScale: 1.3);
      await shot(tester, 'fichas/serie_tv_larga.png');
      expect(tester.takeException(), isNull);
      await tearDownDetail();
      await _open(tester, s, locale: const Locale('ar'));
      await shot(tester, 'fichas/serie_tv_ar.png');
      expect(tester.takeException(), isNull);
      expect(focusKey(), _ep(1, 5));
      await key(tester, derecha);
      expect(
        focusKey(),
        _season(1),
        reason: 'en árabe, temporadas a la derecha',
      );
      await key(tester, izquierda);
      expect(focusKey(), _ep(1, 5));
    });

    testWidgets('Más: reparto y parecidos en su página', (tester) async {
      final s = _with(seriesDetail({1: 8}))..similar = similarMovies;
      await _open(tester, s);
      await key(tester, izquierda);
      await key(tester, abajo);
      await key(tester, derecha);
      expect(focusKey(), 'f:ficha:mas');
      await key(tester, okKey);
      await key(tester, abajo);
      expect(focusKey(), 'f:menu:reparto');
      await key(tester, okKey);
      await shot(tester, 'fichas/serie_tv_reparto.png');
      expect(focusedLabel(), 'Luz Vega');
      await key(tester, abajo);
      expect(focusKey(), startsWith('f:ficha:similar:'));
      expectFocusVisible();
      await atras(tester);
      expect(focusKey(), 'f:ficha:mas');
    });
  });

  group('táctil', () {
    for (final (name, dp) in [('telefono', phoneDp), ('tableta', tabletDp)]) {
      testWidgets('$name: temporadas, episodio y menú', (tester) async {
        final s = _with(seriesDetail({1: 8, 2: 10}))
          ..rows['s2e5'] = seen('s2e5', 35, 47);
        await _open(tester, s, tv: false, dp: dp);
        await shot(tester, 'fichas/serie_$name.png');
        expect(tester.takeException(), isNull);
        expect(find.text('Continuar T2 E5'), findsOneWidget);

        final t1 = find.byKey(ValueKey(_season(1)));
        await tester.ensureVisible(t1);
        await calm(tester);
        await tester.tap(t1);
        await calm(tester);
        final row = find.byKey(ValueKey(_ep(1, 1)));
        await tester.ensureVisible(row);
        await calm(tester);
        await shot(tester, 'fichas/serie_${name}_episodios.png');
        await tester.tap(
          find.byKey(const ValueKey('f:ficha:episodio-mas:s1e1')),
        );
        await calm(tester);
        await shot(tester, 'fichas/serie_${name}_menu.png');
        await tester.tap(find.byKey(const ValueKey('f:menu:visto')));
        await calm(tester);
        expect(s.rows.containsKey('s1e1'), isTrue);

        await tester.tap(find.byKey(const ValueKey(_play)));
        await calm(tester);
        expect(s.played, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('teléfono: diez temporadas en lista, letra al 130 %', (
      tester,
    ) async {
      await _open(
        tester,
        _with(seriesDetail({for (var i = 1; i <= 10; i++) i: 4})),
        tv: false,
        textScale: 1.3,
      );
      final button = find.byKey(const ValueKey('f:ficha:temporadas'));
      await tester.ensureVisible(button);
      await calm(tester);
      await tester.tap(button);
      await calm(tester);
      await tester.tap(find.text('Temporada 3'), warnIfMissed: false);
      await calm(tester);
      expect(find.byKey(ValueKey(_ep(3, 1))), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('teléfono: error y vacío', (tester) async {
      final s = await _open(tester, _with(null), tv: false);
      await shot(tester, 'fichas/serie_telefono_error.png');
      expect(find.byKey(const ValueKey(_play)), findsNothing);
      s.fetched = seriesDetail({1: 3});
      await tester.ensureVisible(find.text('Reintentar'));
      await calm(tester);
      await tester.tap(find.text('Reintentar'), warnIfMissed: false);
      await calm(tester);
      expect(find.text('Empezar T1 E1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
