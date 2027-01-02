// Con el armazón de verdad: Ajustes sigue montado al salir a Inicio y su
// panel recuerda el último apartado. Entrar en Ajustes › Enviar a la TV deja
// las teclas de fuera sin efecto solo mientras se está dentro; al salir a
// Inicio vuelven a funcionar.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';

import '../screens/settings/settings_harness.dart'
    show enterSection, downTo, letDataIn;
import 'nav_harness.dart';

/// Lo que contestaría una tecla de fuera ahora mismo (true = `busy`).
bool _blocked({bool back = false}) =>
    TvOnlyPrompts.active || TvOnlyScreens.blocksKey(back: back);

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
    await tearDownHarness();
  });

  testWidgets('entrar en Ajustes › Enviar a la TV, salir a Inicio: las teclas '
      'del móvil funcionan, con Ajustes aún montado', (tester) async {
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
    expect(_blocked(), isFalse, reason: 'Inicio');
    shell(tester).goTo(AppSection.settings);
    await letDataIn(tester);
    if (!(focusedKey() ?? '').startsWith('f:ajustes:')) {
      await key(tester, kRight);
    }
    await enterSection(tester, 'Enviar a la TV');
    await downTo(tester, 'Conectar el móvil');
    expect(_blocked(), isTrue, reason: 'dentro de Enviar a la TV');
    expect(_blocked(back: true), isFalse, reason: '«atrás» siempre pasa');

    shell(tester).goTo(AppSection.home);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(SettingsScreen, skipOffstage: false), findsOneWidget,
        reason: 'Ajustes sigue montado');
    expect(_blocked(), isFalse, reason: 'de vuelta en Inicio');
    expect(_blocked(back: true), isFalse);
  });
}
