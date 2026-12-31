import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:rensi_iptv/design/design.dart' show RensiColors, RensiIcons;
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/playlist_form_support.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';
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

    testWidgets('Ver contraseña: solo con DERECHA y con la placa de foco',
        (tester) async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      expect(find.byTooltip('Pegar'), findsNothing,
          reason: 'en una TV no hay de dónde pegar');
      await down(tester);
      await right(tester);
      expect(_focus, 'xc-url', reason: 'el campo no tiene botones');

      await down(tester, times: 2);
      await right(tester);
      expect(_focus, 'xc-password-reveal');
      final reveal = find.byIcon(RensiIcons.show);
      final colors = RensiColors.of(tester.element(reveal));
      await tester.pumpAndSettle();
      expect(IconTheme.of(tester.element(reveal)).color, colors.onFocus);
      expect(
          tester
              .widgetList<Material>(
                  find.ancestor(of: reveal, matching: find.byType(Material)))
              .first
              .color,
          colors.focus);
      await ok(tester);
      expect(find.byIcon(RensiIcons.hide), findsOneWidget);
      await left(tester);
      expect(_focus, 'xc-password');

      // Desde el botón, arriba y abajo viajan como si se saliera del campo.
      await right(tester);
      await down(tester);
      expect(_focus, 'xc-submit');
    });

    testWidgets('la información no recibe el foco, y se lee desde Guardar',
        (tester) async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      await down(tester, times: 4);
      await tester.pumpAndSettle();
      expect(_focus, 'xc-submit');
      final info = tester.getRect(find.textContaining('se almacenan'));
      expect(info.bottom, lessThanOrEqualTo(540 - 27));
      await down(tester);
      expect(_focus, 'xc-submit');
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
          expect(rect.top, greaterThan(27), reason: _focus);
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
      expect(rect.top, greaterThan(27));
      expect(rect.bottom, lessThanOrEqualTo(540 - 27));
      expect(_ringVisible(tester, find.byType(FilledButton)), isTrue);

      await ok(tester);
      expect(_focus, 'xc-url', reason: 'el primer campo con error');
    });
  });

  group('Alta Xtream: envío y errores', () {
    tearDown(() => XtreamSignInCheck.debugGet = null);

    /// Rellena los campos como lo haría el teclado y deja el foco en Guardar.
    Future<void> fill(WidgetTester tester, {String url = 'tv.example:8080/'})
        async {
      await _pumpTv(tester, const NewXtreamCodePlaylistScreen());
      for (final text in [url, 'usuario', 'secreto']) {
        await down(tester);
        await ok(tester);
        tester.testTextInput.enterText(text);
        await _systemBack(tester);
      }
      await down(tester);
      expect(_focus, 'xc-submit');
    }

    void visible(WidgetTester tester, Finder finder) {
      expect(finder, findsOneWidget);
      final rect = tester.getRect(finder);
      expect(rect.top, greaterThan(27));
      expect(rect.bottom, lessThan(540 - 27));
    }

    for (final (name, body, code, field, message) in [
      ('contraseña mala', '{"user_info":{"auth":0}}', 200, 'xc-username',
        'rechazó'),
      ('403', '', 403, 'xc-username', 'rechazó'),
      ('cuenta caducada', '{"user_info":{"auth":1,"status":"Expired"}}', 200,
        'xc-username', 'caducado'),
      ('no es un panel', '<html>', 200, 'xc-url', 'no es un panel'),
    ]) {
      testWidgets('$name: mensaje en el campo culpable, con el foco',
          (tester) async {
        XtreamSignInCheck.debugGet = (_) async => http.Response(body, code);
        await fill(tester);
        await ok(tester);
        expect(_focus, field);
        visible(tester, find.textContaining(message));
        expect(_keyboardOpen, isFalse);

        // Las flechas salen de aquí, no de por donde se pasó antes de Guardar.
        await up(tester);
        expect(_focus, field == 'xc-url' ? 'xc-name' : 'xc-url');
        await down(tester);
        expect(_focus, field);

        // Corregirlo retira la queja.
        await ok(tester);
        tester.testTextInput.enterText('otro.example');
        await settle(tester);
        expect(find.textContaining(message), findsNothing);
      });
    }

    testWidgets('servidor inalcanzable y sin respuesta', (tester) async {
      XtreamSignInCheck.debugGet =
          (_) => throw const SocketException('no route');
      await fill(tester);
      await ok(tester);
      expect(_focus, 'xc-url');
      visible(tester, find.textContaining('No se puede conectar'));

      XtreamSignInCheck.debugGet = (_) => throw TimeoutException('t');
      await down(tester, times: 3);
      await ok(tester);
      expect(_focus, 'xc-url');
      visible(tester, find.textContaining('tardó demasiado'));
    });

    testWidgets('un error del servidor se ve y se puede enfocar',
        (tester) async {
      XtreamSignInCheck.debugGet = (_) async => http.Response('', 503);
      await fill(tester);
      await ok(tester);
      expect(_focus, 'xc-submit', reason: 'para reintentar');
      visible(tester, find.textContaining('503'));
      await down(tester);
      expect(focusedLabel(), 'Ocurrió un error');
      await up(tester);
      expect(_focus, 'xc-submit');
    });

    testWidgets('OK repetido mientras comprueba no lanza otra petición',
        (tester) async {
      final pending = Completer<http.Response>();
      final uris = <Uri>[];
      XtreamSignInCheck.debugGet = (uri) {
        uris.add(uri);
        return pending.future;
      };
      await fill(tester);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(uris, hasLength(1));
      expect(uris.single.toString(),
          startsWith('http://tv.example:8080/player_api.php?'),
          reason: 'sin esquema y con barra final también vale');
      expect(_focus, 'xc-submit', reason: 'no pierde el foco');
      expect(find.text('Comprobando el servidor…'), findsOneWidget);
      pending.complete(http.Response('', 500));
      await settle(tester);
      expect(find.text('Comprobando el servidor…'), findsNothing);
    });

    testWidgets('nombre repetido: lo dice en el nombre', (tester) async {
      XtreamSignInCheck.debugGet = (_) async =>
          http.Response('{"user_info":{"auth":1,"status":"Active"}}', 200);
      await fill(tester);
      final context = tester.element(find.byType(NewXtreamCodePlaylistScreen));
      final controller = context.read<PlaylistController>();
      await tester.runAsync(() => controller.createPlaylist(
          name: 'Lista 1', type: PlaylistType.m3u, url: 'http://a.b'));
      await settle(tester);
      await ok(tester);
      expect(_focus, 'xc-name');
      visible(tester, find.text('Ya existe una lista con este nombre'));
      expect(controller.error, isNull,
          reason: 'si queda ahí, sustituye a la pantalla de listas');
    });

    test('el nombre propuesto no choca con los existentes', () {
      Playlist named(String name) => Playlist(
          id: name,
          name: name,
          type: PlaylistType.m3u,
          createdAt: DateTime(2026));
      expect(suggestPlaylistName('Playlist-', []), 'Playlist-1');
      expect(
          suggestPlaylistName(
              'Playlist-', [named('playlist-1'), named('Playlist-2')]),
          'Playlist-3');
    });
  });

  group('Formulario M3U', () {
    testWidgets('origen archivo: Crear sin archivo lleva al selector',
        (tester) async {
      await _pumpTv(tester, const NewM3uPlaylistScreen());
      await down(tester);
      await right(tester);
      expect(focusedLabel(), 'Archivo');
      await ok(tester);
      await down(tester);
      expect(_focus, 'm3u-file');
      await down(tester);
      expect(_focus, 'm3u-submit');
      await ok(tester);
      expect(_focus, 'm3u-file');
      await up(tester, times: 2);
      expect(_focus, 'm3u-name');
      expect(tester.takeException(), isNull);
    });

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
      // El PIN ya se teclea en un panel propio: el diálogo con campo de texto que
      // queda en Ajustes es el de la copia de seguridad.
      await _pumpTv(
        tester,
        ConfirmExitScope(
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                autofocus: true,
                onPressed: () => askBackupUrl(context),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await ok(tester);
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
