import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import 'settings_harness.dart';

const _locked = 'Rensi está bloqueado';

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
  Widget build(BuildContext context) => const Scaffold(body: Text('inicio'));
}

/// La app como en `main.dart`: el marco envuelve al navegador entero.
Future<void> _pumpApp(WidgetTester tester) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    navigatorKey: appNavigatorKey,
    theme: AppThemes.darkTheme,
    locale: const Locale('es'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (_, child) => SettingsAppFrame(child: child!),
    home: const _Home(),
  ));
  await letDataIn(tester);
}

Future<void> _background(WidgetTester tester) async {
  for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
  await letDataIn(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ParentalService.instance;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var exits = 0;

  Future<void> press(WidgetTester tester, String playlistId) async {
    await tester.runAsync(() => messenger.handlePlatformMessage(
          TvHomeService.channel.name,
          TvHomeService.channel.codec.encodeMethodCall(MethodCall(
            'onLink',
            TvHomeLink(playlistId: playlistId, type: 'movie', id: 'no-existe')
                .toUri(),
          )),
          (_) {},
        ));
    await letDataIn(tester);
  }

  setUpAll(loadFonts);
  setUp(() async {
    exits = 0;
    await setUpHarness();
    TvHomeService.instance.resetForTest();
    TvHomeService.instance.supportedForTest = true;
    messenger.setMockMethodCallHandler(
        TvHomeService.channel, (_) async => null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits++;
      return null;
    });
  });
  tearDown(() async {
    TvHomeService.instance.resetForTest();
    messenger.setMockMethodCallHandler(TvHomeService.channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    service.relock();
    await tearDownHarness();
  });

  Future<String> protectedApp(WidgetTester tester) async {
    final source = await seedSource(tester);
    await tester.runAsync(TvHomeService.instance.start);
    TvHomeService.instance.supportedForTest = false; // sin temporizadores
    await setPin(tester, '1234', unlocked: true);
    await tester.runAsync(() => parentalScopePref.write(['app']));
    await _pumpApp(tester);
    expect(find.text('inicio'), findsOneWidget);
    return source.id;
  }

  // El título no existe: el enlace, al abrirse, lo dice. Así se ve cuándo se
  // atiende sin necesitar un reproductor.
  const opened = 'Este título ya no está en tu lista';

  testWidgets('un enlace espera al PIN', (tester) async {
    final id = await protectedApp(tester);
    service.relock();
    // Sin aviso todavía de que la app vuelve: el enlace llega antes.
    await press(tester, id);
    expect(find.text(_locked), findsOneWidget);
    expect(find.text(opened, skipOffstage: false), findsNothing);

    await typePin(tester, '1234');
    await letDataIn(tester);
    expect(find.text(_locked), findsNothing);
    expect(find.text(opened), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('dentro del plazo se abre sin preguntar', (tester) async {
    final id = await protectedApp(tester);
    await press(tester, id);
    expect(find.text(opened), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
  });

  testWidgets('al bloquear se pausa lo que suena; ATRÁS sale de la app',
      (tester) async {
    final id = await protectedApp(tester);
    unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('película')))));
    await settle(tester);
    var pauses = 0;
    final sub = EventBus().on<bool>('player_pause').listen((_) => pauses++);
    addTearDown(sub.cancel);

    service.relock();
    await _background(tester);
    expect(find.text(_locked), findsOneWidget);
    expect(pauses, 1);

    await systemBack(tester);
    expect(exits, 1);
    expect(find.text('película', skipOffstage: false), findsOneWidget,
        reason: 'ATRÁS no toca lo que hay debajo');
    await back(tester);
    expect(exits, 2);

    // Lo que esperaba cuando se marchó sin PIN ya no se abre.
    await press(tester, id);
    await systemBack(tester);
    await typePin(tester, '1234');
    await letDataIn(tester);
    expect(find.text(opened), findsNothing);
    expect(AppLock.locked.value, isFalse);

    // Desbloqueada, ATRÁS vuelve a ser de la app.
    final before = exits;
    unawaited(appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('otra')))));
    await settle(tester);
    await systemBack(tester);
    expect(find.text('otra'), findsNothing);
    expect(exits, before);
    expect(tester.takeException(), isNull);
  });
}
