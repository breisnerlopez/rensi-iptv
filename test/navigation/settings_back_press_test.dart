import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/remote_key_interceptor.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';

import '../input/support.dart' show RemoteButton;
import '../screens/settings/settings_harness.dart'
    show enterSection, downTo, focusedLabel, letDataIn;
import 'nav_harness.dart';

/// ATRÁS con la duración de un dedo: entre bajar y soltar la tecla da tiempo a
/// que el foco cambie de sitio. Cada pulsación retrocede UN nivel.
void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    RemoteKeyInterceptor.instance.install();
  });
  tearDown(() async {
    RemoteKeyInterceptor.instance.uninstall();
    await tearDownHarness();
  });

  /// Como Android: lo que Flutter no consume al soltar se vuelve un ATRÁS de
  /// ruta. Con [echo] (Android 16) llega aunque lo haya consumido.
  Future<void> press(WidgetTester tester,
      {bool echo = false, int ms = 100}) async {
    final back = RemoteButton.of(RemoteKeys.back)..down();
    await tester.pump(Duration(milliseconds: ms));
    await tester.pump();
    final used = back.up();
    if (!used || echo) await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> open(WidgetTester tester, String section, String row) async {
    await pumpAt(
      tester,
      HomeShell(
        playlist: fakePlaylist,
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: () {},
        pageBuilder: (_, s) =>
            s == AppSection.settings ? const SettingsScreen() : const SizedBox(),
      ),
      tv960,
    );
    shell(tester).goTo(AppSection.settings);
    await letDataIn(tester);
    if (!(focusedKey() ?? '').startsWith('f:ajustes:')) {
      await key(tester, kRight);
    }
    await enterSection(tester, section);
    await downTo(tester, row);
  }

  bool inIndex() => (focusedKey() ?? '').startsWith('f:ajustes:indice:');
  bool inRail() => !(focusedKey() ?? '').startsWith('f:ajustes:');

  for (final echo in [false, true]) {
    final how = echo ? 'con eco del sistema' : 'sin eco';
    for (final (kind, section, row) in [
      ('interruptor', 'Apariencia', 'Reducir animaciones'),
      ('selector', 'Apariencia', 'Tamaño del texto'),
      ('deslizador', 'Audio y subtítulos', 'Tamaño de la letra'),
      ('tarjeta', 'Ayuda y acerca de', 'Diagnóstico'),
      ('subpantalla', 'Ayuda y acerca de', 'Acerca de Rensi y licencias'),
    ]) {
      testWidgets('$kind ($how): fila → índice → raíl → salir', (tester) async {
        final exits = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform, (call) async {
          if (call.method == 'SystemNavigator.pop') exits.add(call.method);
          return null;
        });
        await open(tester, section, row);
        for (final ms in [80, 120]) {
          await press(tester, echo: echo, ms: ms);
          expect(inIndex(), isTrue, reason: '$ms ms: ${focusedKey()}');
          await key(tester, kRight);
          expect(focusedLabel(), row);
        }
        await press(tester, echo: echo);
        expect(inIndex(), isTrue, reason: '${focusedKey()}');
        await press(tester, echo: echo);
        expect(inRail(), isTrue, reason: '${focusedKey()}');
        expect(exits, isEmpty);
        await press(tester, echo: echo); // «pulsa otra vez para salir»
        expect(exits, isEmpty);
        await press(tester, echo: echo);
        expect(exits, hasLength(1));
      });
    }

    for (final (kind, section, row) in [
      ('las opciones de un selector', 'Apariencia', 'Tamaño del texto'),
      ('una subpantalla', 'Ayuda y acerca de', 'Acerca de Rensi y licencias'),
      ('una subpantalla de tarjeta', 'Ayuda y acerca de', 'Diagnóstico'),
      ('un diálogo', 'Audio y subtítulos', 'Volver al aspecto original'),
    ]) {
      testWidgets('ATRÁS dentro de $kind ($how) vuelve a su fila y ahí se queda',
          (tester) async {
        await open(tester, section, row);
        await key(tester, kOk);
        await letDataIn(tester);
        await press(tester, echo: echo);
        await letDataIn(tester);
        expect(focusedLabel(), row);
        await press(tester, echo: echo);
        expect(inIndex(), isTrue, reason: '${focusedKey()}');
      });
    }
  }
}
