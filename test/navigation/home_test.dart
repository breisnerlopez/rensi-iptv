import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home/home_rows.dart'
    show loadEpisodeLabels;
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/continue_watching_all_screen.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/screens/catalog/catalog_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';

import '../integration/seed.dart';
import '../helpers/android_hold.dart';
import 'nav_harness.dart';

CategoryViewModel _cat(int n, {int items = 13}) => CategoryViewModel(
      category: Category(
          categoryId: 'c$n',
          categoryName: 'Categoría $n',
          parentId: 0,
          playlistId: 'p1',
          type: CategoryType.vod),
      contentItems: [
        for (var i = 0; i < items; i++)
          ContentItem('$n-$i', 'Peli $n $i', '', ContentType.vod),
      ],
    );

WatchHistory _watch(int i) => WatchHistory(
      playlistId: 'p1',
      contentType: ContentType.vod,
      streamId: 'h$i',
      title: 'A medias $i',
      watchDuration: const Duration(minutes: 30),
      totalDuration: const Duration(minutes: 64),
      lastWatched: DateTime(2026),
    );

/// El Inicio dentro del armazón, con los datos cambiables desde el test.
class _Host extends StatefulWidget {
  const _Host({this.watching = 6, this.onSeeAll});
  final int watching;
  final void Function(CategoryViewModel)? onSeeAll;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<WatchHistory> watching = [
    for (var i = 0; i < widget.watching; i++) _watch(i),
  ];
  final List<String> log = [];
  void change(VoidCallback f) => setState(f);

  @override
  Widget build(BuildContext context) => HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => s != AppSection.home
            ? const SizedBox()
            : RedesignHome(
                movieCategories: [
                  for (var i = 0; i < 5; i++) _cat(i),
                ],
                seriesCategories: const [],
                continueWatching: watching,
                onOpen: (it) => log.add('open ${it.name}'),
                onPlay: (it) => log.add('play ${it.name}'),
                onResume: (h) => log.add('resume ${h.title}'),
                onRemove: (h) => change(() => watching = [
                      for (final w in watching)
                        if (w.streamId != h.streamId) w,
                    ]),
                onSeeAll: widget.onSeeAll ?? (_) {},
                onSeeAllContinue: () => log.add('all'),
              ),
      );
}

_HostState _host(WidgetTester t) => t.state<_HostState>(find.byType(_Host));

Rect _card(WidgetTester t, String key) => t.getRect(find.byKey(ValueKey(key)));

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(tearDownHarness);

  testWidgets('«Seguir viendo»: fondo de la serie si solo hay carátula',
      (tester) async {
    WatchHistory episode(String id, String image) => WatchHistory(
          playlistId: 'p1',
          contentType: ContentType.series,
          streamId: id,
          seriesId: 's1',
          title: 'Episodio',
          imagePath: image,
          lastWatched: DateTime(2026),
        );
    final labels = await tester.runAsync(() async {
      await harnessDb.into(harnessDb.seriesStreams).insert(
          SeriesStreamsCompanion.insert(
              seriesId: 's1',
              name: 'Serie de muestra',
              playlistId: 'p1',
              cover: const Value('caratula'),
              backdropPath: const Value('["", "fondo"]')));
      for (final id in ['e1', 'e2']) {
        await harnessDb.into(harnessDb.episodes).insert(
            EpisodesCompanion.insert(
                seriesId: 's1',
                playlistId: 'p1',
                episodeId: id,
                episodeNum: 1,
                title: 'Episodio',
                season: 1));
      }
      return loadEpisodeLabels(
          [episode('e1', 'caratula'), episode('e2', 'fotograma')]);
    });
    expect(labels!['e1']!.art, 'fondo');
    expect(labels['e2']!.art, isNull, reason: 'el fotograma ya es apaisado');
  });

  group('Inicio en TV 960×540', () {
    for (final (name, size) in [('TV', tv960), ('móvil', phone390)]) {
      testWidgets('$name: los nombres del proveedor salen limpios',
          (tester) async {
        await pumpAt(
            tester,
            HomeShell(
              playlist: fakePlaylist,
              sections: AppSection.values,
              onSearch: () {},
              onDownloads: () {},
              pageBuilder: (_, s) => s != AppSection.home
                  ? const SizedBox()
                  : RedesignHome(
                      movieCategories: [
                        CategoryViewModel(
                          category: Category(
                              categoryId: 'c',
                              categoryName: '★VOD-EJEMPLOS★',
                              parentId: 0,
                              playlistId: 'p1',
                              type: CategoryType.vod),
                          contentItems: [
                            ContentItem('1', 'La Muestra [60 FPS] (DUAL) (2024)',
                                '', ContentType.vod),
                          ],
                        ),
                      ],
                      seriesCategories: const [],
                      onOpen: (_) {},
                      onPlay: (_) {},
                      onResume: (_) {},
                      onRemove: (_) {},
                    ),
            ),
            size);
        expect(find.text('La Muestra'), findsWidgets);
        expect(find.text('EJEMPLOS'), findsWidgets);
        for (final raw in ['★', 'DUAL)', '[60', '(2024']) {
          expect(find.textContaining(raw), findsNothing, reason: raw);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('«Seguir viendo» entero, el foco en él y asoma el siguiente',
        (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      await shot(tester, 'nav_home_tv.png');
      expect(focusedKey(), 'f:home:continue:h0');
      final first = _card(tester, 'f:home:continue:h0');
      expect(first.left, closeTo(83, 1), reason: 'imagen en x=88 + anillo');
      expect(first.top, greaterThan(190));
      expect(first.bottom, lessThan(420));
      final fourth = _card(tester, 'f:home:continue:h3');
      expect(fourth.right, lessThanOrEqualTo(960 - 27),
          reason: 'cuatro tarjetas completas');
      expect(find.text('Quedan 34 min'), findsWidgets);
      // El carril siguiente se ve lo bastante para saber que está.
      final next = _card(tester, 'f:home:vod:0-0');
      expect(next.top, lessThan(540 - 80));
    });

    testWidgets('caben al menos 6 carátulas enteras por fila', (tester) async {
      await pumpAt(tester, const _Host(watching: 0), tv960);
      expect(focusedKey(), 'f:home:vod:0-0');
      var whole = 0;
      for (var i = 0; i < 12; i++) {
        final f = find.byKey(ValueKey('f:home:vod:0-$i'));
        if (f.evaluate().isNotEmpty && tester.getRect(f).right <= 960 - 27) {
          whole++;
        }
      }
      expect(whole, greaterThanOrEqualTo(6));
      // Antes la primera fila quedaba bajo el pliegue.
      expect(_card(tester, 'f:home:vod:0-0').bottom, lessThan(400));
    });

    testWidgets('cada carril enfocado queda anclado en el mismo sitio',
        (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      final anchor = tester.getRect(find.text('Seguir viendo')).top;
      for (var n = 0; n < 5; n++) {
        await key(tester, kDown);
        expect(focusedKey(), 'f:home:vod:$n-0');
        expect(tester.getRect(find.text('Categoría $n')).top,
            closeTo(anchor, 1),
            reason: 'fila $n');
      }
      await key(tester, kDown);
      expect(focusedKey(), 'f:home:customize');
      await key(tester, kDown);
      expect(focusedKey(), 'f:home:customize', reason: 'no se sale por abajo');
    });

    testWidgets('las filas de abajo no heredan el desplazamiento de otra',
        (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      await key(tester, kRight, times: 6);
      await key(tester, kDown, times: 4);
      await settle(tester);
      final row = int.parse(focusedKey()!.split(':').last.split('-').first);
      expect(_card(tester, 'f:home:vod:${row + 1}-0').left,
          _card(tester, 'f:home:vod:$row-0').left);
    });

    testWidgets('si entra una fila por encima, el carril sigue en su sitio',
        (tester) async {
      await pumpAt(tester, const _Host(watching: 0), tv960);
      await key(tester, kDown, times: 3);
      await settle(tester);
      final card = focusedKey()!;
      final before = _card(tester, card);
      _host(tester).change(() => _host(tester).watching = [_watch(1)]);
      await settle(tester);
      expect(focusedKey(), card);
      expect(_card(tester, card), before);
    });

    testWidgets('recorrer un carril no recorta la tarjeta enfocada',
        (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      for (final row in ['f:home:continue:h', 'f:home:vod:0-']) {
        for (var i = 0; i < 6; i++) {
          final r = _card(tester, '$row$i');
          expect(r.left, greaterThanOrEqualTo(75 - 0.5), reason: '$row$i');
          expect(r.right, lessThanOrEqualTo(960 - 27 + 0.5),
              reason: '$row$i');
          expect(r.bottom, lessThanOrEqualTo(540 - 24), reason: '$row$i');
          if (i < 5) await key(tester, kRight);
        }
        await key(tester, kDown);
      }
    });

    testWidgets('cada carril recuerda su posición', (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      await key(tester, kDown);
      await key(tester, kRight, times: 8);
      expect(focusedKey(), 'f:home:vod:0-8');
      await key(tester, kDown, times: 4);
      expect(focusedKey(), 'f:home:vod:4-0');
      await key(tester, kUp, times: 4);
      expect(focusedKey(), 'f:home:vod:0-8');
    });

    testWidgets('IZQUIERDA en la primera va al raíl aunque otro carril esté '
        'desplazado', (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      await key(tester, kDown);
      await key(tester, kRight, times: 8);
      await key(tester, kUp);
      expect(focusedKey(), 'f:home:continue:h0');
      await key(tester, kLeft);
      expect(focusedKey(), 'f:rail:home');
      await key(tester, kRight);
      expect(focusedKey(), 'f:home:continue:h0');
    });

    testWidgets('«Ver todo» es la última tarjeta del carril', (tester) async {
      CategoryViewModel? seen;
      await pumpAt(
          tester, _Host(watching: 0, onSeeAll: (c) => seen = c), tv960);
      await key(tester, kRight, times: 14);
      expect(focusedLabel(), 'Ver todo');
      await key(tester, kOk);
      expect(seen?.category.categoryId, 'c0');
    });

    testWidgets('OK reanuda; OK mantenido ofrece retirar y el foco no se '
        'pierde', (tester) async {
      await pumpAt(tester, const _Host(watching: 1), tv960);
      await key(tester, kOk);
      expect(_host(tester).log, ['resume A medias 0']);
      await tester.sendKeyDownEvent(kOk);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyUpEvent(kOk);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitar del historial'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Eliminar'));
      await tester.pumpAndSettle();
      expect(find.text('Seguir viendo'), findsNothing);
      expect(focusedKey(), 'f:home:vod:0-0');
      expect(_host(tester).log, hasLength(1));
    });

    testWidgets('OK mantenido en Seguir viendo: el menú se queda',
        (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      await holdAndroidKey(
          tester, kOk, const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();
      expect(focusedKey(), 'f:menu:0');
      expect(_host(tester).watching, hasLength(6));
      expect(_host(tester).log, isEmpty);
    });

    testWidgets('que llegue «Seguir viendo» no reconstruye los carriles ni '
        'mueve lo que se mira', (tester) async {
      await pumpAt(tester, const _Host(watching: 0), tv960);
      await key(tester, kDown);
      await key(tester, kRight, times: 2);
      final element =
          tester.element(find.byKey(const ValueKey('f:home:vod:1-2')));
      final where = _card(tester, 'f:home:vod:1-2');
      _host(tester).change(() => _host(tester).watching = [_watch(0)]);
      await tester.pumpAndSettle();
      expect(focusedKey(), 'f:home:vod:1-2');
      expect(_card(tester, 'f:home:vod:1-2'), where);
      expect(
          identical(element,
              tester.element(find.byKey(const ValueKey('f:home:vod:1-2')))),
          isTrue,
          reason: 'recrear la tarjeta es el parpadeo en negro');
    });

    testWidgets('si nadie ha tocado el mando, el foco inicial pasa a él',
        (tester) async {
      await pumpAt(tester, const _Host(watching: 0), tv960);
      expect(focusedKey(), 'f:home:vod:0-0');
      _host(tester).change(() => _host(tester).watching = [_watch(0)]);
      await tester.pumpAndSettle();
      expect(focusedKey(), 'f:home:continue:h0');
    });

    testWidgets('volver de una ficha: mismas tarjetas, mismo foco',
        (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      await key(tester, kDown, times: 2);
      await key(tester, kRight, times: 3);
      final element =
          tester.element(find.byKey(const ValueKey('f:home:vod:1-3')));
      final host = _host(tester);
      Navigator.of(tester.element(find.byType(HomeShell))).push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      host.change(() => host.watching = [_watch(9), ...host.watching]);
      await androidBack(tester);
      await tester.pumpAndSettle();
      expect(focusedKey(), 'f:home:vod:1-3');
      expect(
          identical(element,
              tester.element(find.byKey(const ValueKey('f:home:vod:1-3')))),
          isTrue);
    });

    testWidgets('la franja de contexto sigue al foco', (tester) async {
      await pumpAt(tester, const _Host(), tv960);
      final strip = find.byKey(const ValueKey('home_context'));
      Finder inStrip(String s) =>
          find.descendant(of: strip, matching: find.text(s));
      expect(inStrip('A medias 0'), findsOneWidget);
      await key(tester, kRight, times: 2);
      await tester.pump(const Duration(milliseconds: 400));
      expect(inStrip('A medias 2'), findsOneWidget);
    });
  });

  testWidgets('teléfono 390×844: «Seguir viendo» entero sin desplazar',
      (tester) async {
    await setUpHarness(tv: false);
    AppState.currentPlaylist = fakePlaylist;
    await pumpAt(tester, const _Host(), phone390);
    await shot(tester, 'nav_home_phone.png');
    expect(tester.takeException(), isNull);
    final hero = tester.getRect(find.byKey(const ValueKey('home_hero')));
    expect(hero.height, lessThanOrEqualTo(844 * 0.4));
    expect(find.text('Reanudar'), findsOneWidget);
    expect(tester.getRect(find.text('A medias 1')).bottom, lessThan(844 - 56));
    await tester.tap(find.text('Reanudar'));
    expect(_host(tester).log, ['resume A medias 0']);
  });

  for (final size in [tv960, phone390]) {
    testWidgets('«Seguir viendo · Ver todo» cabe y se recorre a $size',
        (tester) async {
      await setUpHarness(tv: size == tv960);
      AppState.currentPlaylist = fakePlaylist;
      final resumed = <String>[], removed = <String>[];
      await pumpAt(
          tester,
          ContinueWatchingAllScreen(
            listenable: ValueNotifier(0),
            itemsBuilder: () => [for (var i = 0; i < 12; i++) _watch(i)],
            onResume: (h) => resumed.add(h.streamId),
            onRemove: (h) => removed.add(h.streamId),
          ),
          size);
      expect(tester.takeException(), isNull);
      await shot(tester, 'nav_continue_all_${size.width.toInt()}.png');
      if (size != tv960) return;
      expect(focusedKey(), 'f:continue_all:h0');
      expect(tester.getRect(find.text('Seguir viendo')).top,
          greaterThanOrEqualTo(24));
      await key(tester, kDown);
      expect(focusedKey(), 'f:continue_all:h4');
      await key(tester, kOk);
      expect(resumed, ['h4']);
      // OK mantenido: quitarlo, tras confirmar; no lo reproduce.
      await tester.sendKeyDownEvent(kOk);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.sendKeyUpEvent(kOk);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitar del historial'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(resumed, ['h4']);
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();
      expect(removed, ['h4']);
    });
  }

  group('pantallas reales', () {
    testWidgets('Xtream: el raíl abre Películas, Series y TV en vivo',
        (tester) async {
      late Playlist p;
      await tester.runAsync(() async => p = await seedXtreamHome(harnessDb));
      await pumpAt(tester, XtreamCodeHomeScreen(playlist: p), tv960);
      await settle(tester);
      await shot(tester, 'nav_xtream_home.png');
      await key(tester, kLeft);
      await shot(tester, 'nav_rail_open.png');
      await key(tester, kDown);
      await key(tester, kOk);
      await settle(tester);
      expect(
          tester.widget<CatalogScreen>(find.byType(CatalogScreen)).kind,
          CatalogKind.movies);
      expect(focusedKey(), isNot(startsWith('f:rail')));
      await shot(tester, 'nav_movies.png');
      // El catálogo real encadena con el armazón: rejilla → categorías → raíl.
      await androidBack(tester);
      expect(focusedKey(), isNot(startsWith('f:rail')));
      await androidBack(tester);
      expect(focusedKey(), 'f:rail:movies');
      await key(tester, kRight);
      expect(focusedKey(), isNot(startsWith('f:rail')));
      shell(tester).goTo(AppSection.series);
      await settle(tester);
      expect(
          tester.widget<CatalogScreen>(find.byType(CatalogScreen)).kind,
          CatalogKind.series);
      for (final s in [AppSection.live, AppSection.myList, AppSection.settings]) {
        shell(tester).goTo(s);
        await settle(tester);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: s.name);
        expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()),
            reason: '${s.name}: el foco se queda en el aire');
        await shot(tester, 'nav_${s.name}.png');
      }
    });

    testWidgets('M3U: solo las secciones que la lista tiene', (tester) async {
      final p = Playlist(
          id: 'm1',
          name: 'Mi M3U',
          type: PlaylistType.m3u,
          createdAt: DateTime(2026));
      await tester.runAsync(() async {
        await harnessDb.insertPlaylist(p);
        await harnessDb.insertM3uItems([
          for (var i = 0; i < 20; i++)
            M3uItem(
                id: 'i$i',
                playlistId: 'm1',
                url: 'http://x/$i',
                contentType: ContentType.liveStream,
                groupTitle: 'g',
                name: 'Canal $i',
                categoryId: 'c'),
        ]);
      });
      await pumpAt(tester, M3UHomeScreen(playlist: p), tv960);
      await settle(tester);
      expect(find.byKey(const ValueKey('f:rail:movies')), findsNothing);
      expect(find.byKey(const ValueKey('f:rail:series')), findsNothing);
      shell(tester).goTo(AppSection.live);
      await settle(tester);
      expect(find.byType(LiveRedesign), findsOneWidget);
      expect(find.text('Canal 3'), findsOneWidget);
    });
  });
}
