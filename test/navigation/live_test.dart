import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';

import 'nav_harness.dart';

const _big = 2900; // en «Gigante»; con «Deportes» suman 3.000

Future<void> _seed(AppDatabase db) async {
  await db.insertPlaylist(fakePlaylist);
  AppState.currentPlaylist = fakePlaylist;
  Category cat(String id, String name) => Category(
      categoryId: id,
      categoryName: name,
      parentId: 0,
      playlistId: 'p1',
      type: CategoryType.live);
  await db.insertCategories([cat('big', 'Gigante'), cat('sport', 'Deportes')]);
  LiveStream ch(String id, String name, String c) => LiveStream(
      streamId: id,
      name: name,
      streamIcon: '',
      categoryId: c,
      epgChannelId: '',
      playlistId: 'p1');
  await db.insertLiveStreams([
    for (var i = 0; i < _big; i++) ch('b$i', 'Canal $i', 'big'),
    for (var i = 0; i < 100; i++) ch('s$i', 'Fútbol Ñandú $i', 'sport'),
  ]);
}

LiveRedesignState _live(WidgetTester t) =>
    t.state<LiveRedesignState>(find.byType(LiveRedesign));

int _rows(WidgetTester t) => find
    .byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('f:live:channel:'))
    .evaluate()
    .length;

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  tearDown(tearDownHarness);

  Future<List<String>> pumpLive(WidgetTester tester, Size size,
      {EpgService? epg}) async {
    final played = <String>[];
    await pumpAt(
      tester,
      HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        initialSection: AppSection.live,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => s == AppSection.live
            ? LiveRedesign(
                playlist: fakePlaylist,
                epgService: epg,
                onPlay: (it) => played.add(it.name),
              )
            : const SizedBox(),
      ),
      size,
    );
    await settle(tester);
    return played;
  }

  /// De los canales al grupo [id], con el mando.
  Future<void> toGroup(WidgetTester tester, String id) async {
    await key(tester, kLeft);
    for (var i = 0; i < 6 && focusedKey() != 'f:live:group:$id'; i++) {
      await key(tester, kDown);
    }
    expect(focusedKey(), 'f:live:group:$id');
    await key(tester, kRight);
    await settle(tester);
  }

  group('TV', () {
    setUp(() => setUpHarness());

    testWidgets('3.000 canales: sin tope, por páginas y sin construirlos todos',
        (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      final played = await pumpLive(tester, tv960);
      expect(focusedKey(), 'f:live:channel:0');
      expect(_live(tester).pager!.length, 3000);
      expect(_rows(tester), lessThan(40));
      await shot(tester, 'nav_live_tv.png');

      await toGroup(tester, 'c:big');
      expect(_live(tester).pager!.length, _big,
          reason: 'antes se cortaba en 13 por categoría');
      // Más allá del canal 13 y hasta el último, a pantallas.
      await key(tester, kDown, times: 14);
      expect(focusedKey(), 'f:live:channel:14');
      for (var i = 0; i < 500 && focusedKey() != 'f:live:channel:2899'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await settle(tester);
      expect(focusedKey(), 'f:live:channel:2899');
      expect(_rows(tester), lessThan(40));
      expect(_live(tester).pager!.loadedItems, lessThanOrEqualTo(800));
      await key(tester, kDown);
      expect(focusedKey(), 'f:live:channel:2899', reason: 'no da la vuelta');
      await key(tester, kOk);
      await tester.pump(const Duration(milliseconds: 100));
      expect(played, ['Canal 2899']);
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('mantener ABAJO acelera sin perder el foco', (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      await pumpLive(tester, tv960);
      await tester.sendKeyDownEvent(kDown);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 90));
        await tester.sendKeyRepeatEvent(kDown);
        expect(focusedKey(), startsWith('f:live:channel:'));
      }
      await tester.sendKeyUpEvent(kDown);
      await settle(tester);
      expect(int.parse(focusedKey()!.split(':').last), greaterThan(100));
    });

    testWidgets('enfocar no reproduce; cada grupo recuerda su canal; ATRÁS '
        'vuelve canal → grupo → raíl', (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      final played = await pumpLive(tester, tv960);
      await toGroup(tester, 'c:sport');
      await key(tester, kDown, times: 3);
      await toGroup(tester, 'c:big').catchError((_) {});
      // «Gigante» está encima de «Deportes»: se sube.
      if (focusedKey()!.startsWith('f:live:group')) {
        await key(tester, kUp);
        await key(tester, kRight);
      }
      expect(_live(tester).pager!.length, _big);
      await key(tester, kLeft);
      await key(tester, kDown);
      await key(tester, kRight);
      expect(focusedKey(), 'f:live:channel:3', reason: 'Deportes recuerda');
      expect(played, isEmpty);

      await androidBack(tester);
      expect(focusedKey(), 'f:live:group:c:sport');
      await androidBack(tester);
      expect(focusedKey(), 'f:rail:live');
      await key(tester, kRight);
      expect(focusedKey(), 'f:live:group:c:sport');
    });

    testWidgets('el filtro busca en todos los canales, sin tildes',
        (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      final played = await pumpLive(tester, tv960);
      await key(tester, kLeft);
      await key(tester, kUp, times: 6);
      expect(focusedKey(), 'f:live:filter');
      await key(tester, kOk);
      for (final letter in ['N', 'A', 'N']) {
        await tester.tap(find.text(letter));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      expect(_live(tester).pager!.length, 100);
      await shot(tester, 'nav_live_filter.png');
      // La N es la 4.ª de su fila: DERECHA dos veces sale del teclado.
      for (var i = 0;
          i < 6 && !focusedKeyIsChannel();
          i++) {
        await key(tester, kRight);
      }
      await key(tester, kOk);
      await tester.pump(const Duration(milliseconds: 100));
      expect(played, ['Fútbol Ñandú 0']);
      await androidBack(tester); // al teclado
      await androidBack(tester); // cierra el filtro
      expect(focusedKey(), 'f:live:filter');
      expect(_live(tester).pager!.group.kind, LiveGroupKind.all,
          reason: 'pasar por Favoritos de camino al filtro no lo elige');
    });

    testWidgets('subir al filtro y bajar no cambia de grupo; la tecla GUÍA abre '
        'en el canal enfocado', (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      final asked = <String?>[];
      final before = GuideBridge.open;
      GuideBridge.open = (_, {channel}) async => asked.add(channel?.name);
      addTearDown(() => GuideBridge.open = before);
      await pumpLive(tester, tv960);
      await key(tester, kDown, times: 5);
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.guide,
          physicalKey: PhysicalKeyboardKey.select);
      expect(asked, ['Canal 5']);

      await key(tester, kLeft);
      for (var i = 0; i < 6 && focusedKey() != 'f:live:filter'; i++) {
        await key(tester, kUp);
        await tester.pump(LiveRedesign.groupDelay * 2);
      }
      await settle(tester);
      expect(focusedKey(), 'f:live:filter');
      expect(_live(tester).pager!.group.kind, LiveGroupKind.all);
      await key(tester, kDown);
      expect(focusedKey(), 'f:live:group:all');
    });

    testWidgets('sin canales: icono, explicación y botón', (tester) async {
      await tester.runAsync(() async {
        await harnessDb.insertPlaylist(fakePlaylist);
        AppState.currentPlaylist = fakePlaylist;
      });
      await pumpLive(tester, tv960);
      expect(find.byType(RensiStateView), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('favoritos y recientes son grupos; el menú añade',
        (tester) async {
      await tester.runAsync(() async {
        await _seed(harnessDb);
        await WatchHistoryService().saveWatchHistory(WatchHistory(
          playlistId: 'p1',
          contentType: ContentType.liveStream,
          streamId: 's7',
          title: 'x',
          lastWatched: DateTime(2026, 7, 1),
        ));
      });
      final played = await pumpLive(tester, tv960);
      expect(find.byKey(const ValueKey('f:live:group:recents')),
          findsOneWidget);
      await key(tester, kDown, times: 2);
      await tester.sendKeyDownEvent(kOk);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyUpEvent(kOk);
      await settle(tester);
      expect(played, isEmpty, reason: 'OK mantenido no reproduce');
      // Abre el menú del canal: «Ver» y, debajo, «Añadir a favoritos».
      expect(find.text('Añadir a favoritos'), findsWidgets);
      await key(tester, kDown);
      await key(tester, kOk);
      await settle(tester);
      expect(focusedKey(), 'f:live:channel:2', reason: 'vuelve a su fila');
      await key(tester, kLeft);
      await key(tester, kUp, times: 2);
      expect(focusedKey(), 'f:live:group:favorites');
      await settle(tester);
      expect(_live(tester).pager!.length, 1);
      await key(tester, kRight);
      await key(tester, kOk);
      await tester.pump(const Duration(milliseconds: 100));
      expect(played, ['Canal 2']);
    });

    testWidgets('ocultas fuera; bloqueadas no asoman en «Todos» y piden PIN',
        (tester) async {
      await tearDownHarness();
      await setUpHarness(prefs: {
        'hidden_categories': ['sport'],
        'locked_categories': ['big'],
      });
      await tester.runAsync(() => _seed(harnessDb));
      late List<LiveGroup> groups;
      await tester.runAsync(() async =>
          groups = await LiveChannelSource(fakePlaylist).groups());
      expect(groups.map((g) => g.id), isNot(contains('c:sport')));
      expect(groups.firstWhere((g) => g.id == 'c:big').locked, isTrue);
      expect(groups.firstWhere((g) => g.id == 'all').count, 0);
    });

    testWidgets('la programación se pide solo para lo que se mira, de 4 en 4',
        (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      var running = 0, peak = 0;
      final asked = <String>{};
      final now = DateTime.now();
      final epg = EpgService((id) async {
        asked.add(id);
        running++;
        peak = running > peak ? running : peak;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        running--;
        return [
          EpgEntry(
            id: id,
            channelId: id,
            title: 'Programa de $id',
            description: 'Sinopsis',
            start: now.subtract(const Duration(minutes: 30)),
            end: now.add(const Duration(minutes: 30)),
          ),
        ];
      });
      await pumpLive(tester, tv960, epg: epg);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Programa de b0'), findsNWidgets(2),
          reason: 'en la fila y en la ficha del canal');
      expect(find.text('Sinopsis'), findsOneWidget);
      expect(peak, lessThanOrEqualTo(4));
      // Caben 9 filas y media: las construidas por adelantado no piden nada.
      expect(asked.length, inInclusiveRange(9, 11), reason: '$asked');
      await shot(tester, 'nav_live_epg.png');
      final before = asked.length;
      // Pasar de largo deprisa no pide nada.
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(asked.length, before);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('la tercera columna: DERECHA entra, IZQUIERDA vuelve',
        (tester) async {
      await tester.runAsync(() => _seed(harnessDb));
      final played = await pumpLive(tester, tv960);
      await key(tester, kDown);
      await key(tester, kRight);
      expect(focusedKey(), 'f:live:watch');
      await key(tester, kDown);
      expect(focusedKey(), 'f:live:favorite');
      await key(tester, kUp);
      await key(tester, kOk);
      expect(played, ['Canal 1']);
      await key(tester, kLeft);
      expect(focusedKey(), 'f:live:channel:1');
    });
  });

  testWidgets('M3U: los mismos grupos y sin tope', (tester) async {
    await setUpHarness();
    final p = Playlist(
        id: 'm1', name: 'M', type: PlaylistType.m3u, createdAt: DateTime(2026));
    AppState.currentPlaylist = p;
    late List<LiveGroup> groups;
    late List<String> names;
    await tester.runAsync(() async {
      await harnessDb.insertPlaylist(p);
      await harnessDb.insertCategories([
        Category(
            categoryId: 'c',
            categoryName: 'C',
            parentId: 0,
            playlistId: 'm1',
            type: CategoryType.live),
      ]);
      await harnessDb.insertM3uItems([
        for (var i = 0; i < 250; i++)
          M3uItem(
              id: 'i$i',
              playlistId: 'm1',
              url: 'http://x/$i',
              contentType: ContentType.liveStream,
              name: 'Canal $i',
              categoryId: 'c'),
      ]);
      final source = LiveChannelSource(p);
      groups = await source.groups();
      names = [
        for (final it in await source
            .page(groups.firstWhere((g) => g.id == 'c:c'), 200))
          it.name,
      ];
    });
    expect(groups.firstWhere((g) => g.id == 'all').count, 250);
    expect(names, [for (var i = 200; i < 250; i++) 'Canal $i']);
  });

  testWidgets('teléfono: grupos en chips, filtro y estrella', (tester) async {
    await setUpHarness(tv: false);
    await tester.runAsync(() => _seed(harnessDb));
    final played = await pumpLive(tester, phone390);
    expect(tester.takeException(), isNull);
    await shot(tester, 'nav_live_phone.png');
    // Con muchas categorías se elige en la lista, no arrastrando chips.
    await tester.tap(find.byTooltip('Categorías'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deportes'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(_live(tester).pager!.length, 100);
    await tester.tap(find.text('Fútbol Ñandú 1'));
    expect(played, ['Fútbol Ñandú 1']);
    await tester.tap(find.byTooltip('Añadir a favoritos').first);
    await settle(tester);
    expect(find.byTooltip('Quitar de favoritos'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('live_filter_field')), 'canal 289');
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    // 289, 1289, 2289 y del 2890 al 2899.
    expect(_live(tester).pager!.length, 13);
  });
}

bool focusedKeyIsChannel() =>
    focusedKey()?.startsWith('f:live:channel:') ?? false;
