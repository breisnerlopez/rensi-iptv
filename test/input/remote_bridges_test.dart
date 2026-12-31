// El mapa del mando sobre los controles de TV, el armazón de navegación y la
// copia de seguridad reales.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/player_remote_actions.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../navigation/nav_harness.dart' show fakePlaylist;
import '../services/backup/backup_env.dart';
import '../widgets/player/controls/fake_controls_delegate.dart';
import 'support.dart';

void main() {
  final store = RemoteBindingsStore.instance;
  const short = KeyPress.short;

  setUp(() async {
    await setUpRemote();
    RemoteKeyInterceptor.instance.install();
    addTearDown(RemoteKeyInterceptor.instance.uninstall);
  });

  group('reproductor', () {
    late TvPlayerController c;
    late FakeControlsDelegate d;

    Future<void> open(WidgetTester tester, {bool live = false}) async {
      tester.useTv();
      d = live ? FakeControlsDelegate.live() : FakeControlsDelegate.series();
      c = TvPlayerController(
          delegate: d, clock: () => tester.binding.clock.now());
      final detach = PlayerRemoteActions.attach(c);
      await tester.pumpWidget(remoteApp(Scaffold(
        body: RemoteContextScope(
          remoteContext:
              live ? RemoteContext.livePlayer : RemoteContext.vodPlayer,
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, e) => c.handleKey(e),
            child: TvPlayerControls(controller: c),
          ),
        ),
      )));
      await tester.pump();
      addTearDown(() => expect(RemoteContextInfo.playerControlsOpen, isNull));
      addTearDown(detach);
    }

    Future<void> close(WidgetTester tester) async {
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('las teclas sin cambiar siguen siendo de la capa de TV',
        (tester) async {
      await open(tester);
      await tester.tapKey(RemoteKeys.up);
      expect(c.layer, TvPlayerLayer.transport);
      await tester.tapKey(RemoteKeys.back);
      expect(c.layer, TvPlayerLayer.none);
      await tester.tapKey(RemoteKeys.guide);
      expect(c.panelKind, TvPanelKind.audio);
      await close(tester);
    });

    for (final (action, kind) in [
      (RensiAction.audioPicker, TvPanelKind.audio),
      (RensiAction.subtitlePicker, TvPanelKind.subtitles),
      (RensiAction.streamInfo, TvPanelKind.info),
      (RensiAction.statistics, TvPanelKind.info),
      (RensiAction.episodeList, TvPanelKind.episodes),
    ]) {
      testWidgets('estrella = ${action.name} abre el selector nuevo',
          (tester) async {
        store.assign(
            RemoteContext.vodPlayer, RemoteKeys.star, short, action);
        await open(tester);
        await tester.tapKey(RemoteKeys.star);
        expect(c.panelKind, kind);
        await close(tester);
      });
    }

    testWidgets('en directo: opciones, teclado de canales y canal anterior',
        (tester) async {
      store
        ..assign(RemoteContext.livePlayer, RemoteKeys.star, short,
            RensiAction.showOptions)
        ..assign(RemoteContext.livePlayer, RemoteKeys.netflix, short,
            RensiAction.enterChannelNumber)
        ..assign(RemoteContext.livePlayer, RemoteKeys.blue, short,
            RensiAction.goToLiveEdge);
      await open(tester, live: true);
      await tester.tapKey(RemoteKeys.star);
      expect(c.layer, TvPlayerLayer.options);
      await tester.tapKey(RemoteKeys.star);
      expect(c.layer, TvPlayerLayer.none, reason: 'el mismo botón la cierra');
      await tester.tapKey(RemoteKeys.netflix);
      expect(c.panelKind, TvPanelKind.keypad);
      await tester.tapKey(RemoteKeys.back);
      await tester.tapKey(RemoteKeys.blue);
      expect(d.log, contains('live'));
      await close(tester);
    });

    testWidgets('en directo: grupos, y «se ve mal» avisa si no hay otro modo',
        (tester) async {
      await open(tester, live: true);
      bool run(RensiAction a) =>
          RemoteActions.runDirectly(a, RemoteContextInfo.current());
      expect(run(RensiAction.videoLooksWrong), isTrue);
      expect(d.log, contains('videoMode'));
      expect(run(RensiAction.guideOverlay), isFalse,
          reason: 'sin lista activa no hay guía que abrir');
      expect(run(RensiAction.channelGroups), isFalse);
      d.canGoTo = true;
      expect(run(RensiAction.channelGroups), isTrue);
      expect(d.log, contains('goto live'));
      await close(tester);
    });

    testWidgets('ATRÁS mantenido con una capa abierta sale una sola vez',
        (tester) async {
      await open(tester);
      await tester.tapKey(RemoteKeys.down);
      expect(c.layer, TvPlayerLayer.options);
      await tester.hold(RemoteKeys.back, const Duration(seconds: 1));
      expect(c.layer, TvPlayerLayer.none);
      expect(d.log, isNot(contains('exit')),
          reason: 'del cierre se encarga el mapa del mando (closePlayer)');
      await close(tester);
    });

    testWidgets('ARRIBA cambiada: actúa en el vídeo y navega en los controles',
        (tester) async {
      store
        ..assign(RemoteContext.vodPlayer, RemoteKeys.up, short,
            RensiAction.audioPicker)
        ..assign(RemoteContext.vodPlayer, RemoteKeys.down, short,
            RensiAction.none);
      await open(tester);
      await tester.tapKey(RemoteKeys.up);
      expect(c.panelKind, TvPanelKind.audio);
      final at = c.panelIndex;
      await tester.tapKey(RemoteKeys.down);
      expect(c.panelIndex, at + 1, reason: 'ABAJO recorre el selector');
      await tester.tapKey(RemoteKeys.up);
      expect(c.panelIndex, at);
      await close(tester);
    });
  });

  group('armazón', () {
    Future<HomeShellState> open(WidgetTester tester) async {
      tester.useTv();
      await tester.pumpWidget(remoteApp(HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) => Center(
            child: TextButton(
                autofocus: true, onPressed: () {}, child: Text('P ${s.name}'))),
      )));
      await tester.pump(const Duration(milliseconds: 400));
      return tester.state<HomeShellState>(find.byType(HomeShell));
    }

    Future<void> settle(WidgetTester tester) =>
        tester.pump(const Duration(milliseconds: 400));

    testWidgets('ATRÁS mantenido vuelve a la sección Inicio', (tester) async {
      final shell = await open(tester);
      shell.goTo(AppSection.settings);
      await settle(tester);
      await tester.hold(RemoteKeys.back);
      await settle(tester);
      expect(shell.current, AppSection.home);
      expect(shell.exitArmed, isFalse);

      shell.goTo(AppSection.movies);
      unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('FICHA')))));
      await settle(tester);
      await settle(tester);
      await tester.hold(RemoteKeys.back);
      await settle(tester);
      expect(find.text('FICHA'), findsNothing);
      expect(shell.current, AppSection.home);
    });

    testWidgets('un botón lleva a cada sección, también desde una ficha',
        (tester) async {
      final shell = await open(tester);
      for (final (action, section) in [
        (RensiAction.goMovies, AppSection.movies),
        (RensiAction.goSeries, AppSection.series),
        (RensiAction.goLive, AppSection.live),
        (RensiAction.goMyList, AppSection.myList),
        (RensiAction.goSettings, AppSection.settings),
      ]) {
        expect(RemoteActions.isAvailable(action), isTrue);
        store.assign(
            RemoteContext.navigation, RemoteKeys.netflix, short, action);
        unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(
                body: Focus(autofocus: true, child: Text('FICHA'))))));
        await settle(tester);
        await settle(tester);
        await tester.tapKey(RemoteKeys.netflix);
        await settle(tester);
        expect(find.text('FICHA'), findsNothing);
        expect(shell.current, section);
      }
    });

    testWidgets('la guía se abre desde una ficha y no dos veces',
        (tester) async {
      var opened = 0;
      final real = GuideBridge.open;
      addTearDown(() => GuideBridge.open = real);
      GuideBridge.open = (context, {channel}) {
        opened++;
        return Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const RemoteContextScope(
            remoteContext: RemoteContext.guide,
            child: Scaffold(body: Focus(autofocus: true, child: Text('GUÍA'))),
          ),
        ));
      };
      await open(tester);
      unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(
              body: Focus(autofocus: true, child: Text('FICHA'))))));
      await settle(tester);
      await settle(tester);
      for (final c in [RemoteContext.navigation, RemoteContext.guide]) {
        store.assign(c, RemoteKeys.netflix, short, RensiAction.goGuide);
      }
      await tester.tapKey(RemoteKeys.netflix);
      await settle(tester);
      expect(find.text('FICHA'), findsNothing);
      expect(find.text('GUÍA'), findsOneWidget);
      await tester.tapKey(RemoteKeys.netflix);
      await settle(tester);
      expect(opened, 1);
    });

    testWidgets('un aviso bloqueante frena el cambio de sección',
        (tester) async {
      final shell = await open(tester);
      unawaited(showDialog<void>(
        context: appNavigatorKey.currentContext!,
        barrierDismissible: false,
        builder: (_) => const PopScope(
            canPop: false, child: AlertDialog(title: Text('IMPORTANDO'))),
      ));
      await settle(tester);
      await tester.tapKey(RemoteKeys.guide);
      await tester.hold(RemoteKeys.back);
      expect(find.text('IMPORTANDO'), findsOneWidget);
      expect(shell.current, AppSection.home);
    });
  });

  test('la copia v2 devuelve el mapa y la app lo usa sin reiniciar', () async {
    final env = BackupEnv();
    await env.setUp();
    addTearDown(env.tearDown);
    await store.reload();
    store.assign(RemoteContext.vodPlayer, RemoteKeys.star, short,
        RensiAction.sleepTimer);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final bytes = await BackupService.exportBackupBytes();

    await env.wipe();
    await store.reload();
    RensiAction star() =>
        store.bindings.actionOf(RemoteContext.vodPlayer, RemoteKeys.star, short);
    expect(star(), isNot(RensiAction.sleepTimer));
    store.assign(RemoteContext.vodPlayer, RemoteKeys.star, short,
        RensiAction.togglePlay);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await BackupService.importBackupBytes(bytes,
        strategy: BackupMergeStrategy.replace);
    // Un cambio nada más restaurar no pisa lo restaurado.
    store.assign(RemoteContext.vodPlayer, RemoteKeys.netflix, short,
        RensiAction.stop);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(star(), RensiAction.sleepTimer);
    final disk = KeyBindings.decode((await SharedPreferences.getInstance())
        .getString('remote_bindings_v1'));
    expect(disk.actionOf(RemoteContext.vodPlayer, RemoteKeys.star, short),
        RensiAction.sleepTimer);
    expect(disk.actionOf(RemoteContext.vodPlayer, RemoteKeys.netflix, short),
        RensiAction.stop);
  });
}
