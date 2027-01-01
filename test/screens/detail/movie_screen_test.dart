import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';

import 'detail_harness.dart';

const _play = 'f:ficha:reproducir';

FakeServices _full() => FakeServices(
  info: movieInfo,
  tmdbResult: movieTmdb,
  similar: similarMovies,
);

const _withVideos = TmdbDetailResult(
  id: 7,
  mediaType: TmdbMediaType.movie,
  title: 'El faro',
  voteAverage: 7,
  videos: [
    TmdbVideo(key: 'tmdbTeaser1', site: 'YouTube', type: 'Teaser'),
    TmdbVideo(key: 'tmdbTrailer', site: 'YouTube', type: 'Trailer'),
  ],
);

void main() {
  tearDown(tearDownDetail);

  group('TV', () {
    testWidgets(
      'sin ver: foco en Reproducir y recorrido entero con la cruceta',
      (tester) async {
        await setUpDetail(_full(), tv: true);
        await openDetail(tester, MovieScreen(contentItem: movieItem()));
        await shot(tester, 'fichas/pelicula_tv.png');

        expect(focusKey(), _play);
        expect(find.text('Reproducir'), findsOneWidget);
        expect(find.text('El faro'), findsWidgets);
        expect(find.text('ES| El faro 4K (2021)'), findsNothing);
        expect(find.textContaining('2 h 5 min'), findsOneWidget);
        expect(find.text('4K'), findsOneWidget);

        for (final k in [
          'mi-lista',
          'trailer',
          'vista',
          'descargar',
          'mas',
        ]) {
          await key(tester, derecha);
          expect(focusKey(), 'f:ficha:$k');
          expectFocusVisible();
        }
        await key(tester, derecha);
        expect(focusKey(), 'f:ficha:mas', reason: 'el borde no pierde el foco');

        await key(tester, izquierda, times: 5);
        expect(focusKey(), _play);
        await key(tester, arriba);
        expect(focusKey(), 'f:ficha:sinopsis');
        expectFocusVisible();
        await key(tester, abajo);
        expect(focusKey(), _play);

        // ABAJO llega a reparto y a similares, y se ve dónde está.
        await key(tester, abajo);
        expect(focusKey(), 'f:ficha:mi-lista');
        await key(tester, abajo);
        expect(focusedLabel(), 'Luz Vega');
        expectFocusVisible();
        await shot(tester, 'fichas/pelicula_tv_reparto.png');
        await key(tester, abajo);
        expect(focusKey(), startsWith('f:ficha:similar:'));
        expectFocusVisible();
        await key(tester, derecha, times: 8);
        expectFocusVisible();
        await shot(tester, 'fichas/pelicula_tv_similares.png');
        await key(tester, abajo);
        expect(focusKey(), startsWith('f:ficha:similar:'));

        await key(tester, arriba, times: 2);
        expectFocusVisible();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a medias: reanudar, desde el principio y progreso', (
      tester,
    ) async {
      final s = _full()..rows['m1'] = seen('m1', 67, 125);
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await shot(tester, 'fichas/pelicula_tv_a_medias.png');
      expect(find.text('Reanudar · quedan 58 min'), findsOneWidget);
      expect(find.byKey(const ValueKey('ficha:progreso')), findsOneWidget);

      await key(tester, okKey);
      expect(find.text('REPRODUCTOR'), findsOneWidget);
      expect(s.played.single.start, isNull);
      expect(s.played.single.queue.map((q) => q.id), ['m1']);

      // Se terminó de ver: al volver, el botón ya lo dice.
      s.rows['m1'] = seen('m1', 124, 125);
      await atras(tester);
      expect(focusKey(), _play);
      expect(find.text('Reanudar · quedan 58 min'), findsNothing);
      await key(tester, okKey);
      expect(s.played.last.start, Duration.zero);
    });

    testWidgets('«Desde el principio» arranca en cero', (tester) async {
      final s = _full()..rows['m1'] = seen('m1', 67, 125);
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, derecha);
      expect(focusKey(), 'f:ficha:inicio');
      await key(tester, okKey);
      expect(s.played.single.start, Duration.zero);
    });

    testWidgets('marcar vista, deshacer y quitar del historial', (
      tester,
    ) async {
      final s = _full();
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, derecha, times: 3);
      expect(focusKey(), 'f:ficha:vista');
      await key(tester, okKey);
      final row = s.rows['m1']!;
      expect(row.watchDuration, row.totalDuration);
      expect(row.totalDuration, const Duration(seconds: 7500));
      expect(focusKey(), 'f:ficha:vista');

      await key(tester, derecha, times: 2);
      await key(tester, okKey);
      await shot(tester, 'fichas/pelicula_tv_mas.png');
      expect(focusKey(), 'f:menu:info');
      await key(tester, abajo);
      expect(focusKey(), 'f:menu:deshacer');
      await key(tester, okKey);
      expect(s.rows, isEmpty);
      expect(focusKey(), 'f:ficha:mas');
    });

    testWidgets('si el historial no se puede escribir, lo dice', (
      tester,
    ) async {
      final s = _full()..failHistory = true;
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, derecha, times: 3);
      await key(tester, okKey);
      expect(s.rows, isEmpty);
      expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    });

    testWidgets('Mi lista guarda de verdad y tráiler se abre', (tester) async {
      final s = _full();
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, derecha);
      await key(tester, okKey);
      expect(
        await FavoritesRepository().isFavorite('m1', ContentType.vod),
        isTrue,
      );
      expect(find.text('En mi lista'), findsOneWidget);
      await key(tester, derecha);
      await key(tester, okKey);
      expect(s.trailers, ['abcdefghijk']);
    });

    testWidgets('sinopsis entera con OK; ATRÁS cierra el panel y luego sale', (
      tester,
    ) async {
      await setUpDetail(_full(), tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, arriba);
      await key(tester, okKey);
      await shot(tester, 'fichas/pelicula_tv_info.png');
      expect(find.text('Dolby Digital+'), findsNothing); // va con los canales
      expect(find.textContaining('Dolby Digital+'), findsOneWidget);
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(Scrollbar),
          matching: find.byType(Scrollable),
        ),
      );
      await key(tester, abajo, times: 2);
      expect(scroll.position.pixels, greaterThan(0));
      await atras(tester);
      expect(focusKey(), 'f:ficha:sinopsis');
      await atras(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('sin datos ni tráiler ni red: todo sigue funcionando', (
      tester,
    ) async {
      final s = FakeServices();
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await shot(tester, 'fichas/pelicula_tv_minima.png');
      expect(focusKey(), _play);
      expect(find.text('Tráiler'), findsOneWidget, reason: 'está siempre');
      expect(find.text('Sin sinopsis disponible.'), findsOneWidget);
      await key(tester, arriba);
      expect(focusKey(), _play, reason: 'sin sinopsis no hay parada extra');
      await key(tester, abajo, times: 2);
      expect(focusKey(), 'f:ficha:mi-lista');
      await key(tester, derecha);
      await key(tester, okKey);
      expect(s.trailers, isEmpty);
      expect(s.trailerSearches, ['El faro 2021 Tráiler']);
    });

    testWidgets('tráiler retirado: pasa al siguiente sin enseñar error', (
      tester,
    ) async {
      final s = _full()
        ..goneTrailers.add('tmdbTrailer')
        ..tmdbResult = _withVideos;
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, derecha, times: 2);
      await key(tester, okKey);
      expect(s.trailers, ['abcdefghijk'], reason: 'el del proveedor');
      // Vuelve enseguida: YouTube no lo dejó ver.
      await key(tester, okKey);
      expect(s.trailers, ['abcdefghijk', 'tmdbTeaser1']);
      await key(tester, okKey);
      expect(s.trailers, hasLength(2));
      expect(s.trailerSearches, hasLength(1));
      expect(find.text('No se pudo abrir el tráiler'), findsNothing);
      expect(focusKey(), 'f:ficha:trailer');
    });

    for (final answers in [true, false]) {
      testWidgets('el del proveedor está retirado y TMDb aún no ha contestado: '
          '${answers ? 'lo espera' : 'busca a los 3 s'}', (tester) async {
        final gate = Completer<void>();
        final s = _full()
          ..goneTrailers.add('abcdefghijk')
          ..tmdbResult = _withVideos
          ..tmdbGate = gate.future;
        await setUpDetail(s, tv: true);
        await openDetail(tester, MovieScreen(contentItem: movieItem()));
        await key(tester, derecha, times: 2);
        await tester.sendKeyEvent(okKey);
        await tester.pump(const Duration(seconds: 1));
        expect(s.trailers, isEmpty);
        expect(s.trailerSearches, isEmpty, reason: 'aún espera');
        if (answers) gate.complete();
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(s.trailers, answers ? ['tmdbTrailer'] : isEmpty);
        expect(s.trailerSearches, hasLength(answers ? 0 : 1));
        if (!answers) gate.complete();
        await calm(tester);
      });
    }

    testWidgets('sin YouTube ni navegador: aviso y el botón sigue', (
      tester,
    ) async {
      final s = _full()..youtube = false;
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      await key(tester, derecha, times: 2);
      await key(tester, okKey);
      expect(s.trailerSearches, hasLength(1));
      expect(find.text('No se pudo abrir el tráiler'), findsOneWidget);
      expect(find.text('Tráiler'), findsOneWidget);
      RensiToast.hide();
      await tester.pump();
    });

    testWidgets('mientras carga ya se puede reproducir', (tester) async {
      final gate = Completer<void>();
      final s = _full()..gate = gate.future;
      await setUpDetail(s, tv: true);
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      final before = focusRect();
      expect(focusKey(), _play);
      gate.complete();
      await calm(tester);
      expect(focusKey(), _play);
      expect(
        focusRect().top,
        closeTo(before.top, 1),
        reason: 'el botón no salta al llegar los datos',
      );
    });

    testWidgets('textos largos y letra al 130 % sin desbordes', (tester) async {
      final s = _full()..rows['m1'] = seen('m1', 67, 125);
      await setUpDetail(s, tv: true);
      await openDetail(
        tester,
        MovieScreen(
          contentItem: movieItem(
            name:
                'La extraordinaria y larguísima historia del faro que '
                'nadie quiso encender durante cuarenta inviernos',
          ),
        ),
        textScale: 1.3,
        locale: const Locale('de'),
      );
      await shot(tester, 'fichas/pelicula_tv_larga.png');
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 5; i++) {
        await key(tester, derecha);
        expectFocusVisible();
      }
    });

    testWidgets('autoPlay abre el reproductor y ATRÁS vuelve al origen', (
      tester,
    ) async {
      final s = _full()..rows['m1'] = seen('m1', 67, 125);
      await setUpDetail(s, tv: true);
      await openDetail(
        tester,
        MovieScreen(contentItem: movieItem(), autoPlay: true),
      );
      expect(find.text('REPRODUCTOR'), findsOneWidget);
      expect(s.played.single.start, isNull);
      await atras(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });
  });

  group('táctil', () {
    for (final (name, dp) in [('telefono', phoneDp), ('tableta', tabletDp)]) {
      testWidgets('$name: acciones, sinopsis y scroll', (tester) async {
        final s = _full()..rows['m1'] = seen('m1', 67, 125);
        await setUpDetail(s, tv: false);
        await openDetail(tester, MovieScreen(contentItem: movieItem()), dp: dp);
        await shot(tester, 'fichas/pelicula_$name.png');
        expect(tester.takeException(), isNull);
        expect(find.text('Reanudar · quedan 58 min'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('f:ficha:vista')));
        await calm(tester);
        expect(s.rows['m1']!.watchDuration, s.rows['m1']!.totalDuration);

        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -1200),
        );
        await calm(tester);
        await shot(tester, 'fichas/pelicula_${name}_abajo.png');
        expect(find.text('Marea baja'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey(_play)));
        await calm(tester);
        expect(find.text('REPRODUCTOR'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('teléfono con teclado: ABAJO en «Reproducir» va a las acciones',
        (tester) async {
      await setUpDetail(_full(), tv: false);
      await openDetail(tester, MovieScreen(contentItem: movieItem()),
          dp: phoneDp);
      Focus.of(tester.element(find.descendant(
              of: find.byKey(const ValueKey(_play)),
              matching: find.byType(Icon))))
          .requestFocus();
      await calm(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await calm(tester);
      final list = find.byKey(const ValueKey('f:ficha:mi-lista'));
      final focus = FocusManager.instance.primaryFocus!;
      expect(tester.getRect(list).contains(focus.rect.center), isTrue,
          reason: '${focus.rect}');
      expect(focus.rect.bottom,
          lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey(_play))).top),
          reason: 'a la vista, encima de la barra');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await calm(tester);
      expect(FocusManager.instance.primaryFocus, isNot(focus));
      expect(tester.takeException(), isNull);
    });

    testWidgets('teléfono con letra al 130 % y título largo', (tester) async {
      await setUpDetail(_full(), tv: false);
      await openDetail(
        tester,
        MovieScreen(
          contentItem: movieItem(
            name:
                'La extraordinaria y larguísima historia del faro que '
                'nadie quiso encender',
          ),
        ),
        dp: phoneDp,
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
