import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/recordings_screen.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/epg/epg_preview.dart';
import 'package:rensi_iptv/screens/live_stream/live_stream_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/live/live_handover.dart';
import 'package:rensi_iptv/services/live/live_recents.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/live/live_channel_source.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

import '../navigation/nav_harness.dart';
import 'live_support.dart';

/// Tarda en cerrar, como un descodificador de verdad.
class _FakePreview implements EpgPreviewPlayer {
  _FakePreview(this.log);
  final List<String> log;
  final ValueNotifier<bool> _on = ValueNotifier(false);
  @override
  ValueListenable<bool> get visible => _on;
  @override
  Widget build(BuildContext context) => const SizedBox();
  @override
  Future<void> open(String url) async {
    log.add('abre ${url.split('/').last}');
    _on.value = true;
  }

  @override
  Future<void> close() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    log.add('cierra');
  }
}

/// Reproductor cuya conexión tarda en cerrarse más que su pantalla.
class _SlowPlayer extends StatefulWidget {
  const _SlowPlayer(this.log, this.closing);
  final List<String> log;
  final Duration closing;
  @override
  State<_SlowPlayer> createState() => _SlowPlayerState();
}

class _SlowPlayerState extends State<_SlowPlayer> {
  @override
  void initState() {
    super.initState();
    PlayerState.isPlayerActive = true;
  }

  @override
  void dispose() {
    PlayerState.isPlayerActive = false;
    final log = widget.log;
    PlayerState.released =
        Future<void>.delayed(widget.closing, () => log.add('cierra'));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  setUpAll(loadFonts);
  setUp(() {
    resetNavigation();
    ParentalService.instance.relock();
    LiveRedesign.lastChannelWanted = false;
  });
  tearDown(tearDownHarness);

  Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
        await harnessDb.insertPlaylist(fakePlaylist);
        AppState.currentPlaylist = fakePlaylist;
        await seedXtream(harnessDb);
      });

  Future<List<String>> pumpLive(WidgetTester tester, Size size,
      {EpgService? epg, AppSection first = AppSection.live}) async {
    final played = <String>[];
    await pumpAt(
      tester,
      HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        initialSection: first,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => s == AppSection.live
            ? LiveRedesign(
                playlist: fakePlaylist,
                epgService: epg,
                onPlay: (it) => played.add(it.name),
              )
            : RensiButton(label: 'Otra', onPressed: () {}),
      ),
      size,
    );
    await settle(tester);
    return played;
  }

  Finder rowOf(String name) => find.text(name);

  group('TV', () {
    setUp(() => setUpHarness());

    testWidgets('MENÚ en un canal: abre, ATRÁS lo cierra y el foco vuelve',
        (tester) async {
      await seed(tester);
      final played = await pumpLive(tester, tv960);
      expect(focusedKey(), 'f:live:channel:0');
      await key(tester, LogicalKeyboardKey.contextMenu);
      await settle(tester);
      expect(find.text('Ocultar canal'), findsOneWidget);
      expectFocusVisible(tester, 'menú de canal');
      await shot(tester, 'vivo_menu_canal.png');
      await androidBack(tester);
      await settle(tester);
      expect(find.text('Ocultar canal'), findsNothing);
      expect(focusedKey(), 'f:live:channel:0');
      expect(played, isEmpty);
    });

    testWidgets('grupos: sin adornos del proveedor y el nombre largo corre al '
        'enfocarlo', (tester) async {
      await tester.runAsync(() async {
        await harnessDb.insertPlaylist(fakePlaylist);
        AppState.currentPlaylist = fakePlaylist;
        await seedXtream(harnessDb);
        await harnessDb.customStatement(
            "UPDATE categories SET category_name = "
            "'⭐GRUPO DE EJEMPLO CON UN NOMBRE LARGUÍSIMO⭐' "
            "WHERE type = 'live'");
      });
      await pumpLive(tester, tv960);
      const clean = 'GRUPO DE EJEMPLO CON UN NOMBRE LARGUÍSIMO';
      final group = find.widgetWithText(RensiMarquee, clean).first;
      expect(tester.widget<RensiMarquee>(group).active, isFalse);
      expect(find.textContaining('⭐'), findsNothing);
      await key(tester, kLeft);
      for (var i = 0; i < 9; i++) {
        if (tester.widget<RensiMarquee>(group).active) break;
        await key(tester, kDown);
      }
      expect(tester.widget<RensiMarquee>(group).active, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('dos grupos que se quedarían iguales enseñan su nombre original',
        (tester) async {
      await tester.runAsync(() async {
        await harnessDb.insertPlaylist(fakePlaylist);
        AppState.currentPlaylist = fakePlaylist;
        await seedXtream(harnessDb);
        for (final (old, name) in [
          ('Noticias', '⭐MUESTRA⭐'),
          ('Deportes', 'MUESTRA'),
        ]) {
          await harnessDb.customStatement(
              "UPDATE categories SET category_name = '$name' "
              "WHERE category_name = '$old'");
        }
      });
      await pumpLive(tester, tv960);
      expect(find.widgetWithText(RensiMarquee, '⭐MUESTRA⭐'), findsWidgets);
      expect(find.widgetWithText(RensiMarquee, 'MUESTRA'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ocultar desde el menú y recuperarlo en «Ocultos»',
        (tester) async {
      await seed(tester);
      await pumpLive(tester, tv960);
      expect(rowOf('Zeta'), findsWidgets);
      await key(tester, LogicalKeyboardKey.contextMenu);
      await settle(tester);
      await key(tester, kDown, times: 12); // la última entrada
      await key(tester, kOk);
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(rowOf('Zeta'), findsNothing);
      expectFocusVisible(tester, 'tras ocultar');

      // Botón «Opciones» → Ocultos.
      await key(tester, kLeft);
      await key(tester, kUp, times: 6);
      expect(focusedKey(), 'f:live:filter');
      await key(tester, kRight);
      expect(focusedKey(), 'f:live:options');
      await key(tester, kOk);
      await settle(tester);
      for (var i = 0; i < 10; i++) {
        final c = FocusManager.instance.primaryFocus!.context!;
        if (find
            .descendant(
                of: find.byElementPredicate((e) => e == c),
                matching: find.text('Ocultos'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
        await key(tester, kDown);
      }
      await shot(tester, 'vivo_menu_opciones.png');
      await key(tester, kOk);
      await settle(tester);
      expect(focusedKey(), 'f:hidden:0');
      expect(rowOf('Zeta'), findsOneWidget);
      await shot(tester, 'vivo_ocultos.png');
      await key(tester, kOk);
      await settle(tester);
      expect(focusedKey(), 'f:hidden:empty');
      await androidBack(tester);
      await settle(tester);
      expect(focusedKey(), 'f:live:options');
      expect((await LiveRules.load('p1')).hidden, isEmpty);
      // Al subir se pasó por «Favoritos»: se vuelve a «Todos».
      await key(tester, kDown, times: 2);
      await settle(tester);
      expect(rowOf('Zeta'), findsWidgets);
    });

    testWidgets('un canal con candado no enseña qué emite ni lo pregunta',
        (tester) async {
      await seed(tester);
      await tester.runAsync(() => LiveRules.setLocked('p1', ['n1'], true));
      final asked = <String>[];
      final epg = EpgService((id) async {
        asked.add(id);
        final now = DateTime.now();
        return [
          EpgEntry(
              id: id,
              channelId: id,
              title: 'Programa $id',
              description: '',
              start: now.subtract(const Duration(minutes: 5)),
              end: now.add(const Duration(minutes: 30))),
        ];
      });
      await pumpLive(tester, tv960, epg: epg);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(asked, isNot(contains('n1')));
      expect(asked, contains('n2'));
      expect(find.text('Programa n1'), findsNothing);
      await shot(tester, 'vivo_candado.png');
      await key(tester, kDown);
      await key(tester, kUp);
      await tester.pump(const Duration(seconds: 1));
      expect(asked, isNot(contains('n1')));
    });

    testWidgets('«Desde el principio» solo con archivo; todo se alcanza y ATRÁS '
        'vuelve al canal', (tester) async {
      await seed(tester);
      final now = DateTime.now();
      final epg = EpgService((id) async => [
            EpgEntry(
                id: id,
                channelId: id,
                title: 'Programa $id',
                description: '',
                start: now.subtract(const Duration(minutes: 5)),
                end: now.add(const Duration(minutes: 30))),
          ]);
      await pumpLive(tester, tv960, epg: epg);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await key(tester, kRight);
      expect(focusedKey(), 'f:live:watch');
      await key(tester, kDown);
      expect(focusedKey(), 'f:live:start_over');
      final seen = <String?>{};
      await key(tester, kDown);
      seen.add(focusedKey());
      await key(tester, kRight);
      seen.add(focusedKey());
      await key(tester, kDown);
      for (var i = 0; i < 4; i++) {
        seen.add(focusedKey());
        await key(tester, kRight);
      }
      seen.add(focusedKey());
      expect(seen, containsAll(['f:live:favorite', 'f:live:guide', 'f:live:more']));
      await shot(tester, 'vivo_ficha.png');
      await androidBack(tester);
      expect(focusedKey(), 'f:live:channel:0');
      await key(tester, kDown);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('f:live:start_over')), findsNothing,
          reason: 'Ábaco no tiene archivo');
    });

    testWidgets('tecla «Live TV»: En vivo, en el último canal, sin abrirlo',
        (tester) async {
      await seed(tester);
      await tester.runAsync(() async {
        final source = LiveChannelSource(fakePlaylist);
        final sport = await source.page(await groupOf(source, 'c:p1d'), 0);
        await LiveRecents.add('p1', sport[4]);
      });
      final played = await pumpLive(tester, tv960, first: AppSection.home);
      await tester.sendKeyEvent(LogicalKeyboardKey.tv,
          physicalKey: PhysicalKeyboardKey.f1);
      await tester.pump(const Duration(milliseconds: 300));
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(shell(tester).current, AppSection.live);
      expect(focusedKey(), 'f:live:channel:d4');
      expect(
          tester
              .state<LiveRedesignState>(find.byType(LiveRedesign))
              .pager!
              .group
              .id,
          'recents');
      expect(find.text('Deporte 4'), findsWidgets);
      expect(played, isEmpty);
    });

    testWidgets('vista previa: apagada de fábrica; encendida, solo al parar y '
        'cerrada del todo antes de abrir el canal', (tester) async {
      await seed(tester);
      expect(await UserPreferences.getEpgPreview(), isFalse);
      await UserPreferences.setEpgPreview(true);
      final log = <String>[];
      await pumpAt(
          tester,
          LiveRedesign(
            playlist: fakePlaylist,
            onPlay: (it) => log.add('ve ${it.name}'),
            previewPlayer: () => _FakePreview(log),
          ),
          tv960);
      await settle(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(log, ['abre n1']);
      log.clear();
      await key(tester, kDown, times: 3);
      expect(log, ['cierra'], reason: 'recorrer no abre nada');
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(log, ['cierra', 'abre d0']);
      log.clear();
      await key(tester, kOk);
      expect(log, isEmpty, reason: 'aún se está cerrando');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(log, ['cierra', 've Deporte 0']);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('bloquear crea el PIN si no hay, y cierra al momento',
        (tester) async {
      await seed(tester);
      final played = await pumpLive(tester, tv960);
      await key(tester, LogicalKeyboardKey.contextMenu);
      await settle(tester);
      await key(tester, kDown, times: 12);
      await key(tester, kUp); // «Bloquear con PIN», encima de «Ocultar canal»
      await key(tester, kOk);
      await settle(tester);
      expectFocusVisible(tester, 'PIN nuevo');
      await shot(tester, 'vivo_pin_nuevo.png');
      await androidBack(tester);
      await settle(tester);
      expect((await LiveRules.load('p1')).locked, isEmpty,
          reason: 'cancelar el PIN no bloquea');
      expect(focusedKey(), 'f:live:channel:0');
      expect(played, isEmpty);
    });

    testWidgets('con el mando: Opciones › Grabaciones abre la lista; ATRÁS '
        'vuelve a TV en vivo con el foco donde estaba', (tester) async {
      DvrService.relayOffered = true;
      final dir = Directory.systemTemp.createTempSync('grab_vivo_tv');
      File('${dir.path}/Canal_Uno-20270101-210000.ts')
          .writeAsBytesSync(List.filled(4096, 0));
      DvrService.instance.internalDirectory = () async => dir;
      addTearDown(() {
        DvrService.relayOffered = null;
        DvrService.instance.internalDirectory = null;
        dir.deleteSync(recursive: true);
      });
      await seed(tester);
      await pumpLive(tester, tv960);
      await key(tester, kLeft);
      await key(tester, kUp, times: 6);
      await key(tester, kRight);
      expect(focusedKey(), 'f:live:options');
      await key(tester, kOk);
      await settle(tester);
      bool on(String text) {
        final c = FocusManager.instance.primaryFocus!.context!;
        return find
            .descendant(
                of: find.byElementPredicate((e) => e == c),
                matching: find.text(text))
            .evaluate()
            .isNotEmpty;
      }

      for (var i = 0; i < 10 && !on('Grabaciones'); i++) {
        await key(tester, kDown);
      }
      expect(on('Grabaciones'), isTrue);
      await key(tester, kOk);
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.byType(RecordingsScreen), findsOneWidget);
      expect(on('Canal Uno'), isTrue, reason: 'el foco en la primera');
      expectFocusVisible(tester, 'en Grabaciones');
      await androidBack(tester);
      await settle(tester);
      expect(find.byType(RecordingsScreen), findsNothing);
      expect(focusedKey(), 'f:live:options');
      expect(tester.takeException(), isNull);
    });
  });

  group('teléfono', () {
    setUp(() => setUpHarness(tv: false));
    testWidgets('toque largo abre el menú; «Opciones» está a la vista',
        (tester) async {
      await seed(tester);
      final played = await pumpLive(tester, phone390);
      await tester.longPress(rowOf('Zeta').first);
      await tester.pumpAndSettle();
      expect(find.text('Bloquear con PIN').evaluate().isNotEmpty ||
          find.text('Ocultar canal').evaluate().isNotEmpty, isTrue);
      await shot(tester, 'vivo_telefono_menu.png');
      await androidBack(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('live_options')));
      await tester.pumpAndSettle();
      expect(find.text('Ocultos'), findsOneWidget);
      expect(find.text('Grabaciones'), findsNothing,
          reason: 'aquí no hay con qué grabar');
      expect(tester.takeException(), isNull);
      expect(played, isEmpty);
    });

    testWidgets('«Opciones» lleva a «Grabaciones» cuando la app graba',
        (tester) async {
      DvrService.relayOffered = true;
      final dir = Directory.systemTemp.createTempSync('grab_vivo');
      DvrService.instance.internalDirectory = () async => dir;
      addTearDown(() {
        DvrService.relayOffered = null;
        DvrService.instance.internalDirectory = null;
        dir.deleteSync(recursive: true);
      });
      await seed(tester);
      await pumpLive(tester, phone390);
      await tester.tap(find.byKey(const ValueKey('live_options')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grabaciones'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.byType(RecordingsScreen), findsOneWidget);
      expect(find.textContaining('Aún no hay grabaciones'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('pantalla del canal', () {
    setUp(() => setUpHarness());
    testWidgets('llega una página: solo se rehacen las filas que la esperaban',
        (tester) async {
      await tester.runAsync(() async {
        await harnessDb.insertPlaylist(fakePlaylist);
        AppState.currentPlaylist = fakePlaylist;
        await harnessDb.insertCategories([liveCategory('p1', 'x', 'X')]);
        await harnessDb.insertLiveStreams([
          for (var i = 0; i < 1000; i++) channel('$i', 'Canal $i', 'x'),
        ]);
      });
      await pumpLive(tester, tv960);
      final state = tester.state<LiveRedesignState>(find.byType(LiveRedesign));
      final pager = state.pager!;
      final before = pager.loadedItems;
      final rebuilt = <String>[];
      debugOnRebuildDirtyWidget =
          (e, _) => rebuilt.add('${e.widget.runtimeType}');
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      pager.warm(80); // cerca del borde: trae la siguiente
      for (var i = 0; i < 20 && pager.loadedItems == before; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pump();
      debugOnRebuildDirtyWidget = null;
      expect(pager.loadedItems, greaterThan(before));
      expect(rebuilt, isEmpty, reason: 'nadie la esperaba en pantalla');
      expect(tester.takeException(), isNull);
    });

    testWidgets('el mismo id en dos listas son dos canales', (tester) async {
      final q = xtreamList('p2', 'Otra');
      await seed(tester);
      late ContentItem own, other;
      await tester.runAsync(() async {
        await harnessDb.insertPlaylist(q);
        await seedXtream(harnessDb, playlistId: 'p2');
        Future<ContentItem> zeta(Playlist p) async {
          final source = LiveChannelSource(p);
          return (await source.page(await source.search('zeta'), 0)).single;
        }

        own = await zeta(fakePlaylist);
        other = await zeta(q);
      });
      expect(own.id, other.id);
      LiveZapQueue.openingFromChannels([(fakePlaylist, 'n1'), (q, 'n1')]);
      await pumpAt(
          tester,
          LiveStreamScreen(content: own, player: (_, __) => const SizedBox()),
          tv960);
      for (var i = 0; i < 20 && LiveZapQueue.current == null; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(LiveZapQueue.current!.items, hasLength(2));
      await tester.pump(const Duration(seconds: 5));
      EventBus().emit('player_content_item', other);
      await tester.pump();
      expect(AppState.currentPlaylist!.id, 'p2',
          reason: 'historial y guía, de la suya');
      await tester.pump(const Duration(seconds: 11));
      expect(await LiveRecents.read('p2'), ['n1']);
      expect(await LiveRecents.read('p1'), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('en incógnito no se apunta nada; al quitarlo, sí',
        (tester) async {
      await seed(tester);
      late List<ContentItem> sport;
      await tester.runAsync(() async {
        final source = LiveChannelSource(fakePlaylist);
        sport = await source.page(await groupOf(source, 'c:p1d'), 0);
      });
      PlayerState.incognito.value = true;
      addTearDown(() => PlayerState.incognito.value = false);
      await pumpAt(
          tester,
          LiveStreamScreen(
              content: sport[0], player: (_, __) => const SizedBox()),
          tv960);
      await tester.pump(const Duration(milliseconds: 200));
      expect(PlayerLinks.channelNumber!(sport[0]), 100,
          reason: 'el rótulo toma el número de la lista');
      await tester.pump(const Duration(seconds: 12));
      expect(await LiveRecents.read('p1'), isNull);
      expect(await LiveRecents.last(), isNull);
      PlayerState.incognito.value = false;
      EventBus().emit('player_content_item', sport[1]);
      await tester.pump(const Duration(seconds: 12));
      expect(await LiveRecents.read('p1'), ['d1']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('cambiar de reproductor espera a que el anterior cierre',
        (tester) async {
      final log = <String>[];
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
          MaterialApp(navigatorKey: key, home: const Text('inicio')));
      Future<bool> replace() => replacePlayer(
          key.currentState!, () async => log.add('abre'),
          isPlayer: (w) => w is _SlowPlayer);
      Future<void> play(Duration closing) async {
        key.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => _SlowPlayer(log, closing)));
        await tester.pumpAndSettle();
      }

      await play(const Duration(seconds: 3));
      bool? opened;
      unawaited(replace().then((v) => opened = v));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(PlayerState.isPlayerActive, isFalse, reason: 'ya no está');
      expect(PlayerState.replacing, isTrue,
          reason: 'la vista previa no se cuela');
      expect(log, isEmpty, reason: 'pero su conexión sigue abierta');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(log, ['cierra', 'abre']);
      expect(PlayerState.replacing, isFalse);
      expect(opened, isTrue);

      // Atascado: no se abre una segunda conexión.
      log.clear();
      opened = null;
      await play(const Duration(minutes: 1));
      unawaited(replace().then((v) => opened = v));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(opened, isFalse);
      expect(log, isEmpty);
      await tester.pump(const Duration(minutes: 1));
      PlayerState.released = Future.value();
    });

    testWidgets('Recientes solo tras 10 s seguidos, y la cola se amplía',
        (tester) async {
      await seed(tester);
      late List<ContentItem> sport;
      await tester.runAsync(() async {
        final source = LiveChannelSource(fakePlaylist);
        sport = await source.page(await groupOf(source, 'c:p1d'), 0);
      });
      List<ContentItem>? queue;
      await pumpAt(
          tester,
          LiveStreamScreen(
              content: sport[0],
              player: (_, q) {
                queue = q;
                return const SizedBox();
              }),
          tv960);
      await tester.pump(const Duration(milliseconds: 200));
      expect(queue, hasLength(30));
      await tester.pump(const Duration(seconds: 5));
      EventBus().emit('player_content_item', sport[1]);
      await tester.pump(const Duration(seconds: 8));
      EventBus().emit('player_content_item', sport[2]);
      await tester.pump(const Duration(seconds: 9));
      expect(await LiveRecents.read('p1') ?? const [], isEmpty,
          reason: 'pasar de largo no cuenta');
      await tester.pump(const Duration(seconds: 2));
      expect(await LiveRecents.read('p1'), ['d2']);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
