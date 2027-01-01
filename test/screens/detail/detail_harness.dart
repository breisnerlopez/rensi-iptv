import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import '../../integration/harness.dart';

export '../../integration/harness.dart';

const tvDp = Size(960, 540);
const phoneDp = Size(390, 844);
const tabletDp = Size(800, 1280);

const longText =
    'Una familia del faro recibe cada noche la señal de un barco '
    'que naufragó hace cuarenta años. Cuando la hija mayor decide salir a '
    'buscarlo, el pueblo entero empieza a recordar cosas que nunca pasaron, y '
    'el mar devuelve a la orilla objetos de personas que todavía viven. Entre '
    'la culpa y la obstinación, la familia tendrá que decidir qué precio está '
    'dispuesta a pagar por saber la verdad sobre aquella tormenta, y quién '
    'encendió de verdad la lámpara la noche en que nadie debía estar allí.';

/// Exterior simulado: nada sale a la red y todo lo abierto queda anotado.
class FakeServices extends DetailServices {
  FakeServices({
    this.info,
    this.tmdbResult,
    this.cached,
    this.fetched,
    this.similar = const [],
  });

  Map<String, dynamic>? info;
  TmdbDetailResult? tmdbResult;
  SeriesDetail? cached, fetched;
  List<ContentItem> similar;
  List<ContentItem> versions = const [];
  List<TmdbSearchResult> matches = const [];

  /// Coincidencia guardada a mano, por id de contenido.
  final Map<String, int> manual = {};
  final List<int?> tmdbIds = [];

  /// Con qué nombre se ha preguntado a TMDb.
  final List<String> tmdbTitles = [];
  final List<ContentItem> downloaded = [];

  /// Ids que el proveedor ya no tiene.
  final Set<String> missing = {};
  int goneChecks = 0;
  final List<int> persisted = [];
  Map<String, String> categories = const {};
  final beats = StreamController<PlaybackBeat>.broadcast(sync: true);

  /// Mientras no se complete, `fetchSeries`/`vodInfo` siguen cargando.
  Future<void>? gate;

  /// Lo mismo, para TMDb.
  Future<void>? tmdbGate;
  bool failHistory = false;
  int fetches = 0;

  final Map<String, WatchHistory> rows = {};
  final List<String> trailers = [];

  /// Vídeos que YouTube ya no tiene.
  final Set<String> goneTrailers = {};
  final List<String> trailerSearches = [];
  bool youtube = true;
  final List<({ContentItem item, List<ContentItem> queue, Duration? start})>
  played = [];

  @override
  Future<Map<String, dynamic>?> vodInfo(ContentItem item) async {
    if (gate != null) await gate;
    return info;
  }

  @override
  Future<void> persistMovieTmdbId(ContentItem item, int tmdbId) async =>
      persisted.add(tmdbId);
  @override
  Future<String?> m3uSeriesCategory(String seriesId) async =>
      categories[seriesId];
  @override
  Future<List<ContentItem>> similarMovies(
    ContentItem item, {
    String? genre,
    int limit = 20,
  }) async => similar;
  @override
  Future<List<ContentItem>> similarSeries(
    ContentItem item, {
    String? categoryId,
    String? genre,
    int limit = 20,
  }) async => similar;
  @override
  Future<String?> categoryName(String? id, CategoryType type) async => null;
  @override
  Future<SeriesDetail?> cachedSeries(ContentItem item) async => cached;
  @override
  Future<SeriesDetail?> fetchSeries(
    ContentItem item, {
    bool force = false,
  }) async {
    fetches++;
    if (gate != null) await gate;
    return fetched;
  }

  @override
  Future<TmdbDetailResult?> tmdb({
    required String title,
    required TmdbMediaType type,
    required Locale locale,
    int? year,
    int? tmdbId,
  }) async {
    tmdbIds.add(tmdbId);
    tmdbTitles.add(title);
    if (tmdbGate != null) await tmdbGate;
    return tmdbResult;
  }

  @override
  Future<List<ContentItem>> otherVersions(ContentItem item) async => versions;
  @override
  Future<int?> manualMatch(ContentItem item) async => manual[item.id];
  @override
  Future<void> setManualMatch(ContentItem item, int? tmdbId) async {
    tmdbId == null ? manual.remove(item.id) : manual[item.id] = tmdbId;
  }

  @override
  Future<bool> get tmdbConfigured async => true;
  @override
  Future<List<TmdbSearchResult>> searchMatches(
    String query,
    TmdbMediaType type,
    Locale locale,
  ) async => [
    for (final m in matches)
      if (m.title.toLowerCase().contains(query.toLowerCase())) m,
  ];
  @override
  Stream<PlaybackBeat> playback() => beats.stream;
  @override
  Future<bool> isGone(ContentItem item) async {
    goneChecks++;
    return missing.contains(item.id);
  }

  @override
  Future<int?> downloadAll(
    BuildContext context,
    List<ContentItem> items,
  ) async {
    downloaded.addAll(items);
    return items.length;
  }

  @override
  Future<List<TmdbEpisodeInfo>> tmdbSeason(
    int tmdbId,
    int season,
    Locale locale,
  ) async => const [];

  final changes = <HistoryChange>[];
  final inTrakt = <bool>[];

  @override
  Future<WatchHistory?> history(String streamId) async => rows[streamId];
  @override
  Future<List<WatchHistory>> seriesHistory() async => rows.values.toList();
  @override
  Future<void> applyHistory({
    List<WatchHistory> save = const [],
    List<String> delete = const [],
    HistoryChange change = HistoryChange.other,
    bool inTrakt = false,
  }) async {
    changes.add(change);
    this.inTrakt.add(inTrakt);
    if (failHistory) throw StateError('disco lleno');
    for (final h in save) {
      rows[h.streamId] = h;
    }
    delete.forEach(rows.remove);
    EventBus().emit('history_changed', null);
  }

  @override
  Future<bool> trailerGone(String key) async => goneTrailers.contains(key);
  @override
  Future<bool> openTrailer(String key, {required bool tv}) async {
    trailers.add(key);
    return youtube;
  }

  @override
  Future<bool> searchTrailer(String query, {required bool tv}) async {
    trailerSearches.add(query);
    return youtube;
  }

  @override
  bool get externalPlayerSupported => true;

  @override
  Widget buildPlayer(
    ContentItem item,
    List<ContentItem> queue, {
    Duration? start,
  }) {
    played.add((item: item, queue: queue, start: start));
    return const Center(child: Text('REPRODUCTOR'));
  }
}

late FakeServices services;

Future<void> setUpDetail(FakeServices s, {required bool tv}) async {
  await setUpHarness(tv: tv);
  AppState.currentPlaylist = Playlist(
    id: 'lista',
    name: 'Prueba',
    type: PlaylistType.xtream,
    url: 'http://example.test',
    username: 'u',
    password: 'p',
    createdAt: DateTime(2026),
  );
  services = s;
  DetailServices.debugOverride(s);
}

Future<void> tearDownDetail() async {
  RensiToast.hide();
  DetailServices.debugOverride(null);
  await tearDownHarness();
}

/// Abre [screen] como la abre la app: empujada sobre otra pantalla.
Future<void> openDetail(
  WidgetTester tester,
  Widget screen, {
  Size dp = tvDp,
  double textScale = 1,
  Locale? locale,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = dp * 2;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.runAsync(loadFonts);
  await pumpScreen(
    tester,
    Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          autofocus: true,
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => screen)),
          child: const Text('ORIGEN'),
        ),
      ),
    ),
    size: null,
    locale: locale ?? const Locale('es'),
  );
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => screen));
  await calm(tester);
}

/// Deja pasar las animaciones sin esperar a las que no acaban (esqueletos).
Future<void> calm(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> key(
  WidgetTester tester,
  LogicalKeyboardKey k, {
  int times = 1,
}) async {
  for (var i = 0; i < times; i++) {
    await tester.sendKeyEvent(k);
    await tester.pump(const Duration(milliseconds: 120));
  }
  await calm(tester);
}

const arriba = LogicalKeyboardKey.arrowUp;
const abajo = LogicalKeyboardKey.arrowDown;
const izquierda = LogicalKeyboardKey.arrowLeft;
const derecha = LogicalKeyboardKey.arrowRight;
const okKey = LogicalKeyboardKey.select;
const menuKey = LogicalKeyboardKey.contextMenu;

Future<void> atras(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await calm(tester);
}

/// Clave `f:…` del elemento con el foco.
String? focusKey() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  String? found;
  bool look(Element e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('f:')) {
      found = k.value;
      return false;
    }
    return true;
  }

  if (look(ctx as Element)) ctx.visitAncestorElements(look);
  return found;
}

Rect focusRect() {
  final box =
      FocusManager.instance.primaryFocus!.context!.findRenderObject()!
          as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// El elemento enfocado se ve entero dentro de la pantalla.
void expectFocusVisible([Size dp = tvDp]) {
  final r = focusRect();
  expect(
    r.left >= 0 && r.top >= 0 && r.right <= dp.width && r.bottom <= dp.height,
    isTrue,
    reason: '${focusKey()} fuera de pantalla: $r',
  );
}

// ---------------------------------------------------------------------------
// Datos
// ---------------------------------------------------------------------------

ContentItem movieItem({
  String id = 'm1',
  String name = 'ES| El faro 4K (2021)',
}) => ContentItem(
  id,
  name,
  '',
  ContentType.vod,
  containerExtension: 'mkv',
  vodStream: VodStream(
    streamId: id,
    name: name,
    streamIcon: '',
    categoryId: 'c1',
    rating: '7.4',
    rating5based: 3.7,
    containerExtension: 'mkv',
    playlistId: 'lista',
    createdAt: DateTime(2026, 1, 5),
  ),
);

final movieInfo = <String, dynamic>{
  'info': {
    'plot': longText,
    'genre': 'Drama, Misterio',
    'director': 'Ana Ruiz',
    'cast': 'Luz Vega, Tomás Gil',
    'duration_secs': 7500,
    'releasedate': '2021-05-01',
    'youtube_trailer': 'abcdefghijk',
    'video': {'codec_name': 'hevc', 'width': 3840, 'height': 2160},
    'audio': {'codec_name': 'eac3', 'channels': 6},
  },
};

const movieTmdb = TmdbDetailResult(
  id: 7,
  mediaType: TmdbMediaType.movie,
  title: 'El faro',
  voteAverage: 7.4,
  cast: [
    TmdbCredit(id: 1, name: 'Luz Vega', character: 'Marina'),
    TmdbCredit(id: 2, name: 'Tomás Gil', character: 'El farero'),
    TmdbCredit(id: 3, name: 'Nora Paz', character: 'La alcaldesa de la isla'),
  ],
);

final similarMovies = [
  for (final (i, n) in const [
    'Marea baja',
    'La última señal',
    'Isla de sal',
    'Noche en el puerto',
    'El ahogado',
    'Costa norte',
    'Bruma',
    'Los náufragos',
    'Tormenta',
  ].indexed)
    movieItem(id: 's$i', name: n),
];

EpisodeView episode(
  int season,
  int number, {
  String? title,
  String? plot,
  Duration? duration,
}) => EpisodeView(
  id: 's${season}e$number',
  historyKey: 's${season}e$number',
  season: season,
  number: number,
  title: title ?? 'Capítulo de prueba $number',
  plot: plot ?? 'La familia vuelve al faro y descubre una carta.',
  duration: duration ?? const Duration(minutes: 47),
  airDate: DateTime(2023, 3, number.clamp(1, 28)),
  content: ContentItem(
    's${season}e$number',
    'Episodio $number',
    '',
    ContentType.series,
    containerExtension: 'mkv',
    season: season,
    seriesId: 'serie1',
  ),
);

SeriesDetail seriesDetail(
  Map<int, int> seasons, {
  String name = 'La costa',
  String? plot = longText,
}) => SeriesDetail(
  id: 'serie1',
  name: name,
  plot: plot,
  genre: 'Drama',
  releaseDate: '2022',
  rating: 8.1,
  trailerKey: 'abcdefghijk',
  seasons: buildSeasons([
    for (final s in seasons.entries)
      for (var n = 1; n <= s.value; n++) episode(s.key, n),
  ]),
);

ContentItem seriesItem() =>
    ContentItem('serie1', 'La costa', '', ContentType.series);

WatchHistory seen(String id, int minutes, int total, {DateTime? at}) =>
    WatchHistory(
      playlistId: 'lista',
      contentType: id.startsWith('s') ? ContentType.series : ContentType.vod,
      streamId: id,
      seriesId: id.startsWith('s') ? 'serie1' : null,
      title: id,
      watchDuration: Duration(minutes: minutes),
      totalDuration: Duration(minutes: total),
      lastWatched: at ?? DateTime(2026, 5, 1),
    );
