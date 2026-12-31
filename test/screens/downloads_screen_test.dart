// Mi lista → Descargas y el botón de descargar, con el mando de la TV y en un
// teléfono: foco inicial, recorrido, menús, ATRÁS, deshacer y sin red.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/descargas_prefs.dart';
import 'package:rensi_iptv/screens/downloads/play_download.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/download_button.dart';
import 'package:rensi_iptv/widgets/download_group.dart';

import '../design/design_harness.dart';
import '../helpers/download_harness.dart';

const _ok = LogicalKeyboardKey.select;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _menu = LogicalKeyboardKey.contextMenu;

void main() {
  late DownloadHarness h;
  final played = <(ContentItem, List<ContentItem>, String?)>[];
  final original = downloadPlayer;

  setUpAll(loadDesignFonts);
  setUp(() {
    h = DownloadHarness()..install();
    played.clear();
    downloadPlayer = (item, queue) {
      played.add((item, queue, AppState.currentPlaylist?.id));
      return const Scaffold(body: Text('reproductor'));
    };
  });
  tearDown(() => downloadPlayer = original);

  /// La base de datos y los archivos son de verdad: necesitan tiempo de verdad.
  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await press(tester, k);
    await flush(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await flush(tester);
  }

  void surface(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    h.tv = size == tvSurface;
    addTearDown(() {
      tester.view.reset();
    });
  }

  Future<void> open(WidgetTester tester, Widget screen,
      {Size size = tvSurface, Locale locale = const Locale('es')}) async {
    surface(tester, size);
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => Center(
          child: RensiButton(
            key: const ValueKey('f:entrar'),
            label: 'Entrar',
            autofocus: true,
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen)),
          ),
        ),
      ),
      surface: size,
      locale: locale,
    );
    await tester.tap(find.text('Entrar'));
    await flush(tester);
  }

  Future<void> end(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
    await tester.runAsync(h.close);
  }

  bool focused(WidgetTester tester, String key) {
    final node = FocusManager.instance.primaryFocus?.context;
    var found = false;
    node?.visitAncestorElements((e) {
      found = e.widget.key == ValueKey(key);
      return !found;
    });
    return found;
  }

  testWidgets('TV · vacío: el foco cae en Importar y se enciende la vista previa',
      (tester) async {
    await open(tester, const DownloadsScreen());
    expect(find.text('Descargas (vista previa)'), findsOneWidget);
    expect(find.text('Aún no hay descargas'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    expect(await tester.runAsync(dlTvPreview.read), isTrue);
    await back(tester);
    expect(find.text('Entrar'), findsOneWidget);
    await end(tester);
  });

  testWidgets('TV · recorrido, menú, pausar, y ATRÁS cierra solo el menú',
      (tester) async {
    late int a, b;
    await tester.runAsync(() async {
      a = await h.insert(
          contentId: 'a', status: 'queued', title: 'Primera', addedAt: 1);
      b = await h.insert(
          contentId: 'b',
          title: 'Segunda',
          bytes: 2 * gb,
          path: h.file('b.mkv').path,
          addedAt: 2);
      await h.settle();
      h.engine.progress(a, 0.25, total: 4 * gb);
      await h.settle();
    });
    await open(tester, const DownloadsScreen());
    expect(find.text('EN CURSO'), findsOneWidget);
    expect(find.text('LISTAS PARA VER'), findsOneWidget);
    expect(find.text('25 % · 1.0 GB de 4.0 GB'), findsOneWidget);
    expect(find.textContaining('100 GB libres'), findsOneWidget);
    expect(focused(tester, 'f:descarga:$a'), isTrue);

    await key(tester, _down);
    expect(focused(tester, 'f:descarga:$b'), isTrue);
    await key(tester, _up);
    await key(tester, _ok);
    expect(find.text('Cancelar descarga'), findsOneWidget);
    await back(tester);
    expect(find.text('Cancelar descarga'), findsNothing);
    expect(focused(tester, 'f:descarga:$a'), isTrue);

    await key(tester, _ok);
    await key(tester, _ok); // Pausar es la primera
    expect(find.text('Pausada · 25 %'), findsOneWidget);
    expect(focused(tester, 'f:descarga:$a'), isTrue);

    await key(tester, _up); // a los botones de arriba
    expect(focused(tester, 'f:descarga:$a'), isFalse);
    await back(tester);
    expect(find.text('Entrar'), findsOneWidget);
    await end(tester);
  });

  testWidgets('TV · eliminar se deshace cinco segundos; después el foco no se pierde',
      (tester) async {
    late int a, b;
    final fa = h.file('a.mkv');
    await tester.runAsync(() async {
      a = await h.insert(
          contentId: 'a', title: 'Primera', bytes: 10, path: fa.path, addedAt: 2);
      b = await h.insert(
          contentId: 'b',
          title: 'Segunda',
          bytes: 10,
          path: h.file('b.mkv').path,
          addedAt: 1);
    });
    await open(tester, const DownloadsScreen());
    Future<void> delete() async {
      await key(tester, _menu);
      await key(tester, _down);
      await key(tester, _ok);
    }

    await delete();
    expect(find.text('Eliminada'), findsOneWidget);
    expect(find.text('Deshacer'), findsOneWidget);
    expect(focused(tester, 'f:descarga:$a'), isTrue);
    await key(tester, _ok);
    expect(find.text('Eliminada'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await flush(tester);
    expect(fa.existsSync(), isTrue);

    await delete();
    await tester.pump(const Duration(seconds: 6));
    await flush(tester);
    expect(find.text('Primera'), findsNothing);
    expect(fa.existsSync(), isFalse);
    expect(focused(tester, 'f:descarga:$b'), isTrue);
    await end(tester);
  });

  testWidgets('sin red: aviso fijo y se reproduce con el progreso de la lista',
      (tester) async {
    h.net = DownloadNetwork.offline;
    final real = Playlist(
        id: 'p', name: 'P', type: PlaylistType.xtream, createdAt: DateTime(2026));
    final path = h.file('a.mkv').path;
    await tester.runAsync(() async {
      await h.insert(contentId: 'a', title: 'Primera', bytes: 10, path: path);
      await WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: 'p',
        contentType: ContentType.vod,
        streamId: 'a',
        title: 'Primera',
        lastWatched: DateTime(2026, 1, 1),
        watchDuration: const Duration(minutes: 20),
        totalDuration: const Duration(minutes: 90),
      ));
    });
    AppState.currentPlaylist = real;
    await open(tester, const DownloadsScreen());
    expect(find.text('Sin conexión. Puedes ver lo que tienes descargado.'),
        findsOneWidget);
    await key(tester, _ok);
    expect(find.text('reproductor'), findsOneWidget);
    final (item, _, list) = played.first;
    expect(item.url, path);
    expect(list, offlinePlaylistId);
    await tester.runAsync(() async {
      final h0 =
          await WatchHistoryService().getWatchHistory(offlinePlaylistId, 'a');
      expect(h0!.watchDuration, const Duration(minutes: 20),
          reason: 'sigue donde se dejó en la lista');
      await WatchHistoryService().saveWatchHistory(h0
        ..watchDuration = const Duration(minutes: 40)
        ..lastWatched = DateTime(2026, 1, 2));
    });
    await back(tester);
    expect(focused(tester, 'f:descarga:1'), isTrue);
    expect(AppState.currentPlaylist, same(real));
    await tester.runAsync(() async {
      final after = await WatchHistoryService().getWatchHistory('p', 'a');
      expect(after!.watchDuration, const Duration(minutes: 40));
    });
    await end(tester);
  });

  testWidgets('serie: la cola son los episodios descargados, en orden',
      (tester) async {
    await tester.runAsync(() async {
      for (final e in [2, 1, 3]) {
        await h.db.into(h.db.m3uItems).insert(_m3uItem(e));
        await h.db.into(h.db.m3uEpisodes).insert(_m3uEpisode(e));
        await h.insert(
          contentId: 'i$e',
          playlist: 'm',
          type: 'series',
          title: 'E$e',
          bytes: 10,
          path: h.file('e$e.mp4').path,
          url: 'http://lista/$e.mp4',
        );
      }
    });
    await open(tester, const DownloadsScreen(), size: phoneSurface);
    await tester.tap(find.text('E2'));
    await flush(tester);
    expect(played.first.$1.id, 'i2');
    expect(played.first.$2.map((i) => i.id), ['i1', 'i2', 'i3']);
    expect(played.first.$1.seriesId, 's');
    await end(tester);
  });

  testWidgets('archivo borrado por fuera y unidad desconectada son distintos',
      (tester) async {
    await tester.runAsync(() async {
      await h.insert(
          contentId: 'a',
          title: 'En el USB',
          bytes: 10,
          path: '/storage/desconectada/a.mkv',
          addedAt: 2);
      await h.insert(
          contentId: 'b', title: 'Perdida', bytes: 10, path: '/no/b.mkv');
    });
    await open(tester, const DownloadsScreen());
    await key(tester, _ok);
    expect(find.text('Está en una unidad que no está conectada'), findsOneWidget);
    await key(tester, _down);
    await key(tester, _ok);
    await tester.runAsync(() async {
      expect(await h.statuses(), {'a': 'complete', 'b': 'failed'});
    });
    expect(played, isEmpty);
    await end(tester);
  });

  for (final (size, locale) in [
    (tvSurface, 'de'),
    (phoneSurface, 'es'),
    (phoneSurface, 'ar'),
    (tabletSurface, 'ru'),
  ]) {
    testWidgets('todos los estados y el panel de ajustes caben · $size · $locale',
        (tester) async {
      await tester.runAsync(() async {
        await h.insert(
            contentId: 'x', title: 'Una película con un título larguísimo que '
                'no cabe en una sola línea de ninguna pantalla',
            bytes: 10, path: '/x', watched: true);
        for (final (i, w) in [
          DownloadWait.playing,
          DownloadWait.quota,
          DownloadWait.provider,
        ].indexed) {
          await h.insert(
              contentId: 'q$i', status: 'queued', error: w, total: 9 * gb,
              addedAt: 5 + i);
        }
        await h.insert(contentId: 'f', status: 'failed', error: 'http:403');
        await h.insert(
            contentId: 'z', status: 'paused', bytes: gb, total: 3 * gb);
      });
      await open(tester, const DownloadsScreen(),
          size: size, locale: Locale(locale));
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('f:descargas:ajustes')));
      await flush(tester);
      expect(find.byKey(const ValueKey('f:descargas:dl_location')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('f:descargas:dl_wifi_only')),
          size == tvSurface ? findsNothing : findsOneWidget);
      await back(tester);
      await end(tester);
    });
  }

  for (final (size, locale, scale) in [
    (tvSurface, 'es', 1.3),
    (phoneSurface, 'es', 1.0),
    (phoneSurface, 'de', 1.3),
  ]) {
    testWidgets(
        'con un solo almacenamiento dice cómo tener otro, sin cortarlo · '
        '$size · $locale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, const DownloadsScreen(),
          size: size, locale: Locale(locale));
      await tester.tap(find.byKey(const ValueKey('f:descargas:ajustes')));
      await flush(tester);
      final loc = lookupAppLocalizations(Locale(locale));
      final text = find.textContaining(loc.des_location_only);
      expect(text, findsOneWidget);
      expect(
          tester
              .renderObject<RenderParagraph>(find.descendant(
                  of: text, matching: find.byType(RichText)))
              .didExceedMaxLines,
          isFalse);
      expect(tester.takeException(), isNull);
      await back(tester);
      await end(tester);
    });
  }

  testWidgets('TV · ajustes con el mando: tope, interruptor y ATRÁS por capas',
      (tester) async {
    await tester.runAsync(
        () => h.insert(contentId: 'a', bytes: 10, path: '/a'));
    await open(tester, const DownloadsScreen());
    await tester.tap(find.byKey(const ValueKey('f:descargas:ajustes')));
    await flush(tester);
    expect(focused(tester, 'f:descargas:dl_location'), isTrue);
    await key(tester, _down);
    await key(tester, _down);
    expect(focused(tester, 'f:descargas:dl_quota_gb'), isTrue);
    await key(tester, _ok);
    await key(tester, _down);
    await key(tester, _down);
    await key(tester, _ok);
    expect(await tester.runAsync(dlQuotaGb.read), 10);
    expect(find.text('10 GB'), findsOneWidget);
    await key(tester, _down);
    await key(tester, _ok);
    expect(await tester.runAsync(dlDeleteWatched.read), isTrue);
    await key(tester, _up);
    await key(tester, _ok);
    await back(tester);
    expect(focused(tester, 'f:descargas:dl_quota_gb'), isTrue);
    await back(tester);
    expect(find.byKey(const ValueKey('f:descargas:dl_quota_gb')), findsNothing);
    expect(find.textContaining('Tope 10 GB'), findsOneWidget);
    await end(tester);
  });

  group('botón', () {
    final item = ContentItem('http://lista/cine/uno.mp4', 'Uno', '',
        ContentType.vod);
    Widget host() => Scaffold(
        body: Center(child: DownloadButton(item: item)));

    testWidgets('descargar → anillo → pausar → descargada', (tester) async {
      await open(tester, host(), size: phoneSurface);
      await tester.tap(find.byIcon(RensiIcons.download));
      await flush(tester);
      await flush(tester);
      final id = h.engine.started.single.rowId;
      h.engine.progress(id, 0.5, total: 1000);
      await flush(tester);
      final ring = tester.widget<CircularProgressIndicator>(
          find.byType(CircularProgressIndicator));
      expect(ring.value, 0.5);

      await tester.tap(find.byType(DownloadButton));
      await flush(tester);
      await tester.tap(find.text('Pausar'));
      await flush(tester);
      expect(h.engine.paused, [id]);
      await tester.tap(find.byType(DownloadButton));
      await flush(tester);
      await tester.tap(find.text('Reanudar'));
      await flush(tester);
      await flush(tester);
      await tester.runAsync(() => h.engine.finish(id));
      await flush(tester);
      await flush(tester);
      expect(find.byIcon(RensiIcons.downloadDone), findsOneWidget);
      await tester.tap(find.byType(DownloadButton));
      await flush(tester);
      await tester.tap(find.text('Ver sin conexión'));
      await flush(tester);
      expect(played.first.$1.url, endsWith('.mp4'));
      expect(played.first.$1.url, startsWith(h.dir.path));
      await end(tester);
    });

    testWidgets('datos móviles: esperar al Wi-Fi la deja en cola', (tester) async {
      h.net = DownloadNetwork.mobile;
      await open(tester, host(), size: phoneSurface);
      await tester.tap(find.byIcon(RensiIcons.download));
      await flush(tester);
      await tester.tap(find.text('Esperar al Wi-Fi'));
      await flush(tester);
      await flush(tester);
      await tester.runAsync(() async {
        expect((await h.statuses()).values, [DownloadWait.wifi]);
      });
      await end(tester);
    });

    testWidgets('en la TV no sale hasta encender la vista previa', (tester) async {
      await open(tester, host());
      expect(find.byIcon(RensiIcons.download), findsNothing);
      await tester.runAsync(h.service.enablePreview);
      await flush(tester);
      expect(find.byIcon(RensiIcons.download), findsOneWidget);
      await end(tester);
    });
  });

  testWidgets('el progreso de una temporada se actualiza solo', (tester) async {
    await open(
      tester,
      DownloadGroupBuilder(
        contentIds: const ['1', '2'],
        playlistId: 'p',
        builder: (_, g) =>
            Text('${g.complete}/${g.requested} ${(g.fraction * 100).round()}'),
      ),
      size: phoneSurface,
    );
    expect(find.text('0/2 0'), findsOneWidget);
    await tester.runAsync(() async {
      await h.service.enqueueAll([h.movie('1'), h.movie('2')]);
      await h.settle();
      await h.engine.finish(h.engine.started.first.rowId);
      await h.settle();
    });
    await flush(tester);
    expect(find.text('1/2 50'), findsOneWidget);
    await end(tester);
  });
}

M3uItemsCompanion _m3uItem(int e) => M3uItemsCompanion.insert(
    id: 'i$e', playlistId: 'm', url: 'http://lista/$e.mp4', contentType: 2);

M3uEpisodesCompanion _m3uEpisode(int e) => M3uEpisodesCompanion.insert(
    playlistId: 'm',
    seriesId: 's',
    seasonNumber: 1,
    episodeNumber: e,
    name: 'E$e',
    url: 'http://lista/$e.mp4');
