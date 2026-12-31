import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/catalog_load.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/xtream_code_home_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart' as kind;
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/progress_step.dart';
import 'package:rensi_iptv/navigation/home/home_tv.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/onboarding/first_sync_view.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_data_loader_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import '../../integration/harness.dart';
import 'support.dart';

/// Panel Xtream local cuyas películas tardan lo que diga [movies].
class _Panel {
  late HttpServer server;
  var movies = Completer<void>();
  bool fail = false, empty = false;
  int movieRequests = 0;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      Object body;
      switch (r.uri.queryParameters['action']) {
        case null:
          body = {
            'user_info': {
              'username': 'u', 'password': 'p', 'auth': 1, 'status': 'Active',
              'exp_date': '1900000000', 'is_trial': '0', 'active_cons': '0',
              'created_at': '1700000000', 'max_connections': '1',
              'message': '', 'allowed_output_formats': ['ts'], //
            },
            'server_info': {
              'url': 'h', 'port': '80', 'https_port': '443',
              'server_protocol': 'http', 'rtmp_port': '1',
              'timezone': 'UTC', 'timestamp_now': 1700000000,
              'time_now': '2026-01-01 00:00:00', //
            },
          };
        case 'get_live_categories' ||
              'get_vod_categories' ||
              'get_series_categories':
          body = [
            {'category_id': '1', 'category_name': 'Uno', 'parent_id': 0},
          ];
        case 'get_live_streams':
          body = [
            for (var i = 0; i < 1234; i++)
              {
                'num': i, 'name': 'Canal $i', 'stream_type': 'live',
                'stream_id': i, 'stream_icon': '', 'epg_channel_id': '',
                'category_id': '1', //
              },
          ];
        case 'get_vod_streams':
          movieRequests++;
          await movies.future;
          body = [
            {
              'num': 1, 'name': 'Peli', 'stream_id': 9001, 'stream_icon': '',
              'category_id': '1', 'rating': '5', 'rating_5based': 2.5,
              'container_extension': 'mp4', 'added': '1700000000', //
            },
          ];
        default:
          body = <Object>[];
      }
      if (empty && r.uri.queryParameters['action'] != null) body = <Object>[];
      r.response.statusCode = fail ? 500 : 200;
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(body));
      await r.response.close();
    });
  }

  Playlist get playlist => Playlist(
    id: 'x1',
    name: 'Casa',
    type: PlaylistType.xtream,
    url: 'http://127.0.0.1:${server.port}',
    username: 'u',
    password: 'p',
    createdAt: DateTime(2026),
  );
}

class _Load extends ChangeNotifier implements CatalogLoad {
  _Load(this.counts, this.currentStep);
  final Map<ProgressStep, int> counts;
  @override
  final ProgressStep currentStep;
  @override
  String? get errorMessage => null;
  @override
  String? get errorKey => null;
  @override
  int? countOf(ProgressStep step) => counts[step];
  @override
  Future<bool> loadAllData() async => true;
}

void main() {
  late _Panel panel;
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    HttpOverrides.global = null;
    panel = _Panel();
  });
  tearDown(tearDownHarness);

  Future<void> until(WidgetTester tester, bool Function() test) async {
    for (var i = 0; i < 200 && !test(); i++) {
      await real(tester, times: 1);
    }
    expect(test(), isTrue);
  }

  bool shown(Finder f) => f.evaluate().isNotEmpty;

  /// Vacía los temporizadores del Inicio y los del cliente HTTP.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 4; i++) {
      await real(tester, times: 4);
      await tester.pump(const Duration(seconds: 30));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      await panel.start();
      await PlaylistService.savePlaylist(panel.playlist);
    });
    addTearDown(() => panel.server.close(force: true));
    await pumpOn(
      tester,
      XtreamCodeDataLoaderScreen(playlist: panel.playlist, refreshAll: true),
      tv: true,
    );
  }

  testWidgets('con los canales dentro se entra ya, y el resto llega solo', (
    tester,
  ) async {
    await open(tester);
    expect(focusKey(), isNull, reason: 'aún no hay nada que explorar');
    await until(tester, () => focusKey() == 'sync:explorar');
    expect(find.text('1.234'), findsOneWidget);
    expect(find.byType(XtreamCodeHomeScreen), findsNothing);

    final reloaded = <String>[];
    Future<void> home(String id) async => reloaded.add(id);
    CatalogSync.instance.addListener(home);
    addTearDown(() => CatalogSync.instance.removeListener(home));
    await ok(tester);
    await until(tester, () => shown(find.byType(XtreamCodeHomeScreen)));
    expect(CatalogSync.instance.isRunning('x1'), isTrue);
    expect(await UserPreferences.getLastPlaylist(), 'x1');
    expect(await UserPreferences.getFirstSyncPending(), 'x1');

    panel.movies.complete();
    await until(tester, () => reloaded.isNotEmpty);
    expect(reloaded, ['x1']);
    expect(await UserPreferences.getFirstSyncPending(), '');
    expect(CatalogSync.instance.isRunning('x1'), isFalse);
    expect(panel.movieRequests, 1, reason: 'una sola descarga');
    final movies = await tester.runAsync(
      () => harnessDb.select(harnessDb.vodStreams).get(),
    );
    expect(movies, hasLength(1));
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('el Inicio real recarga sus filas sin moverse', (tester) async {
    await open(tester);
    await until(tester, () => focusKey() == 'sync:explorar');
    await ok(tester);
    await until(tester, () => shown(find.byType(HomeShell)));
    final shell = tester.state(find.byType(HomeShell));
    final home = Provider.of<XtreamCodeHomeController>(
      tester.element(find.byType(HomeShell)),
      listen: false,
    );
    expect(home.movieCategories, isEmpty);
    panel.movies.complete();
    await until(tester, () => home.movieCategories.isNotEmpty);
    expect(identical(tester.state(find.byType(HomeShell)), shell), isTrue);
    expect(panel.movieRequests, 1);
    await close(tester);
  });

  // «Todavía no hay películas ni series» solo cuando se sabe que no las hay.
  const nothing = 'Todavía no hay películas ni series en esta lista.';
  const loading = 'Cargando tu lista…';
  const failed = 'Reintentar';

  /// Avanza cuadro a cuadro: el mensaje de vacío no puede salir en ninguno.
  Future<void> watch(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      expect(find.text(nothing), findsNothing);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(done(), isTrue);
  }

  /// Arranque con la lista guardada y abierta la última vez, como tras
  /// actualizar la app.
  Future<void> boot(
    WidgetTester tester, {
    bool stored = false,
    bool pending = false,
  }) async {
    await tester.runAsync(() async {
      await panel.start();
      await PlaylistService.savePlaylist(panel.playlist);
      await UserPreferences.setLastPlaylist('x1');
      if (pending) await UserPreferences.setFirstSyncPending('x1');
      if (stored) {
        await UserPreferences.setLastSync('x1', DateTime.now());
        for (var i = 0; i < 30; i++) {
          await harnessDb.customStatement(
            'INSERT INTO categories (category_id, category_name, parent_id, '
            "playlist_id, type) VALUES ('$i', 'Cine $i', 0, 'x1', 'vod')",
          );
          await harnessDb.customStatement(
            'INSERT INTO vod_streams (stream_id, name, stream_icon, '
            'category_id, rating, rating5based, container_extension, '
            "playlist_id) VALUES ('$i', 'Peli $i', '', '$i', '5', 2.5, 'mp4', "
            "'x1')",
          );
        }
      }
    });
    addTearDown(() => panel.server.close(force: true));
    await pumpOn(tester, const AppInitializerScreen(), tv: true);
  }

  testWidgets('arranque tras actualizar: cargando hasta leer lo guardado', (
    tester,
  ) async {
    await boot(tester, stored: true);
    var seen = false;
    await watch(tester, () {
      seen = seen || shown(find.text(loading));
      return shown(find.byType(HomeTv));
    });
    expect(seen, isTrue, reason: 'mientras tanto se dice que carga');
    await real(tester);
    expect(focusKey(), startsWith('home:'), reason: 'el foco acaba en Inicio');
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('catálogo sin bajar: cargando, error con Reintentar, y llega', (
    tester,
  ) async {
    panel.fail = true;
    await boot(tester, pending: true);
    await watch(tester, () => shown(find.text(failed)));
    await real(tester);
    expect(focusedLabel(), failed);

    panel.fail = false;
    await ok(tester);
    await watch(tester, () => shown(find.text(loading)));
    // Una sola IZQUIERDA abre el raíl, y DERECHA vuelve.
    String? label() => FocusManager.instance.primaryFocus?.debugLabel;
    await real(tester, times: 2);
    expect(label(), 'inicio:cargando');
    await left(tester);
    expect(label(), isNot('inicio:cargando'));
    expect(focusKey(), startsWith('rail'));
    await right(tester);
    expect(label(), 'inicio:cargando');
    panel.movies.complete();
    await watch(tester, () => shown(find.byType(HomeTv)));
    await real(tester);
    expect(focusKey(), startsWith('home:'));
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('sin nada guardado ni anotado también se espera a la descarga', (
    tester,
  ) async {
    panel.fail = true;
    await boot(tester);
    await watch(tester, () => shown(find.text(failed)));
    panel.fail = false;
    panel.movies.complete();
    await real(tester);
    await ok(tester);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 1));
      await real(tester, times: 3);
    }
    await watch(tester, () => shown(find.byType(HomeTv)));
    await close(tester);
  });

  for (final empty in [false, true]) {
    testWidgets(
        'actualización a mano y nada guardado: se pregunta al servidor '
        '(${empty ? 'vacío de verdad' : 'con películas'})', (tester) async {
      panel.empty = empty;
      panel.movies.complete();
      await tester.runAsync(() async {
        await sourcesRefreshHours.write(0);
        await UserPreferences.setLastSync('x1', DateTime.now());
      });
      await boot(tester);
      final end = empty ? find.text(nothing) : find.byType(HomeTv);
      for (var i = 0; i < 80 && !shown(end); i++) {
        if (panel.movieRequests == 0) expect(find.text(nothing), findsNothing);
        await real(tester, times: 1);
      }
      expect(end, findsOneWidget);
      expect(find.text(loading), findsNothing);
      expect(panel.movieRequests, 1);
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }

  testWidgets('si de verdad no hay nada, se dice', (tester) async {
    panel.empty = true;
    panel.movies.complete();
    await boot(tester, pending: true);
    await until(tester, () => shown(find.text(nothing)));
    expect(find.text(loading), findsNothing);
    await close(tester);
  });

  // Una TV que venía de 2.23.0 y solo recibía: al añadir su primera lista, lo
  // enviado sigue en el Inicio, arriba y con lo que queda.
  for (final waits in [true, false]) {
    testWidgets(
        'lo enviado sigue en Inicio al añadir una lista '
        '(${waits ? 'entrando con el catálogo a medias' : 'ya completa'})', (
      tester,
    ) async {
      if (!waits) panel.movies.complete();
      await tester.runAsync(
        () => WatchHistoryService().saveWatchHistory(
          WatchHistory(
            playlistId: '__cast__:movil-1',
            contentType: kind.ContentType.vod,
            streamId: '77',
            lastWatched: DateTime(2026),
            title: 'Enviada',
            watchDuration: const Duration(minutes: 33),
            totalDuration: const Duration(minutes: 90),
          ),
        ),
      );
      await open(tester);
      if (waits) {
        await until(tester, () => focusKey() == 'sync:explorar');
        await ok(tester);
      }
      await until(tester, () => shown(find.byType(HomeShell)));
      await real(tester);
      void sentOnTop() {
        final row = find.text('Enviado desde el teléfono');
        expect(row.hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(row).dy, lessThan(270));
        expect(focusKey(), 'home:continue:77');
        expect(find.textContaining('57'), findsWidgets);
      }

      sentOnTop();
      if (waits) {
        panel.movies.complete();
        await until(tester, () => !CatalogSync.instance.isRunning('x1'));
        await real(tester);
        sentOnTop();
      }
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }

  testWidgets('al acabar en segundo plano, y al fallar, el aviso SE VE', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigatorKey,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Text('Inicio'),
      ),
    );
    addTearDown(RensiToast.hide);
    await tester.runAsync(() async {
      await panel.start();
      await PlaylistService.savePlaylist(panel.playlist);
    });
    addTearDown(() => panel.server.close(force: true));
    panel.movies.complete();
    AppState.currentPlaylist = panel.playlist;
    for (final (fail, text) in [
      (false, 'El catálogo ya está completo'),
      (true, 'No se pudo completar el catálogo. Se intentará la próxima vez.'),
    ]) {
      panel.fail = fail;
      await tester.runAsync(() async {
        await UserPreferences.setFirstSyncPending('x1');
        await CatalogSync.instance.resume(panel.playlist);
      });
      await until(tester, () => shown(find.text(text)));
    }
    RensiToast.hide();
    await close(tester);
  });

  testWidgets('sin tocar nada acaba en Inicio, como siempre', (tester) async {
    panel.movies.complete();
    await open(tester);
    await until(tester, () => shown(find.byType(XtreamCodeHomeScreen)));
    expect(await UserPreferences.getFirstSyncPending(), '');
    expect(await UserPreferences.getLastSync('x1'), isNotNull);
    await close(tester);
  });

  testWidgets('si la app se cierra a medias, el siguiente arranque la acaba', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await panel.start();
      panel.movies.complete();
      await PlaylistService.savePlaylist(panel.playlist);
      await CatalogSync.instance.resume(panel.playlist);
      expect(panel.movieRequests, 0, reason: 'nada pendiente');
      await UserPreferences.setFirstSyncPending('x1');
      await CatalogSync.instance.resume(panel.playlist);
      while (CatalogSync.instance.isRunning('x1')) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await UserPreferences.getFirstSyncPending(), '');
      expect(panel.movieRequests, 1);

      // Si falla, sigue pendiente y no cuenta como sincronizada.
      panel.fail = true;
      await UserPreferences.setFirstSyncPending('x1');
      await CatalogSync.instance.resume(panel.playlist);
      while (CatalogSync.instance.isRunning('x1')) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await UserPreferences.getFirstSyncPending(), 'x1');
      expect(
        (await UserPreferences.getLastSync('x1'))!.year,
        lessThan(2000),
      );
      await panel.server.close(force: true);
    });
  });

  testWidgets('servidor caído: reintentar tiene el foco', (tester) async {
    panel.fail = true;
    await open(tester);
    await until(tester, () => shown(find.byType(RensiStateView)));
    expect(focusedLabel(), 'Reintentar');
    panel
      ..fail = false
      ..movies.complete();
    await ok(tester);
    await until(tester, () => shown(find.byType(XtreamCodeHomeScreen)));
    await close(tester);
  });

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('sin desbordes en ${locale.languageCode}', (tester) async {
      for (final (tv, error) in [(true, null), (false, null), (true, 'x' * 90)]) {
        await setUpHarness(tv: tv);
        RensiDisplay.instance.debugSet(tvTextScale: 1.3);
        addTearDown(RensiDisplay.instance.debugSet);
        await pumpOn(
          tester,
          Builder(
            key: UniqueKey(),
            builder: (context) {
              final loc = AppLocalizations.of(context)!;
              return FirstSyncView(
                load: _Load(
                  const {ProgressStep.liveChannels: 40548},
                  ProgressStep.movies,
                ),
                title: 'Una lista con un nombre bastante largo para la tele',
                steps: [
                  (ProgressStep.userInfo, loc.connecting),
                  (ProgressStep.categories, loc.preparing_categories),
                  (ProgressStep.liveChannels, loc.preparing_live_streams),
                  (ProgressStep.movies, loc.preparing_movies),
                  (ProgressStep.series, loc.preparing_series),
                ],
                errorText: error,
                onRetry: () {},
                onClose: () {},
                onExplore: () {},
              );
            },
          ),
          tv: tv,
          locale: locale,
        );
        expect(tester.takeException(), isNull);
        if (tv) expectFocusVisible(tester);
      }
    });
  }
}
