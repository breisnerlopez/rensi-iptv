import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/title_menu.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/catalog/catalog_controller.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmark.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/watched_mark.dart';

import '../../helpers/catalog_seed.dart';
import '../detail/detail_harness.dart';

/// Trakt conectado sin red: solo dice si envía y cuántas reproducciones tiene.
class _Trakt extends TraktService {
  bool send = true;
  int plays = 3;
  final asked = <int>[];

  @override
  Future<void> load() async {}
  @override
  bool get isConnected => true;
  @override
  TraktSettings get settings => TraktSettings(send: send);
  @override
  Future<int?> playsToRemove(List<WatchHistory> rows) async {
    asked.add(rows.length);
    return plays;
  }
}

const _here = 'Solo aquí', _both = 'Aquí y en Trakt';
const _q = 'También se quitará de tu historial de Trakt';

void main() {
  late _Trakt trakt;
  setUp(() => TraktService.instance = trakt = _Trakt());
  tearDown(() => TraktService.instance = null);

  group('ficha de serie', () {
    late FakeServices s;
    setUp(() async {
      s = FakeServices(fetched: seriesDetail({1: 14, 2: 3}));
      for (var i = 1; i <= 14; i++) {
        s.rows['s1e$i'] = seen('s1e$i', 47, 47);
      }
      await setUpDetail(s, tv: true);
    });
    tearDown(tearDownDetail);

    Future<void> unmarkSeason(WidgetTester tester) async {
      await openDetail(tester, SeriesScreen(contentItem: seriesItem()));
      await key(tester, izquierda);
      await key(tester, arriba);
      expect(focusKey(), 'f:ficha:temporada:1');
      await key(tester, menuKey);
      final seen = <String?>[];
      while (focusKey() != 'f:menu:temporada-no-vista' && seen.length < 9) {
        seen.add(focusKey());
        await key(tester, abajo);
      }
      expect(focusKey(), 'f:menu:temporada-no-vista', reason: '$seen');
      await key(tester, okKey);
    }

    testWidgets('temporada: una sola pregunta, con cuántos y cuántas', (
      tester,
    ) async {
      await unmarkSeason(tester);
      expect(find.text(_q), findsOneWidget);
      expect(find.textContaining('¿Marcar 14 episodios'), findsOneWidget);
      expect(find.textContaining('3 según la última'), findsOneWidget);
      expect(trakt.asked, [14]);
      expect(focusKey(), 'f:dialogo:0');
      await key(tester, okKey); // Solo aquí
      expect(s.rows, isEmpty);
      expect(s.inTrakt, [false]);
      expect(find.text(_q), findsNothing);
    });

    testWidgets('Aquí y en Trakt; y deshacer no pregunta', (tester) async {
      await unmarkSeason(tester);
      await key(tester, derecha);
      expect(focusKey(), 'f:dialogo:1');
      await key(tester, okKey);
      expect(s.inTrakt, [true]);
      await key(tester, menuKey);
      for (var i = 0; i < 9 && focusKey() != 'f:menu:deshacer'; i++) {
        await key(tester, abajo);
      }
      await key(tester, okKey);
      expect(find.text(_q), findsNothing);
      expect(s.rows, hasLength(14));
      expect(s.changes.last, HistoryChange.undo);
    });

    for (final back in [true, false]) {
      testWidgets('${back ? 'ATRÁS' : 'Cancelar'} no toca nada', (
        tester,
      ) async {
        await unmarkSeason(tester);
        if (back) {
          await atras(tester);
        } else {
          for (var i = 0; i < 4 && focusKey() != 'f:dialogo:2'; i++) {
            await key(tester, i.isEven ? derecha : abajo);
          }
          expect(focusKey(), 'f:dialogo:2');
          await key(tester, okKey);
        }
        expect(s.rows, hasLength(14));
        expect(s.changes, isEmpty);
        expect(find.text(_q), findsNothing);
      });
    }
  });

  group('ficha de película', () {
    late FakeServices s;
    setUp(() async {
      s = FakeServices()..rows['m1'] = seen('m1', 90, 90);
      await setUpDetail(s, tv: true);
    });
    tearDown(tearDownDetail);

    Future<void> press(WidgetTester tester) async {
      await openDetail(tester, MovieScreen(contentItem: movieItem()));
      for (var i = 0; i < 8 && focusKey() != 'f:ficha:vista'; i++) {
        await key(tester, derecha);
      }
      expect(focusKey(), 'f:ficha:vista');
      await key(tester, okKey);
    }

    testWidgets('con el envío apagado no pregunta', (tester) async {
      trakt.send = false;
      await press(tester);
      expect(find.text(_q), findsNothing);
      expect(trakt.asked, isEmpty);
      expect(s.rows, isEmpty);
      expect(s.inTrakt, [false]);
    });

    testWidgets('con el envío encendido, sí', (tester) async {
      await press(tester);
      expect(find.text(_q), findsOneWidget);
      expect(s.rows, hasLength(1), reason: 'aún no se ha contestado');
      await tester.tap(find.text(_both));
      await calm(tester);
      expect(s.inTrakt, [true]);
    });
  });

  group('catálogo', () {
    final marks = <WatchedMark>[];
    setUp(() async {
      await setUpHarness(tv: true);
      CatalogFocusMemory.reset();
      AppState.currentPlaylist = catalogPlaylist;
      await seedCatalogCategories(harnessDb, movies: 2, series: 1);
      await harnessDb.insertVodStreams(syntheticMovies(10, categories: 2));
      await UserPreferences.setCatalogView(
          const CatalogSettings(scope: CatalogScope(CatalogScopeType.all))
              .encode(),
          series: false);
      marks.clear();
    });
    tearDown(tearDownHarness);

    for (final (label, inTrakt) in [
      (_here, false),
      (_both, true),
      ('Cancelar', null),
    ]) {
      testWidgets('menú: $label', (t) async {
        final sub = EventBus()
            .on<WatchedMark>(WatchedMark.event)
            .listen((m) => marks.add(m));
        addTearDown(sub.cancel);
        t.view.physicalSize = tvDp * 2;
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        await pumpScreen(t,
            const Scaffold(body: CatalogScreen(kind: CatalogKind.movies)),
            size: null);
        await dpad(t, LogicalKeyboardKey.contextMenu);
        await t.tap(find.text('Marcar como visto'));
        await settle(t);
        expect(find.text(_q), findsNothing);
        await dpad(t, LogicalKeyboardKey.contextMenu);
        await t.tap(find.text('Marcar como no visto'));
        await settle(t);
        expect(find.text(_q), findsOneWidget);
        expect(focusKey(), 'f:dialogo:0');
        expect(marks, hasLength(1));
        await t.tap(find.text(label));
        await settle(t);
        expect(find.text(_q), findsNothing);
        expect([for (final m in marks.skip(1)) m.inTrakt],
            [if (inTrakt != null) inTrakt]);
        RensiToast.hide();
        await settle(t);
      });
    }

    for (final (label, inTrakt) in [
      (_here, false),
      (_both, true),
      ('Cancelar', null),
    ]) {
      testWidgets('menú de una tarjeta de Inicio: $label', (t) async {
        final sub = EventBus()
            .on<WatchedMark>(WatchedMark.event)
            .listen((m) => marks.add(m));
        addTearDown(sub.cancel);
        t.view.physicalSize = tvDp * 2;
        t.view.devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final repo = CatalogRepository(playlist: catalogPlaylist, series: false);
        final movie = syntheticMovies(10, categories: 2).first;
        final item = ContentItem(
            movie.streamId, movie.name, '', ContentType.vod,
            vodStream: movie);
        await pumpScreen(
          t,
          Scaffold(
            body: Builder(
              builder: (tile) => RensiButton(
                key: const ValueKey('f:tarjeta'),
                label: 'Tarjeta',
                autofocus: true,
                onPressed: () => TitleMenu.show(tile, item),
              ),
            ),
          ),
          size: null,
        );
        Future<bool> watched() async =>
            (await repo.entriesById([item.id]))[item.id]!.watched;
        await ok(t);
        await settle(t);
        await t.tap(find.text('Marcar como visto'));
        await settle(t);
        expect(find.text(_q), findsNothing);
        expect(await watched(), isTrue);

        await ok(t);
        await settle(t);
        await t.tap(find.text('Marcar como no visto'));
        await settle(t);
        expect(find.text(_q), findsOneWidget);
        expect(focusKey(), 'f:dialogo:0');
        expect(trakt.asked, [1]);
        expect(marks, hasLength(1), reason: 'aún no se ha contestado');
        await t.tap(find.text(label));
        await settle(t);
        expect([for (final m in marks.skip(1)) m.inTrakt],
            [if (inTrakt != null) inTrakt]);
        expect(await watched(), inTrakt == null);
        expect(focusKey(), 'f:tarjeta', reason: 'el foco vuelve');
        RensiToast.hide();
        await settle(t);
      });
    }
  });

  group('en todos los idiomas', () {
    setUp(() => setUpHarness(tv: true));
    tearDown(tearDownHarness);
    for (final locale in AppLocalizations.supportedLocales) {
      for (final dp in [tvDp, phoneDp]) {
        testWidgets('$locale ${dp.width.toInt()}: cabe y el foco empieza en '
            '«solo aquí»', (tester) async {
          tester.view.devicePixelRatio = 2;
          tester.view.physicalSize = dp * 2;
          addTearDown(tester.view.reset);
          await tester.runAsync(loadFonts);
          ({bool inTrakt, bool asked})? got;
          await pumpScreen(
            tester,
            Builder(
              builder: (context) => TextButton(
                autofocus: true,
                onPressed: () async => got =
                    await askTraktUnmark(context, () async => [], lead: 'x'),
                child: const Text('abrir'),
              ),
            ),
            size: null,
            locale: locale,
          );
          await tester.tap(find.text('abrir'));
          await calm(tester);
          expect(tester.takeException(), isNull);
          expect(focusKey(), 'f:dialogo:0');
          final title = lookupAppLocalizations(locale).trk_unmark_q;
          final text = tester.renderObject(find.text(title));
          expect((text as dynamic).didExceedMaxLines, isFalse);
          await key(tester, okKey);
          expect(got, (inTrakt: false, asked: true));
        });
      }
    }
  });
}
