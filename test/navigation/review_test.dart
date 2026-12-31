import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

import '../integration/seed.dart';
import 'nav_harness.dart';

Future<void> _seed(AppDatabase db) async {
  await db.insertPlaylist(fakePlaylist);
  AppState.currentPlaylist = fakePlaylist;
  Category cat(String id, String name) => Category(
      categoryId: id, categoryName: name, parentId: 0, playlistId: 'p1',
      type: CategoryType.live);
  await db.insertCategories([cat('a', 'Aaa'), cat('b', 'Bbb')]);
  await db.insertLiveStreams([
    for (final c in ['a', 'b'])
      for (var i = 0; i < 40; i++)
        LiveStream(streamId: '$c$i', name: 'Canal $c$i', streamIcon: '',
            categoryId: c, epgChannelId: '', playlistId: 'p1'),
  ]);
}

WatchHistory _h(String id, int day, [ContentType t = ContentType.liveStream]) => WatchHistory(
    playlistId: 'p1', contentType: t, streamId: id, title: 'T $id',
    watchDuration: const Duration(minutes: 5), totalDuration: const Duration(minutes: 50),
    lastWatched: DateTime(2026, 7, day));

Future<void> _pumpLive(WidgetTester t, List<String> played) async {
  await pumpAt(t, HomeShell(
      playlist: fakePlaylist, sections: AppSection.values,
      initialSection: AppSection.live, onSearch: () {}, onDownloads: () {},
      pageBuilder: (_, s) => s == AppSection.live
          ? LiveRedesign(playlist: fakePlaylist, onPlay: (it) => played.add(it.id))
          : const SizedBox()), tv960);
  await settle(t);
}

class _Home extends StatefulWidget {
  const _Home({this.playerOnTop = false});

  /// Reanudar abre una pantalla encima, como el reproductor de verdad.
  final bool playerOnTop;
  @override
  State<_Home> createState() => _HomeS();
}

class _HomeS extends State<_Home> {
  List<WatchHistory> w = [
    for (var i = 0; i < 6; i++) _h('$i', 20 - i, ContentType.vod),
  ];
  final log = <String>[];

  void toFront(String id) => setState(() => w = [
        w.firstWhere((x) => x.streamId == id),
        ...w.where((x) => x.streamId != id),
      ]);

  void drop(String id) =>
      setState(() => w = [...w.where((x) => x.streamId != id)]);

  @override
  Widget build(BuildContext c) => HomeShell(
      playlist: fakePlaylist,
      sections: AppSection.values,
      onSearch: () {},
      onDownloads: () {},
      pageBuilder: (context, s) => s != AppSection.home
          ? const SizedBox()
          : RedesignHome(
              movieCategories: const [],
              seriesCategories: const [],
              continueWatching: w,
              onOpen: (_) {},
              onPlay: (_) {},
              onResume: (h) {
                log.add(h.streamId);
                if (widget.playerOnTop) {
                  Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(
                          body: Focus(autofocus: true, child: Text('PLAYER')))));
                }
              },
              onRemove: (_) {}));
}

/// Una página que termina de cargar después y mete cosas por encima de lo que
/// ya tenía el foco: es lo que hacía Ajustes.
class _LateSection extends StatefulWidget {
  const _LateSection({required this.pushesDown, this.keyed = true});
  final bool pushesDown;

  /// Sin claves, al meter filas por encima Flutter rehace las demás y el foco
  /// se pierde con ellas.
  final bool keyed;
  @override
  State<_LateSection> createState() => _LateSectionState();
}

class _LateSectionState extends State<_LateSection> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 200),
        () => mounted ? setState(() => _loaded = true) : null);
  }

  Widget _b(String id) => SizedBox(
      key: widget.keyed ? ValueKey('box:$id') : null,
      height: 60,
      child: TextButton(
          key: ValueKey('f:late:$id'), onPressed: () {}, child: Text(id)));

  @override
  Widget build(BuildContext context) => Material(
        child: SingleChildScrollView(
          child: Column(children: [
            if (_loaded)
              for (var i = 0; i < 14; i++) _b('top$i'),
            if (widget.pushesDown || _loaded)
              for (var i = 0; i < 14; i++) _b('row$i'),
          ]),
        ),
      );
}

Widget _shellWith(Widget Function(AppSection) page) => HomeShell(
      playlist: fakePlaylist,
      sections: AppSection.values,
      onSearch: () {},
      onDownloads: () {},
      pageBuilder: (_, s) => page(s),
    );

void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  setUp(() async {
    await setUpHarness();
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(tearDownHarness);

  testWidgets('H2: ABAJO y DERECHA en menos de 150 ms entran en el grupo nuevo',
      (t) async {
    await t.runAsync(() => _seed(harnessDb));
    final played = <String>[];
    await _pumpLive(t, played);
    await key(t, kLeft);
    expect(focusedKey(), 'f:live:group:all');
    await t.sendKeyEvent(kDown);
    await t.pump(const Duration(milliseconds: 60));
    await t.sendKeyEvent(kRight);
    // Por partes: el foco entra en los canales ANTES de que venzan los 150 ms.
    await t.pump(const Duration(milliseconds: 60));
    await t.pump(const Duration(milliseconds: 200));
    await settle(t);
    expect(focusedKey(), 'f:live:channel:0');
    await key(t, kDown);
    await key(t, kOk);
    expect(played, ['a1'], reason: 'el foco vive y es del grupo «Aaa»');
  });

  testWidgets('H3: Recientes: al volver, foco y ficha son del mismo canal',
      (t) async {
    await t.runAsync(() async {
      await _seed(harnessDb);
      for (var i = 0; i < 6; i++) {
        await WatchHistoryService().saveWatchHistory(_h('a$i', 10 - i));
      }
    });
    final played = <String>[];
    await _pumpLive(t, played);
    await key(t, kLeft);
    await key(t, kUp);
    await key(t, kRight);
    await settle(t);
    await key(t, kDown, times: 3);
    await key(t, kOk);
    await t.runAsync(
        () => WatchHistoryService().saveWatchHistory(_h('a3', 28)));
    EventBus().emit('history_changed', null);
    await settle(t);
    await t.pump(const Duration(milliseconds: 300));
    expect(focusedKey(), 'f:live:channel:a3');
    expect(
        t.widget<Text>(find.byKey(const ValueKey('live_detail_name'))).data,
        'Canal a3');
    await key(t, kOk);
    expect(played, ['a3', 'a3']);
    await key(t, kDown);
    await key(t, kOk);
    expect(played.last, 'a0', reason: 'a3 ya es el primero');
  });

  testWidgets('H1: el foco sigue a la tarjeta al reordenarse', (t) async {
    await pumpAt(t, const _Home(), tv960);
    await key(t, kRight, times: 3);
    await key(t, kOk);
    t.state<_HomeS>(find.byType(_Home)).toFront('3');
    await t.pumpAndSettle();
    expect(focusedKey(), 'f:home:continue:3');
    await key(t, kOk);
    expect(t.state<_HomeS>(find.byType(_Home)).log, ['3', '3']);
  });

  for (final gone in [false, true]) {
    testWidgets(
        'H1: con el reproductor encima, la lista cambia y al volver el foco '
        '${gone ? 'pasa a la vecina' : 'está en la misma'}', (t) async {
      await pumpAt(t, const _Home(playerOnTop: true), tv960);
      await key(t, kRight, times: 5);
      await key(t, kOk);
      await t.pumpAndSettle();
      expect(find.text('PLAYER'), findsOneWidget);
      final s = t.state<_HomeS>(find.byType(_Home, skipOffstage: false));
      gone ? s.drop('5') : s.toFront('5');
      await t.pumpAndSettle();
      expect(focusedKey(), isNull, reason: 'no se le quita al reproductor');
      Navigator.of(t.element(find.text('PLAYER'))).pop();
      await t.pumpAndSettle();
      expect(focusedKey(), 'f:home:continue:${gone ? 4 : 5}');
      expectFocusVisible(t, 'Seguir viendo');
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('home_context')),
              matching: find.text('T ${gone ? 4 : 5}')),
          findsOneWidget,
          reason: 'la franja habla de lo enfocado');
    });
  }

  testWidgets('ATRÁS con el teclado abierto en Ajustes no toca el raíl',
      (t) async {
    final exits = recordExits(t);
    await pumpAt(
        t,
        HomeShell(
            playlist: fakePlaylist,
            sections: AppSection.values,
            initialSection: AppSection.settings,
            onSearch: () {},
            onDownloads: () {},
            pageBuilder: (_, s) => s != AppSection.settings
                ? const SizedBox()
                : const Scaffold(
                    body: Column(children: [
                      TvFieldTraversal(child: TextField(autofocus: true)),
                    ]))),
        tv960);
    await settle(t);
    await key(t, kOk);
    t.view.viewInsets = const FakeViewPadding(bottom: 400);
    await t.pump(const Duration(milliseconds: 100));
    expect(t.testTextInput.isVisible, isTrue);
    // El sistema cierra el teclado y además reenvía ATRÁS.
    t.view.viewInsets = FakeViewPadding.zero;
    await t.pump();
    await androidBack(t);
    expect(focusedKey(), isNull);
    expect(shell(t).exitArmed, isFalse);
    await t.pump(const Duration(milliseconds: 600));
    await androidBack(t);
    expect(focusedKey(), 'f:rail:settings');
    expect(exits, isEmpty);
  });

  group('H4: contrato armazón ↔ sección', () {
    for (final pushes in [false, true]) {
      testWidgets(
          pushes
              ? 'página que mete contenido por encima de lo enfocado'
              : 'página que carga después y no tenía nada', (t) async {
        await pumpAt(
            t,
            _shellWith((s) => s == AppSection.settings
                ? _LateSection(pushesDown: pushes)
                : const SizedBox()),
            tv960);
        await expectSectionContract(t, AppSection.settings,
            first: 'f:late:top0');
      });
    }

    testWidgets('si el usuario ya se movió, no se le quita el foco',
        (t) async {
      await pumpAt(
          t,
          _shellWith((s) => s == AppSection.settings
              ? const _LateSection(pushesDown: true)
              : const SizedBox()),
          tv960);
      shell(t).goTo(AppSection.settings);
      await t.pump();
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      await t.sendKeyEvent(kDown);
      await t.pump(const Duration(milliseconds: 20));
      await t.sendKeyEvent(kDown);
      final chosen = focusedKey();
      expect(chosen, startsWith('f:late:row'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 600));
      expect(focusedKey(), chosen);
    });

    testWidgets('si la sección quita lo que tenía el foco, se rescata',
        (t) async {
      await pumpAt(
          t,
          _shellWith((s) => s == AppSection.settings
              ? const _LateSection(pushesDown: true, keyed: false)
              : const SizedBox()),
          tv960);
      shell(t).goTo(AppSection.settings);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      await t.sendKeyEvent(kDown);
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 600));
      expect(focusedKey(), startsWith('f:late:'));
      expectFocusVisible(t, 'Ajustes');
    });

    testWidgets('todas las secciones reales', (t) async {
      late Playlist p;
      await t.runAsync(() async => p = await seedXtreamHome(harnessDb));
      await pumpAt(t, XtreamCodeHomeScreen(playlist: p), tv960);
      await settle(t);
      for (final s in [
        AppSection.settings,
        AppSection.movies,
        AppSection.series,
        AppSection.live,
        AppSection.myList,
        AppSection.home,
      ]) {
        await expectSectionContract(t, s);
      }
    });
  });
}
