import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart' show DownloadsCompanion;
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/backup/backup_screen.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/screens/developer_screen.dart';
import 'package:rensi_iptv/screens/devices/conectar_movil_screen.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/diagnostics/safe_mode_screen.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_sources_screen.dart';
import 'package:rensi_iptv/screens/help/help_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_context_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_guide_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_settings_screen.dart';
import 'package:rensi_iptv/screens/search/search_screen.dart';
import 'package:rensi_iptv/screens/series/series_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_connect_screen.dart';
import 'package:rensi_iptv/screens/tv/tv_receiver_home.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/backup/backup_local_store.dart';
import 'package:rensi_iptv/services/epg_refresh_service.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';
import 'package:rensi_iptv/update/update_screen.dart';

import '../services/epg/epg_test_support.dart' show loadTestSqlite;
import '../integration/harness.dart';
import '../integration/seed.dart';
import '../screens/detail/detail_harness.dart'
    show FakeServices, movieInfo, movieItem, movieTmdb, seriesDetail, seriesItem,
        setUpDetail, similarMovies, tearDownDetail;

/// El lienzo real de la TV en dp (dpr 2).
const Size tvDp = Size(960, 540);

typedef ScreenBuilder = Widget Function(Playlist playlist);

/// Las pantallas de TV que se recorren con la cruceta.
final Map<String, ScreenBuilder> walkedScreens = {
  'bienvenida': (_) => const WelcomeScreen(),
  'arranque': (_) => const AppInitializerScreen(),
  'tipo-de-lista': (_) => const PlaylistTypeScreen(),
  'listas': (_) => const PlaylistScreen(),
  'alta-xtream': (_) => const NewXtreamCodePlaylistScreen(),
  'alta-m3u': (_) => const NewM3uPlaylistScreen(),
  'tmdb': (_) => TmdbOnboardingScreen(onDone: () {}),
  'descargas': (_) => const DownloadsScreen(),
  'receptor': (_) => const TvReceiverHome(),
  'inicio': (p) => XtreamCodeHomeScreen(playlist: p),
  'peliculas': (_) =>
      const Scaffold(body: CatalogScreen(kind: CatalogKind.movies)),
  'series': (_) =>
      const Scaffold(body: CatalogScreen(kind: CatalogKind.series)),
  'en-vivo': (p) => XtreamCodeHomeScreen(playlist: p, initialIndex: 3),
  'mi-lista': (p) => XtreamCodeHomeScreen(playlist: p, initialIndex: 4),
  'ajustes': (p) => XtreamCodeHomeScreen(playlist: p, initialIndex: 5),
  for (final c in SettingsCategory.values)
    'ajustes-${c.name}': (_) => SettingsScreen(initial: c),
  'buscar': (_) => Scaffold(body: SearchScreen(onOpen: (_) {})),
  'pelicula': (_) => MovieScreen(contentItem: movieItem()),
  'serie': (_) => SeriesScreen(contentItem: seriesItem()),
  'copia': (_) => const BackupScreen(),
  'restaurar': (_) => const RestoreScreen(),
  'diagnostico': (_) => const DiagnosticsScreen(),
  'modo-seguro': (_) => SafeModeScreen(onContinue: () {}),
  'ayuda': (_) => const HelpScreen(),
  'actualizaciones': (_) => const UpdateScreen(),
  'acerca-de': (_) => const AboutScreen(version: '3.0.0'),
  'desarrollador': (_) => const DeveloperScreen(),
  'guia-fuentes': (_) {
    final repo = EpgRepository(
        path: '${_scratch.path}/epg.db', setup: loadTestSqlite);
    return EpgSourcesScreen(
        repository: repo,
        service: EpgRefreshService(harnessDb,
            repository: repo, playlistById: (_) async => null));
  },
  'mando': (_) => const RemoteSettingsScreen(),
  'mando-guia': (_) => const RemoteGuideScreen(),
  'mando-reproductor': (_) =>
      const RemoteContextScreen(remoteContext: RemoteContext.vodPlayer),
  'trakt': (_) => const TraktConnectScreen(),
  'conectar-movil': (_) => const ConectarMovilScreen(),
};

/// Carpeta de usar y tirar de la pantalla que se está recorriendo.
late Directory _scratch;

/// Lo que pasó al recorrer una pantalla.
class Walk {
  /// Desbordes («RenderFlex … overflowed by …»), sin repetir.
  final Set<String> overflows = {};

  /// Otras excepciones de la interfaz.
  final Set<String> errors = {};

  /// Enfocables por los que se pasó y que un lector de pantalla leería vacíos.
  final Set<String> unlabelled = {};

  /// Cuántos sitios distintos tuvieron el foco.
  final Set<FocusNode> visited = {};
}

/// Abre [name] (o [screen]), recorre lo que haya con la cruceta y anota los desbordes.
Future<Walk> walkScreen(
  WidgetTester tester,
  String name, {
  required Locale locale,
  double textScale = 1,
  int steps = 14,
  ScreenBuilder? screen,
  VoidCallback? onReady,
}) async {
  final walk = Walk();
  final detail = name == 'pelicula' || name == 'serie';
  if (detail) {
    await setUpDetail(
      FakeServices(
        info: movieInfo,
        tmdbResult: movieTmdb,
        similar: similarMovies,
        fetched: seriesDetail({1: 8, 2: 10}),
      ),
      tv: true,
    );
  } else {
    await setUpHarness();
  }
  _scratch = Directory.systemTemp.createTempSync('rensi_a11y');
  LocalBackupStore.instance = LocalBackupStore(
    appDirectories: () async => [_scratch],
    downloadRoots: const [],
    freeSpace: (_) async => 5000000000,
  );
  final previous = FlutterError.onError;
  FlutterError.onError = (d) {
    final text = d.exceptionAsString().split('\n').first;
    if (text.contains('overflowed')) {
      walk.overflows.add('$text ${_where(d)}');
    } else if (d.library != 'image resource service') {
      walk.errors.add(text);
    }
  };
  final semantics = tester.ensureSemantics();
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = tvDp * 2;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  try {
    late Playlist playlist;
    await tester.runAsync(() async {
      await loadFonts();
      playlist = detail
          ? AppState.currentPlaylist!
          : await seedXtreamHome(harnessDb);
      if (detail) return;
      AppState.currentPlaylist = playlist;
      AppState.xtreamCodeRepository = IptvRepository(
        ApiConfig(
            baseUrl: 'http://example.test', username: 'u', password: 'p'),
        playlist.id,
      );
      if (name == 'descargas') await _seedDownloads(playlist.id);
    });
    await pumpScreen(tester, (screen ?? walkedScreens[name]!)(playlist),
        size: null, locale: locale);
    // La base de datos responde en tiempo real, no en el del test.
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
      if (i >= 3 && FocusManager.instance.primaryFocus is! FocusScopeNode) {
        break;
      }
    }
    onReady?.call();
    _visit(tester, walk);
    // Baja hasta el fondo y, de paso, entra en las filas.
    final into = Directionality.of(tester.element(find.byType(Scaffold).first)) ==
            TextDirection.rtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    for (var i = 0; i < steps; i++) {
      await tester.sendKeyEvent(
          i % 4 == 3 ? into : LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 120));
      _visit(tester, walk);
    }
  } finally {
    // Desmontar cancela los temporizadores de cada pantalla.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
    FlutterError.onError = previous;
    semantics.dispose();
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    LocalBackupStore.instance = LocalBackupStore();
    _scratch.deleteSync(recursive: true);
    await (detail ? tearDownDetail() : tearDownHarness());
  }
  return walk;
}

/// «lib/…/archivo.dart:123» del widget que se desborda.
String _where(FlutterErrorDetails d) =>
    RegExp(r'lib/[\w/.-]+\.dart:\d+').firstMatch(d.toString())?[0] ?? '';

void _visit(WidgetTester tester, Walk walk) {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node == null || context == null || node is FocusScopeNode) return;
  if (!walk.visited.add(node)) return;
  // Sin etiqueta propia, el lector dice la de lo que hay dentro.
  final spoken = StringBuffer();
  bool read(SemanticsNode n) {
    final d = n.getSemanticsData();
    spoken.write('${d.label}${d.value}${d.hint}${d.tooltip}'.trim());
    if (spoken.isEmpty) n.visitChildren(read);
    return spoken.isEmpty;
  }

  read(tester.getSemantics(find.byElementPredicate((e) => e == context)));
  if (spoken.isNotEmpty) return;
  final where = <String>[];
  context.visitAncestorElements((e) {
    final w = e.widget;
    if (w.key is ValueKey<String>) where.add('${(w.key! as ValueKey).value}');
    if ('${w.runtimeType}'.startsWith('_') || where.isEmpty) {
      where.add('${w.runtimeType}');
    }
    return where.length < 8;
  });
  walk.unlabelled.add(where.join(' < '));
}

Future<void> _seedDownloads(String playlistId) async {
  const states = ['downloading', 'paused', 'complete', 'failed', 'queued'];
  for (final (i, state) in states.indexed) {
    await harnessDb.into(harnessDb.downloads).insert(
          DownloadsCompanion.insert(
            contentId: 'd$i',
            contentType: 'vod',
            title: 'Una descarga con un título bastante largo $i',
            bytesDownloaded: const Value(900000000),
            totalBytes: const Value(2000000000),
            status: Value(state),
            addedAt: i,
            playlistId: playlistId,
            error: Value(state == 'failed' ? 'http:404' : null),
          ),
        );
  }
}
