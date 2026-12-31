import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/settings/category_settings_section.dart';
import 'package:rensi_iptv/screens/settings/general_settings_section.dart';
import 'package:rensi_iptv/screens/settings/subtitle_settings_section.dart';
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

import '../integration/harness.dart';
import '../integration/seed.dart';

// Ajustes, sus subpantallas y sus diálogos SOLO con cruceta, OK y ATRÁS, en el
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

  group('Ajustes junto al riel', () {
    Future<void> openSettings(WidgetTester tester) async {
      final p = await _seed(tester);
      await _pumpTv(tester, XtreamCodeHomeScreen(playlist: p));
      await left(tester);
      for (var i = 0; i < 8 && focusedLabel() != 'Ajustes'; i++) {
        await down(tester);
      }
      expect(focusedLabel(), 'Ajustes');
      await ok(tester);
      // El riel desborda 12 dp a 540 de alto: es de la navegación, no de aquí.
      expect(tester.takeException(), isNull);
    }

    bool onRail() => _primary.debugLabel?.startsWith('rail') ?? false;

    testWidgets('se entra por la tarjeta superior y se vuelve al último control',
        (tester) async {
      await openSettings(tester);
      if (onRail()) await right(tester);
      expect(focusedLabel(), 'Listas de reproducción');

      // El octavo es un botón. En el séptimo (la clave de OpenSubtitles), como en
      // todo campo de texto, IZQUIERDA es del campo y no lleva al riel.
      await down(tester, times: 8);
      final visited = _primary;
      await left(tester);
      expect(onRail(), isTrue);
      await right(tester);
      expect(_primary, same(visited));
    });

    testWidgets('ABAJO y ARRIBA recorren todo sin salirse ni abrir el teclado',
        (tester) async {
      await openSettings(tester);
      if (onRail()) await right(tester);

      final seen = <FocusNode>[_primary];
      for (var i = 0; i < 60; i++) {
        await down(tester);
        _expectFocused();
        expect(onRail(), isFalse, reason: 'el foco se fue al riel');
        expect(_keyboardOpen, isFalse);
        final rect = _primary.rect;
        expect(rect.top, greaterThanOrEqualTo(72), reason: focusedInfo());
        expect(rect.bottom, lessThanOrEqualTo(540 - 27), reason: focusedInfo());
        expect(rect.right, lessThanOrEqualTo(960 - 32), reason: focusedInfo());
        if (_primary == seen.last) break; // el final
        expect(seen, isNot(contains(_primary)), reason: 'da vueltas');
        seen.add(_primary);
      }
      expect(seen.length, inInclusiveRange(25, 45));
      expect(find.text('Detalles de la suscripción').hitTestable(), findsOneWidget,
          reason: 'el final de la página debe poder verse');

      await up(tester, times: seen.length + 5);
      expect(onRail(), isFalse);
      expect(focusedLabel(), 'Listas de reproducción');
      expect(find.text('Ajustes generales').hitTestable(), findsOneWidget,
          reason: 'arriba del todo se ve también el título');
    });

    testWidgets('OK abre el desplegable y ATRÁS lo cierra en el mismo control',
        (tester) async {
      await openSettings(tester);
      if (onRail()) await right(tester);
      for (var i = 0;
          i < 20 && !(_primary.debugLabel ?? '').startsWith('DropdownButton');
          i++) {
        await down(tester);
      }
      final dropdown = _primary;
      await ok(tester);
      expect(_primary, isNot(same(dropdown)));
      _expectFocused();
      await _systemBack(tester);
      expect(_primary, same(dropdown));
    });
  });

  group('Opciones de Ajustes', () {
    Widget page() => Scaffold(
        body: ListView(children: const [GeneralSettingsWidget()]));

    testWidgets('en TV no hay gestos táctiles', (tester) async {
      await _pumpTv(tester, page());
      // La página está pintada, y en TV sin «Continuar en segundo plano».
      expect(find.text('Subtítulos en línea', skipOffstage: false),
          findsOneWidget);
      expect(find.byIcon(Icons.play_circle_outline, skipOffstage: false),
          findsNothing);
      for (final icon in [
        Icons.brightness_6,
        Icons.volume_up,
        Icons.swipe,
        Icons.fast_forward,
        Icons.touch_app,
      ]) {
        expect(find.byIcon(icon), findsNothing, reason: '$icon');
      }
    });

    testWidgets('en el teléfono los gestos siguen', (tester) async {
      await setUpHarness(tv: false);
      await pumpScreen(tester, page(), size: const Size(390, 844));
      for (final icon in [
        Icons.brightness_6,
        Icons.volume_up,
        Icons.swipe,
        Icons.fast_forward,
        Icons.touch_app,
      ]) {
        expect(find.byIcon(icon, skipOffstage: false), findsOneWidget,
            reason: '$icon');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('si la acción quita el control enfocado, el foco pasa al vecino',
        (tester) async {
      await tester.runAsync(() => ParentalService.instance.setPin('1234'));
      await _pumpTv(tester, page());
      for (var i = 0; i < 40 && focusedLabel() != 'Quitar PIN'; i++) {
        await down(tester);
      }
      expect(focusedLabel(), 'Quitar PIN');
      await ok(tester); // la sesión ya está desbloqueada: no pide el PIN
      expect(find.text('Quitar PIN'), findsNothing);
      _expectFocused();
      expect(focusedLabel(), 'Configurar PIN');
    });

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
                        children: const [GeneralSettingsWidget()])),
              ),
            ),
          ]),
        ),
      );
      expect(focusedLabel(), 'riel', reason: 'cargar no roba el foco');
      await ok(tester);
      expect(focusedLabel(), 'Listas de reproducción');
      await down(tester);
      rail.requestFocus();
      await settle(tester);
      await ok(tester);
      expect(focusedLabel(), 'Actualizar contenido');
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

    testWidgets('borrar el historial pregunta con el foco en Cancelar',
        (tester) async {
      await _pumpTv(tester, page());
      for (var i = 0;
          i < 40 && focusedLabel() != 'Borrar todo el historial';
          i++) {
        await down(tester);
      }
      final row = _primary;
      await ok(tester);
      expect(focusedLabel(), 'Cancelar');
      await ok(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(_primary, same(row));
    });
  });

  group('Subtítulos', () {
    testWidgets('los deslizadores no atrapan ARRIBA/ABAJO', (tester) async {
      await _pumpTv(tester,
          _launcher((c) => Navigator.push(c, MaterialPageRoute(
              builder: (_) => const SubtitleSettingsScreen()))));
      await ok(tester);
      expect(focusedLabel(), 'Tamaño de la letra',
          reason: 'la pantalla abre con el foco puesto');

      final labels = <String?>[focusedLabel()];
      for (var i = 0; i < 4; i++) {
        await down(tester);
        labels.add(focusedLabel());
      }
      expect(labels, [
        'Tamaño de la letra',
        'Altura de línea',
        'Espacio entre letras',
        'Espacio entre palabras',
        'Margen interior',
      ]);
      expect(await UserPreferences.getSubtitleHeight(), 1.4,
          reason: 'pasar por encima no cambia el valor');

      await up(tester, times: 4);
      await right(tester, times: 2);
      expect(await UserPreferences.getSubtitleFontSize(), 40);
      await left(tester, times: 20);
      expect(await UserPreferences.getSubtitleFontSize(), 24);
      expect(focusedLabel(), 'Tamaño de la letra');

      await up(tester);
      expect(focusedLabel(), 'Restablecer');
      expect(_primary.rect.right, lessThanOrEqualTo(960 - 40));
      await ok(tester);
      expect(await UserPreferences.getSubtitleFontSize(), 32);
      await down(tester);
      expect(focusedLabel(), 'Tamaño de la letra');
      expect(tester.takeException(), isNull);
    });

    testWidgets('el selector de color abre en el color actual', (tester) async {
      await UserPreferences.setSubtitleTextColor(const Color(0xFFF44336));
      await _pumpTv(tester, const SubtitleSettingsScreen());
      await down(tester, times: 5);
      final swatch = _primary;
      await ok(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      _expectFocused();
      await right(tester);
      await ok(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect((await UserPreferences.getSubtitleTextColor()).toARGB32(),
          Colors.green.toARGB32(),
          reason: 'el siguiente a rojo');
      expect(_primary, same(swatch));
    });
  });

  testWidgets('Categorías: fila y candado se alcanzan por separado',
      (tester) async {
    final p = await _seed(tester);
    await _pumpTv(tester, XtreamCodeHomeScreen(playlist: p));
    await left(tester);
    for (var i = 0; i < 8 && focusedLabel() != 'Ajustes'; i++) {
      await down(tester);
    }
    await ok(tester);
    if (focusedLabel() == 'Ajustes') await right(tester);
    await down(tester, times: 2);
    await ok(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(CategorySettingsScreen), findsOneWidget);
    expect(focusedLabel(), 'Seleccionar todo');
    expect(find.text('__ALL__', skipOffstage: false), findsNothing);

    await down(tester);
    expect(focusedLabel(), 'Deportes');
    await right(tester);
    expect(find.descendant(
        of: find.byWidget(_primary.context!.widget, skipOffstage: false),
        matching: find.byIcon(Icons.lock_open_outlined)), findsOneWidget);
    await ok(tester);
    expect(await UserPreferences.getLockedCategories(), ['live_1']);
    await left(tester);
    expect(focusedLabel(), 'Deportes');
    await down(tester);
    expect(focusedLabel(), 'Noticias');

    await _systemBack(tester);
    expect(find.byType(CategorySettingsScreen), findsNothing);
    expect(focusedLabel(), 'Ocultar categorías');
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

      await press(tester, '1111'); // teclas de número, si el mando las tiene
      await confirm(tester);
      expect(find.textContaining('no coinciden'), findsOneWidget);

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
      expect(find.byType(AlertDialog), findsNothing);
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
      expect(find.byType(AlertDialog), findsOneWidget);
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
