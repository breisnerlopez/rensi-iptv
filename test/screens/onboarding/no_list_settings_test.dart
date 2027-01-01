// Sin ninguna lista guardada no hay raíl: Ajustes y «Restaurar una copia»
// tienen que estar a mano, en la TV y en el teléfono.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiDisplay;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';

import '../settings/settings_harness.dart' hide systemBack;
import 'support.dart';

const _menu = LogicalKeyboardKey.contextMenu;

Future<void> _sent(WidgetTester tester) => tester.runAsync(
  () => WatchHistoryService().saveWatchHistory(
    WatchHistory(
      playlistId: '__cast__:movil-1',
      contentType: ContentType.vod,
      streamId: '77',
      lastWatched: DateTime(2030),
      title: 'Enviada',
    ),
  ),
);

Future<void> _start(
  WidgetTester tester, {
  bool tv = true,
  Locale locale = const Locale('es'),
}) async {
  await tester.runAsync(() => UserPreferences.setWelcomeDone(true));
  await pumpOn(tester, const AppInitializerScreen(), tv: tv, locale: locale);
  await real(tester);
}

Future<void> _backTo(WidgetTester tester, String key) async {
  await systemBack(tester);
  await real(tester);
  expect(find.byType(SettingsScreen), findsNothing);
  expect(focusKey(), key);
}

void main() {
  setUpAll(loadFonts);
  tearDown(() {
    ParentalService.instance.relock();
    return tearDownHarness();
  });

  group('TV', () {
    setUp(() async {
      await setUpHarness();
      AppState.currentPlaylist = null;
    });

    testWidgets('Ajustes: con la cruceta, con MENU, y ATRÁS vuelve', (
      tester,
    ) async {
      await _start(tester);
      expect(focusKey(), 'bienvenida:telefono');
      await down(tester, times: 3);
      expect(focusKey(), 'bienvenida:ajustes');
      expectFocusVisible(tester);
      await ok(tester);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expectFocused();
      await _backTo(tester, 'bienvenida:ajustes');

      await up(tester, times: 2);
      expect(focusKey(), 'bienvenida:restaurar');
      await dpad(tester, _menu);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _backTo(tester, 'bienvenida:restaurar');
      await ok(tester);
      await real(tester);
      expect(find.byType(RestoreScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MENU vale también en las preguntas del primer arranque', (
      tester,
    ) async {
      await pumpOn(tester, const AppInitializerScreen(), tv: true);
      await real(tester);
      final before = focusKey();
      await dpad(tester, _menu);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _backTo(tester, before!);
    });

    testWidgets('primer arranque: al volver de Ajustes, el foco sigue en su fila', (
      tester,
    ) async {
      await pumpOn(tester, const AppInitializerScreen(), tv: true);
      await real(tester);
      for (var i = 0; i < 3; i++) {
        await ok(tester);
        await real(tester);
      }
      expect(focusKey(), 'bienvenida:telefono');
      await down(tester, times: 3);
      for (var i = 0; i < 2; i++) {
        await ok(tester);
        await real(tester);
        expect(find.byType(SettingsScreen), findsOneWidget);
        await _backTo(tester, 'bienvenida:ajustes');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('las explicaciones de la bienvenida se leen enteras', (
      tester,
    ) async {
      addTearDown(RensiDisplay.instance.debugSet);
      final cut = <String>[];
      for (final locale in AppLocalizations.supportedLocales) {
        for (final scale in [1.0, 1.3]) {
          RensiDisplay.instance.debugSet(tvTextScale: scale);
          await pumpOn(
            tester,
            WelcomeScreen(key: ValueKey('$locale$scale'), onlySource: true),
            tv: true,
            locale: locale,
          );
          await real(tester);
          for (final id in ['telefono', 'restaurar', 'escribir', 'ajustes']) {
            for (final p in tester.renderObjectList<RenderParagraph>(
              find.descendant(
                of: find.byKey(ValueKey('f:bienvenida:$id')),
                matching: find.byType(RichText),
              ),
            )) {
              if (p.didExceedMaxLines) {
                cut.add('$locale $scale: ${p.text.toPlainText()}');
              }
            }
          }
        }
      }
      expect(cut, isEmpty);
    });

    testWidgets('con envíos: siguen ahí, y arriba añadir, restaurar y Ajustes', (
      tester,
    ) async {
      await _sent(tester);
      await _start(tester);
      expect(focusKey(), 'continue_all:77');
      await up(tester);
      expect(focusKey(), 'enviado:lista');
      await right(tester);
      expect(focusKey(), 'enviado:restaurar');
      await ok(tester);
      await real(tester);
      expect(find.byType(RestoreScreen), findsOneWidget);
      await systemBack(tester);
      await right(tester);
      expect(focusKey(), 'enviado:ajustes');
      expectFocusVisible(tester);
      await ok(tester);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _backTo(tester, 'enviado:ajustes');

      // En una tarjeta MENU ya servía para quitarla: ofrece las dos cosas.
      await down(tester);
      expect(focusKey(), 'continue_all:77');
      await dpad(tester, _menu);
      await settle(tester);
      expect(find.text('Quitar del historial'), findsOneWidget);
      expect(focusedLabel(), 'Ajustes');
      await ok(tester);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _backTo(tester, 'continue_all:77');
      expect(tester.takeException(), isNull);
    });

    testWidgets('cada sección de Ajustes se abre sin lista', (tester) async {
      for (final c in SettingsCategory.values) {
        await pumpOn(
          tester,
          SettingsScreen(key: ValueKey(c), initial: c),
          tv: true,
        );
        await real(tester, times: 4);
        expect(tester.takeException(), isNull, reason: c.name);
        expectFocused();
        await right(tester);
        await down(tester, times: 12);
        expect(tester.takeException(), isNull, reason: c.name);
      }
    });

    testWidgets('«Mis listas» desde Ajustes: ATRÁS vuelve a Ajustes', (
      tester,
    ) async {
      await _start(tester);
      await dpad(tester, _menu);
      await real(tester);
      await right(tester);
      await ok(tester);
      await real(tester);
      expect(find.byType(PlaylistScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('f:listas:ajustes')), findsNothing);
      expect(focusKey(), 'listas:crear');
      await systemBack(tester);
      await real(tester);
      expect(find.byType(PlaylistScreen), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('con listas y ninguna abierta también se llega a Ajustes', (
      tester,
    ) async {
      await tester.runAsync(
        () => PlaylistService.savePlaylist(
          Playlist(
            id: 'p1',
            name: 'Casa',
            type: PlaylistType.m3u,
            url: 'http://127.0.0.1:9/l.m3u',
            createdAt: DateTime(2026),
          ),
        ),
      );
      await _start(tester);
      expect(find.byType(PlaylistScreen), findsOneWidget);
      await up(tester);
      await right(tester, times: 3);
      expect(focusKey(), 'listas:ajustes');
      await ok(tester);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('borrar la última lista lleva a la portada sin listas', (
      tester,
    ) async {
      await seedSource(tester);
      await pumpOn(tester, const SettingsScreen(), tv: true);
      await real(tester);
      await right(tester);
      await ok(tester);
      await real(tester);
      expect(focusKey(), startsWith('listas:'));
      await dpad(tester, _menu);
      await settle(tester);
      await downTo(tester, 'Eliminar');
      await ok(tester);
      await settle(tester);
      await tester.tap(find.text('Eliminar').last);
      await real(tester);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(AppState.currentPlaylist, isNull);
      expect(focusKey(), 'bienvenida:telefono');
      await dpad(tester, _menu);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 6)); // el aviso
      expect(tester.takeException(), isNull);
    });

    testWidgets('con PIN: Ajustes y las listas lo piden', (tester) async {
      await setPin(tester, '1234');
      await tester.runAsync(
        () => parentalScopePref.write(['settings', 'sources']),
      );
      await _start(tester);
      await down(tester, times: 2);
      await ok(tester);
      await letDataIn(tester);
      expect(find.byType(TvPinPad), findsOneWidget);
      await systemBack(tester);
      expect(find.byType(PlaylistTypeScreen), findsNothing);
      expect(focusKey(), 'bienvenida:escribir');

      await dpad(tester, _menu);
      await real(tester);
      expect(focusedLabel(), 'Poner el PIN');
      await ok(tester);
      await letDataIn(tester);
      await typePin(tester, '1234');
      expect(find.byType(TvPinPad), findsNothing);
      expect(find.text('Copia de seguridad'), findsWidgets);
      expectFocused();
      await _backTo(tester, 'bienvenida:escribir');
    });

    testWidgets('con la app bloqueada: PIN, y después el mando manda', (
      tester,
    ) async {
      await setPin(tester, '1234');
      await tester.runAsync(() async {
        await parentalScopePref.write(['app']);
        await UserPreferences.setWelcomeDone(true);
      });
      addTearDown(() => AppLock.set(false));
      await _pumpFramed(tester);
      await real(tester);
      expect(find.byType(ParentalLockScreen), findsOneWidget);
      // MENU no se salta el bloqueo.
      await dpad(tester, _menu);
      await real(tester);
      expect(find.byType(SettingsScreen), findsNothing);
      await typePin(tester, '1234');
      await real(tester);
      expect(find.byType(ParentalLockScreen), findsNothing);
      expect(focusKey(), 'bienvenida:telefono');
      await dpad(tester, _menu);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Teléfono', () {
    setUp(() async {
      await setUpHarness(tv: false);
      AppState.currentPlaylist = null;
    });

    testWidgets('Ajustes y restaurar se tocan, y MENU de un teclado vale', (
      tester,
    ) async {
      await _start(tester, tv: false);
      final row = find.byKey(const ValueKey('f:bienvenida:ajustes'));
      await tester.ensureVisible(row);
      await tester.tap(row);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await systemBack(tester);
      await real(tester);
      await dpad(tester, _menu);
      await real(tester);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await systemBack(tester);
      await real(tester);
      final restore = find.byKey(const ValueKey('f:bienvenida:restaurar'));
      await tester.ensureVisible(restore);
      await tester.tap(restore);
      await real(tester);
      expect(find.byType(RestoreScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Mis listas» vacía: engranaje, Ajustes y restaurar directo', (
      tester,
    ) async {
      await pumpOn(tester, const PlaylistScreen(), tv: false);
      await real(tester);
      for (final k in ['f:listas:engranaje', 'f:listas:ajustes']) {
        await tester.ensureVisible(find.byKey(ValueKey(k)));
        await tester.tap(find.byKey(ValueKey(k)));
        await real(tester);
        expect(find.byType(SettingsScreen), findsOneWidget, reason: k);
        await systemBack(tester);
        await real(tester);
      }
      await tester.ensureVisible(
        find.byKey(const ValueKey('f:listas:restaurar')),
      );
      await tester.tap(find.byKey(const ValueKey('f:listas:restaurar')));
      await real(tester);
      expect(find.byType(RestoreScreen), findsOneWidget);
    });
  });

  for (final code in ['de', 'ru', 'ar', 'hi', 'tr']) {
    testWidgets('lo enviado, sin desbordes en $code', (tester) async {
      await setUpHarness();
      AppState.currentPlaylist = null;
      await _sent(tester);
      await _start(tester, locale: Locale(code));
      expect(focusKey(), 'continue_all:77');
      expectFocusVisible(tester);
      expect(tester.takeException(), isNull);
    });
  }
}

/// Como en `main.dart`: el marco del bloqueo envuelve al navegador.
Future<void> _pumpFramed(WidgetTester tester) => pumpOn(
  tester,
  SettingsAppFrame(
    child: Navigator(
      key: appNavigatorKey,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) => const AppInitializerScreen(),
      ),
    ),
  ),
  tv: true,
);
