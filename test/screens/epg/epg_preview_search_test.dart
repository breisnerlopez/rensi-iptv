import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/epg/epg_grid.dart';
import 'package:rensi_iptv/screens/epg/epg_guide_screen.dart';
import 'package:rensi_iptv/screens/epg/epg_preview.dart';
import 'package:rensi_iptv/screens/epg/epg_reminders.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design/design_harness.dart';
import 'guide_support.dart';

class _FakePlayer implements EpgPreviewPlayer {
  _FakePlayer(this.log);
  final List<String> log;
  final ValueNotifier<bool> _on = ValueNotifier(false);
  @override
  ValueListenable<bool> get visible => _on;
  @override
  Widget build(BuildContext context) => const Text('VIDEO');
  @override
  Future<void> open(String url) async {
    log.add('abre ${url.split('/').last}');
    _on.value = true;
  }

  @override
  Future<void> close() async => log.add('cierra');
}

void main() {
  setUpAll(loadDesignFonts);
  tearDown(() => PlayerState.isPlayerActive = false);

  late List<String> log;
  late List<String> queries;

  Future<void> settle(WidgetTester tester, [int ms = 700]) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester,
      {Size surface = tvSurface, bool preview = true}) async {
    log = [];
    queries = [];
    await tester.runAsync(setUpGuide);
    await UserPreferences.setEpgPreview(preview);
    addTearDown(() => tester.runAsync(tearDownGuide));
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    await pumpDesign(
        tester,
        EpgGuideScreen(
          store: FakeEpgStore(),
          clock: () => guideNow,
          tune: (_, item) => log.add('sintoniza ${item.name}'),
          previewPlayer: () => _FakePlayer(log),
          search: (q) async {
            queries.add(q);
            return [
              EpgSearchHit('lista', '40',
                  FakeEpgStore.programme('40', epgSeconds(DateTime(2026, 8, 16, 22)))),
              EpgSearchHit('lista', 'bloqueado',
                  FakeEpgStore.programme('99', epgSeconds(guideNow))),
            ];
          },
        ),
        surface: surface,
        raw: true);
    await settle(tester);
  }

  group('vista previa', () {
    testWidgets('nace apagada', (tester) async {
      SharedPreferences.setMockInitialValues({});
      expect(await UserPreferences.getEpgPreview(), isFalse);
      await open(tester, preview: false);
      await settle(tester, 2000);
      expect(log, isEmpty);
      expect(find.text('VIDEO'), findsNothing);
    });

    testWidgets('solo al parar, uno cada vez y fuera antes de sintonizar',
        (tester) async {
      await open(tester);
      expect(log, isEmpty);
      for (var i = 0; i < 10; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(log, isEmpty, reason: 'recorrer canales no abre nada');
      await settle(tester, 1500);
      expect(log, ['abre 11']);
      expect(find.text('VIDEO'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await settle(tester, 1500);
      expect(log, ['abre 11'], reason: 'mismo canal, otro programa');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.select);
      await settle(tester, 300);
      expect(log, ['abre 11', 'cierra', 'sintoniza Canal 11']);
    });

    testWidgets('con algo abierto encima se corta y al volver sigue',
        (tester) async {
      await open(tester);
      await settle(tester, 1500);
      expect(log, ['abre 1']);
      await press(tester, LogicalKeyboardKey.contextMenu);
      await settle(tester, 1500);
      expect(log, ['abre 1', 'cierra']);
      await tester.binding.handlePopRoute();
      await settle(tester, 2000);
      expect(log, ['abre 1', 'cierra', 'abre 1']);
    });

    testWidgets('nunca con un reproductor en marcha, ni en el móvil',
        (tester) async {
      PlayerState.isPlayerActive = true;
      await open(tester);
      await settle(tester, 2000);
      expect(log, isEmpty);
      PlayerState.isPlayerActive = false;
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(tearDownGuide);
      await open(tester, surface: phoneSurface);
      await settle(tester, 2000);
      expect(log, isEmpty);
    });
  });

  testWidgets('buscar un programa lleva la guía a él', (tester) async {
    await open(tester);
    await press(tester, LogicalKeyboardKey.contextMenu);
    await settle(tester);
    await tester.ensureVisible(find.text('Buscar programas'));
    await tester.tap(find.text('Buscar programas'));
    await settle(tester);
    expect(find.text('Escribe al menos dos letras'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    await tester.enterText(find.byType(TextField), 'fin');
    await settle(tester);
    expect(queries, ['fin']);
    expect(find.text('P40-22'), findsOneWidget);
    expect(find.text('P99-20'), findsNothing,
        reason: 'canal oculto o bloqueado');
    await tester.tap(find.text('P40-22'));
    await settle(tester);
    expect(find.text('Recordar'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    final c = tester.widget<EpgGrid>(find.byType(EpgGrid)).controller;
    expect(c.focusedCell!.programme!.title, 'P40-22');
    expect(tester.takeException(), isNull);
  });

  testWidgets('«Ver canal» en un aviso cierra antes el reproductor en marcha',
      (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
        MaterialApp(navigatorKey: key, home: const Text('inicio')));
    Future<void> push(Widget w) async {
      key.currentState!.push(MaterialPageRoute<void>(builder: (_) => w));
      await tester.pumpAndSettle();
    }

    await push(const Text('ficha'));
    await push(const _Playing());
    await push(const Text('opciones del reproductor'));
    expect(PlayerState.isPlayerActive, isTrue);
    var done = false;
    EpgReminderAlerts.closeActivePlayer(key.currentState!,
            isPlayer: (w) => w is _Playing)
        .then((_) => done = true);
    for (var i = 0; i < 40 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done, isTrue);
    expect(PlayerState.isPlayerActive, isFalse);
    expect(find.text('ficha'), findsOneWidget, reason: 'ATRÁS vuelve a ella');
  });
}

class _Playing extends StatefulWidget {
  const _Playing();
  @override
  State<_Playing> createState() => _PlayingState();
}

class _PlayingState extends State<_Playing> {
  @override
  void initState() {
    super.initState();
    PlayerState.isPlayerActive = true;
  }

  @override
  void dispose() {
    PlayerState.isPlayerActive = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('película');
}
