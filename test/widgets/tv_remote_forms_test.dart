import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/settings/general_settings_section.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';

import '../integration/harness.dart';

// Formularios y Ajustes SOLO con el mando de una tele real (960×540 dp, dpr 2):
// cruceta, OK y ATRÁS. Sin Tab, sin toques. El teclado del sistema se simula
// con testTextInput (abierto/cerrado) y con viewInsets (altura que ocupa).

const _keyboardHeight = 270.0;

Future<void> _pumpTv(WidgetTester tester, Widget screen) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  await pumpScreen(tester, screen, size: null);
}

bool get _keyboardOpen =>
    TestWidgetsFlutterBinding.instance.testTextInput.isVisible &&
    TestWidgetsFlutterBinding.instance.testTextInput.hasAnyClients;

String? get _focus => FocusManager.instance.primaryFocus?.debugLabel;

void _setKeyboardInset(WidgetTester tester, double height) {
  tester.view.viewInsets = FakeViewPadding(bottom: height * 2);
}

/// ATRÁS tal como llega de Android: un pop de ruta, no una tecla.
Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settle(tester);
}

Rect _focusedRect() => FocusManager.instance.primaryFocus!.rect;

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  group('Formulario Xtream', () {
    testWidgets('ABAJO y ARRIBA recorren campo a campo hasta Guardar',
        (tester) async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      expect(_focus, 'xc-name');

      final seen = <String?>[];
      for (var i = 0; i < 4; i++) {
        await down(tester);
        seen.add(_focus);
      }
      expect(seen, ['xc-url', 'xc-username', 'xc-password', 'xc-submit']);
      seen.clear();
      for (var i = 0; i < 4; i++) {
        await up(tester);
        seen.add(_focus);
      }
      expect(seen, ['xc-password', 'xc-username', 'xc-url', 'xc-name']);
      expect(_keyboardOpen, isFalse,
          reason: 'recorrer los campos no debe abrir el teclado');
    });

    testWidgets('Pegar: solo con DERECHA, e IZQUIERDA vuelve al campo',
        (tester) async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      await down(tester);
      await right(tester);
      expect(_focus, 'xc-url-paste');
      await left(tester);
      expect(_focus, 'xc-url');

      // Desde Pegar, arriba/abajo viajan como si se saliera del campo.
      await right(tester);
      await down(tester);
      expect(_focus, 'xc-username');
      await right(tester);
      await up(tester);
      expect(_focus, 'xc-url');

      await down(tester, times: 2);
      await right(tester, times: 2);
      expect(_focus, 'xc-password-reveal');
      await left(tester, times: 2);
      expect(_focus, 'xc-password');
    });

    testWidgets('OK en Pegar pega el portapapeles', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, dynamic>{'text': ' http://tv.example:8080 '}
            : null,
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      await down(tester);
      await right(tester);
      await ok(tester);
      expect(find.text('http://tv.example:8080'), findsOneWidget);
    });

    testWidgets('OK abre el teclado y ATRÁS solo lo cierra, en el mismo campo',
        (tester) async {
      await _pumpTv(
          tester,
          Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const NewXtreamCodePlaylistScreen())),
              child: const Text('abrir'),
            ),
          ));
      await ok(tester);
      expect(_keyboardOpen, isFalse);
      await down(tester);
      await ok(tester);
      expect(_keyboardOpen, isTrue);

      tester.testTextInput.enterText('http://a.b');
      await _systemBack(tester);
      expect(_keyboardOpen, isFalse);
      expect(find.byType(NewXtreamCodePlaylistScreen), findsOneWidget);
      expect(_focus, 'xc-url');
      expect(find.text('http://a.b'), findsOneWidget);

      // ATRÁS como tecla (algunos mandos) hace lo mismo.
      await ok(tester);
      expect(_keyboardOpen, isTrue);
      await back(tester);
      expect(_keyboardOpen, isFalse);
      expect(_focus, 'xc-url');

      // Sin teclado, ATRÁS sale de la pantalla.
      await _systemBack(tester);
      expect(find.byType(NewXtreamCodePlaylistScreen), findsNothing);
    });

    testWidgets('si el sistema oculta el teclado, el foco no salta',
        (tester) async {
      await _pumpTv(
          tester,
          Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const NewXtreamCodePlaylistScreen())),
              child: const Text('abrir'),
            ),
          ));
      await ok(tester);
      await down(tester, times: 2);

      // a) Android corta la conexión de entrada (EditableText se desenfoca).
      await ok(tester);
      tester.testTextInput.closeConnection();
      await settle(tester);
      expect(_focus, 'xc-username');

      // b) El teclado consume ATRÁS y solo se ve que su altura vuelve a 0. Si
      // el mismo ATRÁS llega además a la app, no debe cerrar el formulario.
      await ok(tester);
      expect(_keyboardOpen, isTrue);
      _setKeyboardInset(tester, _keyboardHeight);
      await tester.pump();
      _setKeyboardInset(tester, 0);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_focus, 'xc-username');
      expect(find.byType(NewXtreamCodePlaylistScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(_keyboardOpen, isFalse);
    });

    testWidgets('acciones del teclado: Siguiente avanza, Listo se queda',
        (tester) async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      await ok(tester);
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await settle(tester);
      expect(_focus, 'xc-url');
      expect(_keyboardOpen, isFalse);

      await down(tester, times: 2);
      await ok(tester);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(_focus, 'xc-password');
      expect(_keyboardOpen, isFalse);
    });

    for (final reportsHeight in [true, false]) {
      testWidgets(
          'el campo en edición queda sobre el teclado '
          '(altura informada: $reportsHeight)', (tester) async {
        await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
        for (var i = 0; i < 4; i++) {
          await ok(tester);
          expect(_keyboardOpen, isTrue);
          if (reportsHeight) {
            _setKeyboardInset(tester, _keyboardHeight);
            await settle(tester);
          }
          final rect = _focusedRect();
          expect(rect.bottom, lessThan(540 - _keyboardHeight), reason: _focus);
          expect(rect.top, greaterThan(72), reason: _focus);
          if (reportsHeight) {
            _setKeyboardInset(tester, 0);
            await tester.pump(const Duration(seconds: 1));
          } else {
            await _systemBack(tester);
          }
          await settle(tester);
          await down(tester);
        }
        expect(_focus, 'xc-submit');
      });
    }

    testWidgets('Guardar se ve entero y enfocado; incompleto lleva al error',
        (tester) async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      await down(tester, times: 4);
      expect(_focus, 'xc-submit');
      final rect = tester.getRect(find.byType(FilledButton));
      expect(rect.top, greaterThan(72));
      expect(rect.bottom, lessThanOrEqualTo(540 - 27));
      expect(_ringVisible(tester, find.byType(FilledButton)), isTrue);

      await ok(tester);
      expect(_focus, 'xc-url', reason: 'el primer campo con error');
    });
  });

  group('Formulario M3U', () {
    testWidgets('recorrido completo sin abrir el teclado', (tester) async {
      await _pumpTv(tester, const NewM3uPlaylistScreen());
      expect(_focus, 'm3u-name');
      await down(tester);
      expect(focusedLabel(), 'URL');
      await down(tester);
      expect(_focus, 'm3u-url');
      await down(tester);
      expect(_focus, 'm3u-submit');
      await up(tester);
      expect(_focus, 'm3u-url');
      expect(_keyboardOpen, isFalse);
    });

    testWidgets('OK edita, ATRÁS cierra y Listo se queda en el campo',
        (tester) async {
      await _pumpTv(tester, const NewM3uPlaylistScreen());
      await down(tester, times: 2);
      await ok(tester);
      expect(_keyboardOpen, isTrue);
      expect(_focusedRect().bottom, lessThan(540 - _keyboardHeight));
      await _systemBack(tester);
      expect(_keyboardOpen, isFalse);
      expect(_focus, 'm3u-url');
      await ok(tester);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(_keyboardOpen, isFalse);
      expect(_focus, 'm3u-url');
    });
  });

  group('Ajustes', () {
    Future<void> openSettings(WidgetTester tester) async {
      await _pumpTv(
        tester,
        ConfirmExitScope(
          child: Scaffold(
            body: ListView(children: const [GeneralSettingsWidget()]),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 600));
    }

    bool onField() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>() !=
        null;

    Future<void> downToField(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await down(tester);
        if (onField()) return;
      }
      fail('no se alcanzó ningún campo de texto');
    }

    testWidgets('la cruceta atraviesa los campos sin abrir el teclado',
        (tester) async {
      await openSettings(tester);
      final fields = <FocusNode>{};
      var last = FocusManager.instance.primaryFocus;
      for (var i = 0; i < 16; i++) {
        await down(tester);
        final now = FocusManager.instance.primaryFocus;
        expect(now, isNot(same(last)), reason: 'el foco quedó atrapado');
        expect(_keyboardOpen, isFalse);
        if (onField()) fields.add(now!);
        last = now;
      }
      expect(fields, hasLength(3),
          reason: 'token de TMDb, URL de XMLTV y clave de OpenSubtitles');
      // Y de vuelta.
      for (var i = 0; i < 12; i++) {
        await up(tester);
        expect(_keyboardOpen, isFalse);
      }
      expect(FocusManager.instance.primaryFocus, isNot(same(last)));
    });

    testWidgets('ATRÁS cierra el teclado sin preguntar si salir',
        (tester) async {
      await openSettings(tester);
      await downToField(tester);
      final field = FocusManager.instance.primaryFocus;
      await ok(tester);
      expect(_keyboardOpen, isTrue);

      await _systemBack(tester);
      expect(_keyboardOpen, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
      expect(FocusManager.instance.primaryFocus, same(field));

      // El siguiente ATRÁS sí es para la app.
      await _systemBack(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('con un diálogo abierto ATRÁS cierra teclado y luego diálogo',
        (tester) async {
      await openSettings(tester);
      final tile = find.text('Exportar listas y ajustes');
      final tiles = tile.evaluate().isNotEmpty
          ? tile
          : find.byIcon(Icons.upload_file);
      await tester.ensureVisible(tiles.first);
      await settle(tester);
      await tester.tap(tiles.first);
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(_keyboardOpen, isFalse);
      expect(onField(), isTrue);

      await ok(tester);
      expect(_keyboardOpen, isTrue);
      await _systemBack(tester);
      expect(_keyboardOpen, isFalse);
      expect(find.byType(AlertDialog), findsOneWidget);
      await _systemBack(tester);
      expect(find.byType(AlertDialog), findsNothing,
          reason: 'ni el diálogo ni la confirmación de salida');
    });
  });

  testWidgets('la salida no pregunta con un teclado ajeno abierto',
      (tester) async {
    await _pumpTv(
      tester,
      const ConfirmExitScope(
          child: Scaffold(body: TextField(autofocus: true))),
    );
    _setKeyboardInset(tester, _keyboardHeight);
    await tester.pump();
    await _systemBack(tester);
    expect(find.byType(AlertDialog), findsNothing);
    _setKeyboardInset(tester, 0);
    await tester.pump();
    await _systemBack(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets('en un teléfono el campo sigue editándose al enfocarlo',
      (tester) async {
    await setUpHarness(tv: false);
    await pumpScreen(tester, const NewXtreamCodePlaylistScreen(),
        size: phoneSize);
    expect(_keyboardOpen, isTrue);
  });
}

/// Hay un anillo de FocusHighlight pintado alrededor de [target].
bool _ringVisible(WidgetTester tester, Finder target) {
  final boxes = find.ancestor(of: target, matching: find.byType(DecoratedBox));
  return tester.widgetList<DecoratedBox>(boxes).any((b) {
    final d = b.decoration;
    return d is ShapeDecoration &&
        d.shape is OutlinedBorder &&
        (d.shape as OutlinedBorder).side.width == 3 &&
        (d.shape as OutlinedBorder).side.color.a > 0.9;
  });
}
