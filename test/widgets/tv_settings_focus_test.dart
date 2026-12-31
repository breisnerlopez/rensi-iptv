import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import '../integration/harness.dart';
import '../integration/seed.dart';

// Diálogos, campos y arranque SOLO con cruceta, OK y ATRÁS, en el
// lienzo de la tele real (960×540 dp, dpr 2).

Future<void> _pumpTv(WidgetTester tester, Widget screen) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  await pumpScreen(tester, screen, size: null);
}

bool get _keyboardOpen =>
    TestWidgetsFlutterBinding.instance.testTextInput.isVisible &&
    TestWidgetsFlutterBinding.instance.testTextInput.hasAnyClients;

FocusNode get _primary => FocusManager.instance.primaryFocus!;

/// ATRÁS tal como llega de Android: un pop de ruta, no una tecla.
Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

/// El focus del mando está en un control, no perdido en la raíz o una ruta.
void _expectFocused() {
  expect(FocusManager.instance.primaryFocus, isNotNull);
  expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()),
      reason: 'el foco se perdió');
}

Future<Playlist> _seed(WidgetTester tester) async {
  late Playlist p;
  await tester.runAsync(() async => p = await seedXtreamHome(harnessDb));
  AppState.currentPlaylist = p;
  return p;
}

/// Botón enfocado que lanza [open] con OK.
Widget _launcher(void Function(BuildContext) open) => Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => open(context),
          child: const Text('abrir'),
        ),
      ),
    );

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    TmdbCredentialsService.debugDefaultOverride = null;
    ParentalService.instance.relock();
    await tearDownHarness();
  });

  group('Foco de página (TvPageFocus)', () {
    testWidgets('en un armazón con un ámbito por sección, entra al recibirlo',
        (tester) async {
      final scope = FocusScopeNode();
      final rail = FocusNode();
      addTearDown(scope.dispose);
      addTearDown(rail.dispose);
      await _pumpTv(
        tester,
        Scaffold(
          body: Row(children: [
            TextButton(
                focusNode: rail,
                autofocus: true,
                onPressed: scope.requestFocus,
                child: const Text('riel')),
            Expanded(
              child: FocusScope(
                node: scope,
                child: TvPageFocus(
                    child: ListView(
                        children: [
                      for (final n in ['uno', 'dos'])
                        TextButton(onPressed: () {}, child: Text(n)),
                    ])),
              ),
            ),
          ]),
        ),
      );
      expect(focusedLabel(), 'riel', reason: 'cargar no roba el foco');
      await ok(tester);
      expect(focusedLabel(), 'uno');
      await down(tester);
      rail.requestFocus();
      await settle(tester);
      await ok(tester);
      expect(focusedLabel(), 'dos');
    });

    testWidgets('sin control previo al que volver, el foco no muere en la raíz',
        (tester) async {
      var gone = false;
      await _pumpTv(
        tester,
        Scaffold(
          body: TvPageFocus(
            autofocus: true,
            child: StatefulBuilder(
              builder: (context, setState) => Column(children: [
                if (!gone)
                  TextButton(
                      onPressed: () => setState(() => gone = true),
                      child: const Text('uno')),
                TextButton(onPressed: () {}, child: const Text('dos')),
              ]),
            ),
          ),
        ),
      );
      expect(focusedLabel(), 'uno');
      await ok(tester);
      _expectFocused();
      expect(focusedLabel(), 'dos');
    });

  });

  group('PIN parental', () {
    Future<void> press(WidgetTester tester, String digits) async {
      for (final d in digits.split('')) {
        await dpad(tester, LogicalKeyboardKey(0x30 + int.parse(d)));
      }
    }

    /// De «1» a la tecla ✓, abajo a la derecha.
    Future<void> confirm(WidgetTester tester) async {
      await up(tester, times: 4);
      await left(tester, times: 3);
      await down(tester, times: 3);
      await right(tester, times: 2);
      await ok(tester);
    }

    testWidgets('crear: se teclea con la cruceta, dos veces y sin teclado',
        (tester) async {
      String? result;
      await _pumpTv(tester,
          _launcher((c) async => result = await showNewParentalPinDialog(c)));
      await ok(tester);
      expect(focusedLabel(), '1');
      // 1 2 5 5 solo con flechas y OK.
      await ok(tester);
      await right(tester);
      await ok(tester);
      await down(tester);
      await ok(tester);
      await confirm(tester);
      expect(find.textContaining('al menos 4'), findsOneWidget,
          reason: 'tres dígitos no bastan');
      await left(tester);
      await up(tester, times: 2);
      expect(focusedLabel(), '5');
      await ok(tester);
      await confirm(tester);
      expect(find.text('Repite el PIN'), findsOneWidget);
      expect(focusedLabel(), '1', reason: 'se empieza otra vez por arriba');
      await confirm(tester);
      expect(find.text('Repite el PIN'), findsOneWidget,
          reason: 'un ✓ sin dígitos no tira lo elegido');

      await press(tester, '1111'); // teclas de número, si el mando las tiene
      await confirm(tester);
      expect(find.textContaining('no coinciden'), findsOneWidget);
      expect(focusedLabel(), '1');

      await press(tester, '1255');
      await confirm(tester);
      await press(tester, '1255');
      await confirm(tester);
      expect(result, '1255');
      expect(focusedLabel(), 'abrir');
      expect(_keyboardOpen, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('pedir: PIN malo avisa, el bueno abre, ATRÁS cancela',
        (tester) async {
      await tester.runAsync(() => ParentalService.instance.setPin('4321'));
      ParentalService.instance.relock();
      bool? result;
      await _pumpTv(tester,
          _launcher((c) async => result = await showParentalPinDialog(c)));
      await ok(tester);
      expect(focusedLabel(), '1');
      await _systemBack(tester);
      expect(result, isFalse);

      // La derivación corre en un isolate: hay que esperar en tiempo real.
      Future<void> verify() async {
        await confirm(tester);
        expect(find.text('Comprobando el PIN…'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(AlertDialog).evaluate().isEmpty ||
              find.text('PIN incorrecto').evaluate().isNotEmpty) {
            break;
          }
        }
        await settle(tester);
      }

      await ok(tester);
      await press(tester, '9999');
      await verify();
      expect(find.text('PIN incorrecto'), findsOneWidget);
      _expectFocused();
      await press(tester, '4321');
      await verify();
      expect(find.byType(AlertDialog), findsNothing);
      expect(result, isTrue);
    });
  });

  group('PIN cancelado mientras se comprueba', () {
    /// Raíz → pantalla → diálogo con el PIN bueno tecleado y comprobándose.
    Future<(NavigatorState, List<bool>)> checking(WidgetTester tester) async {
      await tester.runAsync(() => ParentalService.instance.setPin('4321'));
      ParentalService.instance.relock();
      final results = <bool>[];
      await _pumpTv(tester, const Scaffold(body: Text('raíz')));
      final nav = Navigator.of(tester.element(find.text('raíz')));
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => _launcher((c) async =>
              results.add(await showParentalPinDialog(c))))));
      await settle(tester);
      await ok(tester);
      for (final d in '4321'.split('')) {
        await dpad(tester, LogicalKeyboardKey(0x30 + int.parse(d)));
      }
      await tester.tap(find.descendant(
          of: find.byType(TvPinPad),
          matching: find.bySemanticsLabel('Confirmar')));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      return (nav, results);
    }

    testWidgets('no cierra la pantalla de debajo ni desbloquea',
        (tester) async {
      final (nav, results) = await checking(tester);
      nav.pop(false); // Cancelar o ATRÁS
      // Sin avanzar la animación: el diálogo sigue montado cuando llega.
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      await settle(tester);
      expect(results, [false]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('abrir'), findsOneWidget);
      expect(ParentalService.instance.isUnlocked, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('con otra pantalla encima, el acierto no la cierra',
        (tester) async {
      final (nav, results) = await checking(tester);
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('encima')))));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('encima'), findsOneWidget);
      expect(results, isEmpty);
      expect(ParentalService.instance.isUnlocked, isFalse);
      nav.pop();
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget, reason: 'sigue pidiendo');
    });

    testWidgets('bloquear mientras tanto manda sobre el acierto',
        (tester) async {
      final (_, results) = await checking(tester);
      ParentalService.instance.relock();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      expect(results, isEmpty);
      expect(find.text('PIN incorrecto'), findsNothing);
      expect(ParentalService.instance.isUnlocked, isFalse);
      await _systemBack(tester);
      expect(results, [false]);
    });
  });

  group('Campo de texto sin cablear (TvFieldTraversal por defecto)', () {
    Widget page() => ConfirmExitScope(
          child: Scaffold(
            body: Column(
              children: [
                TextButton(
                    autofocus: true,
                    onPressed: () {},
                    child: const Text('antes')),
                const TvFieldTraversal(child: TextField()),
                TextButton(onPressed: () {}, child: const Text('después')),
              ],
            ),
          ),
        );

    testWidgets('no abre el teclado al pasar; OK edita; ATRÁS vuelve',
        (tester) async {
      await _pumpTv(tester, page());
      await down(tester);
      final row = _primary;
      expect(row.debugLabel, 'tv-field');
      expect(_keyboardOpen, isFalse);
      await down(tester);
      expect(focusedLabel(), 'después');
      await up(tester);
      expect(_primary, same(row));

      await ok(tester);
      expect(_keyboardOpen, isTrue);
      tester.testTextInput.enterText('hola');
      await _systemBack(tester);
      expect(_keyboardOpen, isFalse);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsNothing);
      expect(_primary, same(row));
      expect(find.text('hola'), findsOneWidget);

      // «Listo» del teclado: también a la fila.
      await ok(tester);
      expect(_keyboardOpen, isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(_keyboardOpen, isFalse);
      expect(_primary, same(row));

      await _systemBack(tester);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsOneWidget);
    });

    testWidgets('ATRÁS mantenido cierra el teclado y nada más', (tester) async {
      await _pumpTv(tester, page());
      await down(tester);
      await ok(tester);
      expect(_keyboardOpen, isTrue);
      expect(await tester.sendKeyDownEvent(LogicalKeyboardKey.escape), isTrue);
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 5; i++) {
        expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape),
            isTrue, reason: 'sin atender, Android lo convierte en ATRÁS');
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(_keyboardOpen, isFalse);
      expect(_primary.debugLabel, 'tv-field');
    });

    testWidgets('respeta el autofocus del campo sin abrir el teclado',
        (tester) async {
      await _pumpTv(
          tester,
          const Scaffold(
              body: TvFieldTraversal(child: TextField(autofocus: true))));
      expect(_primary.debugLabel, 'tv-field');
      expect(_keyboardOpen, isFalse);
    });

    testWidgets('en el teléfono sigue siendo un campo normal', (tester) async {
      await setUpHarness(tv: false);
      await pumpScreen(tester,
          const Scaffold(
              body: TvFieldTraversal(child: TextField(autofocus: true))),
          size: const Size(390, 844));
      expect(_keyboardOpen, isTrue);
    });
  });

  group('Clave de TMDb al arrancar', () {
    Future<void> boot(WidgetTester tester, {bool tv = true}) async {
      final p = await _seed(tester);
      await tester.runAsync(() => UserPreferences.setLastPlaylist(p.id));
      PlaylistService.invalidateCache();
      if (tv) {
        await _pumpTv(tester, const AppInitializerScreen());
      } else {
        await pumpScreen(tester, const AppInitializerScreen(),
            size: const Size(390, 844));
      }
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    testWidgets('en TV con lista va directo al inicio', (tester) async {
      await boot(tester);
      expect(find.byType(TmdbOnboardingScreen), findsNothing);
      expect(find.byType(PlaylistScreen), findsNothing);
      expect(find.byType(XtreamCodeHomeScreen), findsOneWidget);
    });

    testWidgets('en el teléfono pregunta una vez y ATRÁS cuenta como respuesta',
        (tester) async {
      await setUpHarness(tv: false);
      await boot(tester, tv: false);
      expect(find.byType(TmdbOnboardingScreen), findsOneWidget);
      await _systemBack(tester);
      expect(find.byType(TmdbOnboardingScreen), findsNothing);
      expect(await UserPreferences.getTmdbOnboardingSeen(), isTrue);
    });

    testWidgets('no pregunta si la compilación ya trae clave', (tester) async {
      await setUpHarness(tv: false);
      TmdbCredentialsService.debugDefaultOverride = 'clave';
      await boot(tester, tv: false);
      expect(find.byType(TmdbOnboardingScreen), findsNothing);
    });

    testWidgets('la pantalla se maneja entera con el mando', (tester) async {
      var done = 0;
      await _pumpTv(tester, TmdbOnboardingScreen(onDone: () => done++));
      expect(_primary.debugLabel, 'tv-field');
      expect(_keyboardOpen, isFalse);
      await ok(tester);
      expect(_keyboardOpen, isTrue);
      tester.testTextInput.enterText('mi-clave');
      await _systemBack(tester);
      expect(_keyboardOpen, isFalse);
      expect(done, 0, reason: 'el ATRÁS era del teclado');
      await down(tester);
      expect(focusedInfo(), contains('Guardar'));
      await ok(tester);
      expect(done, 1);
      expect(await TmdbCredentialsService.getStoredCredential(), 'mi-clave');
    });
  });
}
