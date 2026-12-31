// Lo que pidió la revisión de las fichas, además de sus reproducciones.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'detail_harness.dart';

const _play = 'f:ficha:reproducir';
const _backdrop = <String, dynamic>{
  'info': {'plot': longText, 'backdrop_path': 'http://img.test/f.jpg'},
};

double _contrast(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l[1] + 0.05) / (l[0] + 0.05);
}

PlaybackBeat _beat(int seconds, {bool playing = true, int? total}) => (
  playing: playing,
  position: Duration(seconds: seconds),
  duration: total == null ? null : Duration(seconds: total),
);

void main() {
  tearDown(tearDownDetail);

  Future<FakeServices> movie(
    WidgetTester tester,
    FakeServices s, {
    bool tv = true,
    bool autoPlay = false,
  }) async {
    await setUpDetail(s, tv: tv);
    await openDetail(
      tester,
      MovieScreen(contentItem: movieItem(), autoPlay: autoPlay),
      dp: tv ? tvDp : phoneDp,
    );
    return s;
  }

  Future<FakeServices> series(WidgetTester tester, FakeServices s) async {
    await setUpDetail(s, tv: true);
    await openDetail(tester, SeriesScreen(contentItem: seriesItem()));
    return s;
  }

  group('composición de la película en TV', () {
    void posterAside(WidgetTester tester) {
      final poster = tester.getRect(find.byKey(const ValueKey('ficha:poster')));
      expect(poster.size, const Size(240, 360));
      expect(poster.right, 928);
      final title = tester.getRect(find.text('El faro').last);
      expect(title.right, lessThan(poster.left));
      for (final k in ['reproducir', 'mi-lista', 'mas']) {
        final r = tester.getRect(find.byKey(ValueKey('f:ficha:$k')));
        expect(r.right, lessThan(poster.left), reason: k);
      }
    }

    testWidgets('el póster está a la derecha cargando y sin carriles', (
      tester,
    ) async {
      final gate = Completer<void>();
      final s = FakeServices()..gate = gate.future;
      await movie(tester, s);
      await shot(tester, 'fichas/pelicula_tv_cargando.png');
      posterAside(tester);
      gate.complete();
      await calm(tester);
      posterAside(tester);
    });

    testWidgets('el fondo ocupa su sitio aunque no haya carriles', (
      tester,
    ) async {
      await movie(tester, FakeServices(info: _backdrop));
      expect(
        tester.getRect(find.byKey(const ValueKey('ficha:fondo'))),
        const Rect.fromLTWH(320, 0, 640, 360),
      );
    });

    testWidgets('la sinopsis se lee también sobre un fondo blanco', (
      tester,
    ) async {
      await movie(tester, FakeServices(info: _backdrop));
      final area = tester.getRect(find.byKey(const ValueKey('ficha:fondo')));
      final gradient =
          tester
                  .widgetList<DecoratedBox>(
                    find.descendant(
                      of: find.byType(DetailBackdrop),
                      matching: find.byType(DecoratedBox),
                    ),
                  )
                  .map((b) => (b.decoration as BoxDecoration).gradient!)
                  .cast<LinearGradient>()
                  .singleWhere(
                    (g) => g.begin == AlignmentDirectional.centerStart,
                  );
      final c = RensiColors.dark();
      final text = tester.getRect(find.byType(DetailSynopsis));
      for (var x = area.left; x <= text.right; x += 4) {
        final at = (x - area.left) / area.width;
        var i = 0;
        while (i + 2 < gradient.stops!.length && at > gradient.stops![i + 1]) {
          i++;
        }
        final from = gradient.stops![i], to = gradient.stops![i + 1];
        final veil = Color.lerp(
          gradient.colors[i],
          gradient.colors[i + 1],
          ((at - from) / (to - from)).clamp(0, 1),
        )!;
        final behind = Color.alphaBlend(veil, const Color(0xFFFFFFFF));
        expect(_contrast(c.text2, behind), greaterThan(4.5), reason: 'x=$x');
      }
      // La serie pone texto sobre toda la imagen: velo uniforme.
      final dim = Color.alphaBlend(
        c.bg.withValues(alpha: 0.86),
        const Color(0xFFFFFFFF),
      );
      expect(_contrast(c.text2, dim), greaterThan(4.5));
      expect(_contrast(c.accentText, dim), greaterThan(4.5));
    });

    testWidgets('sin TMDb hay una línea de director y reparto', (tester) async {
      await movie(tester, FakeServices(info: movieInfo));
      final line = tester.widget<Text>(
        find.byKey(const ValueKey('ficha:creditos')),
      );
      expect(line.textSpan!.toPlainText(), contains('Ana Ruiz'));
      expect(line.textSpan!.toPlainText(), contains('Luz Vega'));
      expect(find.text('7,4'), findsOneWidget, reason: 'coma en español');
    });

    testWidgets('DERECHA en el último parecido no salta a Reparto', (
      tester,
    ) async {
      final s = FakeServices(
        info: movieInfo,
        tmdbResult: movieTmdb,
        similar: similarMovies,
      );
      await movie(tester, s);
      await key(tester, abajo, times: 3);
      expect(focusKey(), startsWith('f:ficha:similar:'));
      await key(tester, derecha, times: 12);
      expect(focusKey(), 'f:ficha:similar:s8');
      // Tecla mantenida.
      await tester.sendKeyDownEvent(derecha);
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyRepeatEvent(derecha);
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.sendKeyUpEvent(derecha);
      await calm(tester);
      expect(focusKey(), 'f:ficha:similar:s8');
      await key(tester, arriba);
      expect(focusedLabel(), isNotEmpty);
      await key(tester, derecha, times: 6);
      expect(focusedLabel(), 'Nora Paz');
    });
  });

  group('final y cortes', () {
    setUp(() => DetailPlayerPage.minWatch = Duration.zero);
    tearDown(() => DetailPlayerPage.minWatch = const Duration(seconds: 60));

    testWidgets('un corte lo dice y reanuda por donde iba', (tester) async {
      final s = await movie(
        tester,
        FakeServices(info: movieInfo)..rows['m1'] = seen('m1', 40, 125),
      );
      await key(tester, okKey);
      s.beats.add(_beat(2410, total: 7500)); // el historial va por detrás
      EventBus().emit('cast_player_completed', 'm1');
      await calm(tester);
      await shot(tester, 'fichas/reproductor_corte.png');
      expect(find.text('Se cortó la reproducción'), findsOneWidget);
      expect(focusedLabel(), 'Reanudar desde 40:10');
      await key(tester, okKey);
      expect(find.text('Se cortó la reproducción'), findsNothing);
      expect(s.played.length, greaterThan(1));
      expect(s.played.last.start, const Duration(seconds: 2410));
      s.beats.add(_beat(2415, total: 7500));

      EventBus().emit('cast_player_completed', 'm1');
      await calm(tester);
      await key(tester, derecha);
      expect(focusedLabel(), 'Salir del vídeo');
      await key(tester, okKey);
      expect(focusKey(), _play);
    });

    testWidgets('terminada de verdad, vuelve a la ficha', (tester) async {
      final s = await movie(tester, FakeServices(info: movieInfo));
      await key(tester, okKey);
      s.rows['m1'] = seen('m1', 124, 125);
      EventBus().emit('cast_player_completed', 'm1');
      await calm(tester);
      expect(focusKey(), _play);
      expect(find.text('Volver a ver'), findsOneWidget);
    });

    testWidgets('sin saber dónde paró, no afirma un corte', (tester) async {
      await movie(
        tester,
        FakeServices(info: movieInfo)..rows['m1'] = seen('m1', 40, 125),
      );
      await key(tester, okKey);
      EventBus().emit('cast_player_completed', 'm1');
      await calm(tester);
      expect(find.text('REPRODUCTOR'), findsOneWidget);
      expect(find.text('Se cortó la reproducción'), findsNothing);
    });

    testWidgets('en el teléfono también se cierra al acabar, no al pausar', (
      tester,
    ) async {
      final s = await movie(tester, FakeServices(info: movieInfo), tv: false);
      await tester.tap(find.byKey(const ValueKey(_play)));
      await calm(tester);
      s.beats.add(_beat(1000, total: 7500));
      s.beats.add(_beat(1000, playing: false, total: 7500));
      await calm(tester);
      expect(find.text('REPRODUCTOR'), findsOneWidget);
      s.beats.add(_beat(7499, total: 7500));
      s.beats.add(_beat(7500, playing: false, total: 7500));
      await calm(tester);
      expect(find.text('REPRODUCTOR'), findsNothing);
      expect(find.byKey(const ValueKey(_play)), findsOneWidget);
    });
  });

  group('el proveedor ya no lo tiene', () {
    testWidgets('vuelve a la ficha, lo dice y no entra otra vez', (
      tester,
    ) async {
      final s = await movie(
        tester,
        FakeServices(info: movieInfo)..missing.add('m1'),
      );
      await key(tester, okKey);
      await tester.pump(DetailPlayerPage.goneCheckDelay);
      await calm(tester);
      await shot(tester, 'fichas/pelicula_tv_404.png');
      expect(focusKey(), _play);
      expect(
        find.text('Tu proveedor ya no tiene esta película.'),
        findsOneWidget,
      );
      await key(tester, okKey);
      expect(s.played, hasLength(1));
      // Vuelve a estar: se reproduce y el aviso desaparece.
      s.missing.clear();
      await key(tester, okKey);
      expect(s.played, hasLength(2));
      s.beats.add(_beat(5));
      await atras(tester);
      expect(find.byKey(const ValueKey('ficha:aviso')), findsNothing);
    });

    testWidgets('si ya se ve, no se pregunta nada', (tester) async {
      final s = await movie(
        tester,
        FakeServices(info: movieInfo)..missing.add('m1'),
      );
      await key(tester, okKey);
      s.beats.add(_beat(1));
      await tester.pump(DetailPlayerPage.goneCheckDelay);
      await calm(tester);
      expect(s.goneChecks, 0);
      expect(find.text('REPRODUCTOR'), findsOneWidget);
    });

    testWidgets('desde «Seguir viendo» acaba en la ficha con el aviso', (
      tester,
    ) async {
      await movie(
        tester,
        FakeServices(info: movieInfo)..missing.add('m1'),
        autoPlay: true,
      );
      await tester.pump(DetailPlayerPage.goneCheckDelay);
      await calm(tester);
      expect(find.byKey(const ValueKey('ficha:aviso')), findsOneWidget);
      await atras(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('episodio: diálogo y foco de vuelta en él', (tester) async {
      await series(
        tester,
        FakeServices(cached: seriesDetail({1: 4}))..missing.add('s1e1'),
      );
      await key(tester, okKey);
      await tester.pump(DetailPlayerPage.goneCheckDelay);
      await calm(tester);
      expect(
        find.textContaining('Tu proveedor ya no tiene este episodio.'),
        findsOneWidget,
      );
      await key(tester, okKey);
      expect(focusKey(), 'f:ficha:episodio:s1e1');
    });
  });

  group('corregir coincidencia', () {
    const right = TmdbSearchResult(
      id: 21,
      mediaType: TmdbMediaType.movie,
      title: 'El faro',
      releaseDate: '2019-10-18',
      voteAverage: 7,
    );
    const other = TmdbSearchResult(
      id: 22,
      mediaType: TmdbMediaType.movie,
      title: 'Bruma',
      releaseDate: '1980-01-01',
      voteAverage: 6,
    );

    testWidgets('elegir, buscar otro con el teclado y volver a la automática', (
      tester,
    ) async {
      final s = FakeServices(info: movieInfo, tmdbResult: movieTmdb)
        ..matches = [right, other];
      await movie(tester, s);
      Future<void> open() async {
        while (focusKey() != 'f:ficha:mas') {
          await key(tester, derecha);
        }
        await key(tester, okKey);
        while (focusKey() != 'f:menu:coincidencia') {
          await key(tester, abajo);
        }
        await key(tester, okKey);
      }

      await open();
      await shot(tester, 'fichas/coincidencia.png');
      expect(focusKey(), 'f:coincidencia:21');
      await key(tester, okKey);
      expect(s.manual['m1'], 21);
      expect(s.tmdbIds.last, 21);

      await open();
      await key(tester, arriba);
      expect(focusKey(), 'f:coincidencia:buscar');
      await key(tester, okKey);
      expect(focusedLabel(), 'A');
      await shot(tester, 'fichas/coincidencia_teclado.png');
      await tester.tap(find.text('✕'));
      for (final l in ['B', 'R', 'U']) {
        await tester.tap(find.text(l));
      }
      await tester.pump();
      expect(find.text('bru'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('f:coincidencia:ir')));
      await calm(tester);
      expect(focusKey(), 'f:coincidencia:22');
      await key(tester, abajo);
      expect(focusKey(), 'f:coincidencia:ninguna');
      await key(tester, abajo);
      expect(focusKey(), 'f:coincidencia:automatica');
      await key(tester, okKey);
      expect(s.manual, isEmpty);
      expect(s.tmdbIds.last, isNull, reason: 'busca otra vez por título');
      expect(s.persisted, isEmpty, reason: 'nada manual en el catálogo');
      expect(focusKey(), 'f:ficha:mas');
    });

    testWidgets('«ninguno es correcto» quita los datos de TMDb', (
      tester,
    ) async {
      final s = FakeServices(info: movieInfo, tmdbResult: movieTmdb)
        ..manual['m1'] = 0;
      await movie(tester, s);
      expect(s.tmdbIds, isEmpty);
      expect(find.text('Reparto'), findsNothing);
    });
  });

  testWidgets('otras versiones: carril propio que abre cada una', (
    tester,
  ) async {
    final s = FakeServices(info: movieInfo)
      ..versions = [
        movieItem(id: 'v1', name: 'El faro LATINO FHD'),
        movieItem(id: 'v2', name: 'El faro VOSE'),
      ];
    await movie(tester, s);
    await shot(tester, 'fichas/pelicula_tv_versiones.png');
    expect(find.text('Otras versiones'), findsOneWidget);
    await key(tester, abajo, times: 2);
    expect(focusKey(), 'f:ficha:version:v1');
    await key(tester, derecha, times: 3);
    expect(focusKey(), 'f:ficha:version:v2');
    expect(find.text('VOSE'), findsWidgets);
    expectFocusVisible();
  });

  testWidgets('serie M3U: otra versión de una categoría bloqueada pide el PIN', (
    tester,
  ) async {
    ContentItem m3u(String id) =>
        ContentItem(id, 'La costa', '', ContentType.series);
    final s = FakeServices(cached: seriesDetail({1: 3}))
      ..versions = [m3u('libre'), m3u('cerrada')]
      ..categories = {'libre': 'a', 'cerrada': 'b'};
    await setUpDetail(s, tv: true);
    AppState.currentPlaylist = Playlist(
      id: 'lista',
      name: 'M3U',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
    );
    await UserPreferences.setLockedCategories(['b']);
    FlutterSecureStorage.setMockInitialValues({'parental.pin': 'c2Fs:aGFzaA=='});
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    await openDetail(tester, SeriesScreen(contentItem: seriesItem()));
    await key(tester, izquierda);
    while (focusKey() != 'f:ficha:mas') {
      await key(tester, focusKey() == _play ? abajo : derecha);
    }
    await key(tester, okKey);
    await key(tester, abajo);
    await key(tester, okKey);
    expect(focusKey(), 'f:ficha:version:libre');
    final before = find.byType(SeriesScreen, skipOffstage: false);
    final open = before.evaluate().length;
    await key(tester, derecha);
    await key(tester, okKey);
    expect(before.evaluate(), hasLength(open), reason: 'espera el PIN');
    expect(focusKey(), isNot('f:ficha:version:cerrada'));
    await atras(tester);
    expect(before.evaluate(), hasLength(open));
    await key(tester, izquierda);
    await key(tester, okKey);
    expect(before.evaluate(), hasLength(open + 1));
  });

  group('serie', () {
    testWidgets('J4: T2 E5 desde la entrada en siete pulsaciones', (
      tester,
    ) async {
      final s = await series(
        tester,
        FakeServices(cached: seriesDetail({1: 8, 2: 10})),
      );
      // La primera fue OK en el póster.
      expect(
        find.byKey(const ValueKey('ficha:siguiente-temporada')),
        findsOneWidget,
      );
      await key(tester, derecha);
      expect(focusKey(), 'f:ficha:episodio:s2e1');
      await key(tester, abajo, times: 4);
      await key(tester, okKey);
      expect(s.played.single.item.id, 's2e5');
    });

    testWidgets('J16: temporada vista en cinco, aunque sea larga', (
      tester,
    ) async {
      final s = await series(
        tester,
        FakeServices(cached: seriesDetail({1: 24, 2: 3})),
      );
      await key(tester, abajo);
      await key(tester, menuKey);
      await key(tester, abajo, times: 3);
      expect(focusKey(), 'f:menu:temporada');
      await key(tester, okKey);
      expect(s.rows, hasLength(24));
      // El aviso no tapa las temporadas.
      final notice = tester.getRect(find.byKey(const ValueKey('ficha:aviso')));
      expect(notice.right, lessThanOrEqualTo(352));
      await shot(tester, 'fichas/serie_tv_aviso.png');
      await tester.pump(const Duration(seconds: 8));
      expect(find.byKey(const ValueKey('ficha:aviso')), findsNothing);
      expect(find.textContaining('Visto'), findsWidgets);
    });

    testWidgets('descargar temporada pide permiso y encola los que faltan', (
      tester,
    ) async {
      final s = await series(
        tester,
        FakeServices(cached: seriesDetail({1: 4, 2: 3})),
      );
      await key(tester, izquierda);
      await key(tester, menuKey);
      while (focusKey() != 'f:menu:descargar-temporada') {
        await key(tester, abajo);
      }
      await tester.runAsync(() async {
        await tester.sendKeyEvent(okKey);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await calm(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await calm(tester);
      expect(find.text('¿Descargar 4 episodios?'), findsOneWidget);
      expect(focusedLabel(), 'Cancelar');
      await key(tester, derecha);
      await key(tester, okKey);
      expect(s.downloaded.map((i) => i.id), ['s1e1', 's1e2', 's1e3', 's1e4']);
      expect(s.downloaded.first.name, 'La costa · T1 E1 · Capítulo de prueba 1');
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('panel colgado: a los quince segundos se puede reintentar', (
      tester,
    ) async {
      final gate = Completer<void>();
      final s = FakeServices(fetched: seriesDetail({1: 3}))
        ..gate = gate.future;
      await series(tester, s);
      expect(find.text('Reintentar'), findsNothing);
      await tester.pump(const Duration(seconds: 15));
      await calm(tester);
      expect(focusedLabel(), 'Reintentar');
      gate.complete();
      await key(tester, okKey);
      expect(focusKey(), 'f:ficha:episodio:s1e1');
    });
  });

  testWidgets('película con el panel colgado: TMDb no espera por él', (
    tester,
  ) async {
    final gate = Completer<void>();
    await movie(
      tester,
      FakeServices(tmdbResult: movieTmdb)..gate = gate.future,
    );
    expect(find.text('Luz Vega'), findsOneWidget);
    gate.complete();
    await calm(tester);
  });
}
