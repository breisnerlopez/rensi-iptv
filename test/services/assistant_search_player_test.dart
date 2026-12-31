import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant_search_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import '../integration/harness.dart';

class _Home extends StatefulWidget {
  const _Home();
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  @override
  void initState() {
    super.initState();
    TvHomeService.instance.onHomeReady(this);
  }

  @override
  void dispose() {
    TvHomeService.instance.onHomeGone(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('inicio');
}

class _Player extends StatefulWidget {
  const _Player();
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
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
  Widget build(BuildContext context) => const Text('vídeo');
}

void main() {
  tearDown(tearDownHarness);

  Future<void> wait(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets(
      '«busca X» con una película puesta: se cierra el reproductor y se abre '
      'Buscar; una segunda búsqueda se escribe en la misma pantalla',
      (tester) async {
    await setUpHarness(tv: true);
    TvHomeService.instance.supportedForTest = false; // sin publicar filas
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
          AssistantSearchService.channel, (_) async => null);
    await tester.runAsync(AssistantSearchService.instance.start);
    addTearDown(() {
      AssistantSearchService.instance.resetForTest();
      TvHomeService.instance.resetForTest();
      PlayerState.isPlayerActive = false;
    });
    await tester.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      theme: AppThemes.darkTheme,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const _Home(),
    ));
    unawaited(appNavigatorKey.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => const _Player())));
    await tester.pumpAndSettle();
    expect(PlayerState.isPlayerActive, isTrue);

    Future<void> ask(String q) async {
      unawaited(messenger.handlePlatformMessage(
        AssistantSearchService.channel.name,
        AssistantSearchService.channel.codec
            .encodeMethodCall(MethodCall('open', 'rensi://search?q=$q')),
        (_) {},
      ));
      await wait(tester);
    }

    await ask('dune');
    expect(PlayerState.isPlayerActive, isFalse);
    expect(find.byType(_Player, skipOffstage: false), findsNothing);
    expect(find.byType(SearchRedesign), findsOneWidget);
    String query() => tester
        .widget<Text>(find.byKey(const ValueKey('search_query')))
        .data!;
    expect(query(), 'dune');
    expect(voiceSearchService.searchOnTop!(), isTrue);

    await ask('gala');
    expect(find.byType(SearchRedesign, skipOffstage: false), findsOneWidget);
    expect(query(), 'gala');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
