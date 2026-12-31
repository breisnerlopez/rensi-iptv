import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/redesign/continue_watching_all_screen.dart';
import 'package:rensi_iptv/redesign/list_redesign.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/category_detail_screen.dart';
import 'package:rensi_iptv/screens/downloads_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/movies/movie_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/tv/tv_receiver_home.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../integration/harness.dart';
import '../integration/seed.dart';

/// Todas las pantallas anteriores al sistema de diseño, en el lienzo REAL de la
/// TV (960×540 dp): sin desbordes y sin texto por debajo del suelo de lectura.
const _tv = Size(960, 540);

final _shots = Platform.environment['DIS_SHOTS'];

Set<String> _tooSmall(WidgetTester tester) {
  final small = <String>{};
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    if (!p.hasSize || p.size.isEmpty) continue;
    p.text.visitChildren((span) {
      if (span is! TextSpan || (span.text ?? '').trim().isEmpty) return true;
      final s = span.style;
      if (s?.fontSize == null || s!.fontFamily == 'MaterialIcons') return true;
      final size = p.textScaler.scale(s.fontSize!);
      if (size < 12) small.add('«${span.text}» ${size.toStringAsFixed(1)}');
      return true;
    });
  }
  return small;
}

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    RensiDisplay.instance.debugSet();
    await tearDownHarness();
  });

  WatchHistory watched(int i) => WatchHistory(
        playlistId: 'test-playlist-1',
        contentType: i.isEven ? ContentType.vod : ContentType.series,
        streamId: 'h$i',
        title: 'Una obra con un título bastante largo número $i',
        lastWatched: DateTime(2026, 1, 1),
        watchDuration: Duration(minutes: 10 * i),
        totalDuration: const Duration(minutes: 100),
      );

  ContentItem item(ContentType type) => ContentItem(
      'x1', 'La última función de verano y otras historias', '', type);

  final screens = <String, Widget Function(Playlist)>{
    'bienvenida': (_) => const AppInitializerScreen(),
    'tipo-de-lista': (_) => const PlaylistTypeScreen(),
    'listas': (_) => const PlaylistScreen(),
    'alta-xtream': (_) => const NewXtreamCodePlaylistScreen(),
    'alta-m3u': (_) => const NewM3uPlaylistScreen(),
    'tmdb': (_) => TmdbOnboardingScreen(onDone: () {}),
    'descargas': (_) => const DownloadsScreen(),
    'continuar': (_) => ContinueWatchingAllScreen(
          listenable: ValueNotifier(0),
          itemsBuilder: () => [for (var i = 0; i < 9; i++) watched(i)],
          onResume: (_) {},
        ),
    'mi-lista': (_) => Scaffold(body: ListRedesign(onOpen: (_) async {})),
    'buscar': (_) => Scaffold(body: SearchRedesign(onOpen: (_) {})),
    'categoria': (_) => CategoryDetailScreen(
          category: CategoryViewModel(
            category: Category(
                categoryId: 'vod_1',
                categoryName: 'Acción y aventuras',
                parentId: 0,
                playlistId: 'test-playlist-1',
                type: CategoryType.vod),
            contentItems: [
              for (var i = 0; i < 12; i++)
                ContentItem('c$i', 'Obra número $i', '', ContentType.vod),
            ],
          ),
        ),
    'receptor': (_) => const TvReceiverHome(),
    'inicio': (p) => XtreamCodeHomeScreen(playlist: p),
    'pelicula': (_) => MovieScreen(contentItem: item(ContentType.vod)),
  };

  for (final MapEntry(key: name, value: build) in screens.entries) {
    for (final (scale, locale) in [(1.0, 'es'), (1.3, 'de')]) {
      testWidgets('TV · $name · ×$scale · $locale', (tester) async {
        RensiDisplay.instance.debugSet(tvTextScale: scale);
        late Playlist p;
        await tester.runAsync(() async {
          p = name == 'bienvenida'
              ? Playlist(
                  id: 'x',
                  name: 'x',
                  type: PlaylistType.xtream,
                  createdAt: DateTime(2026))
              : await seedXtreamHome(harnessDb);
        });
        if (name != 'bienvenida') AppState.currentPlaylist = p;
        await pumpScreen(tester, build(p), size: _tv, locale: Locale(locale));
        final error = tester.takeException();
        if (_shots != null) {
          await shot(tester, 'dis/$name-$locale.png');
        }
        final small = _tooSmall(tester);
        // Desmontar cancela los temporizadores de cada pantalla.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        expect(error, isNull);
        expect(small, isEmpty);
      }, timeout: const Timeout(Duration(seconds: 60)));
    }
  }
}
