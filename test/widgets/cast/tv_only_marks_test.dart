// «Conectar el móvil» es solo de quien está delante de la TV: ahí se decide
// quién entra (interruptores), qué puede cada aparato y a quién se olvida.
// Con la pantalla de verdad: las teclas de fuera no entran (ni con su panel
// de permisos o su confirmación abiertos), «atrás» sí, y al salir vuelven.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/screens/devices/conectar_movil_screen.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';

import '../../integration/harness.dart';

NavigatorState _nav(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// Lo que contestaría una tecla de fuera ahora mismo (true = `busy`).
bool _keyBlocked({bool back = false}) =>
    TvOnlyPrompts.active || TvOnlyScreens.blocksKey(back: back);

void main() {
  setUp(() async {
    await setUpHarness(prefs: {'companion_control': true});
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    TvOnlyScreens.reset();
    await tearDownHarness();
  });

  testWidgets('abierta: teclas y texto de fuera no; «atrás» sí; al salir, '
      'todo vuelve', (tester) async {
    final tv = CastReceiverRuntime(
        navigator: () => null, advertise: false, useTls: false);
    final nav = GlobalKey<NavigatorState>();
    await pumpScreen(
        tester,
        Navigator(
            key: nav,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('AJUSTES')))));
    expect(_keyBlocked(), isFalse);
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => ConectarMovilScreen(runtime: tv)));
    await settle(tester);
    expect(TvOnlyScreens.reasons, ['conectar-movil']);
    expect(_keyBlocked(), isTrue);
    expect(TvOnlyScreens.blocksText, isTrue);
    expect(_keyBlocked(back: true), isFalse, reason: '«atrás» siempre pasa');
    nav.currentState!.pop();
    await settle(tester);
    expect(find.text('AJUSTES'), findsOneWidget);
    expect(_keyBlocked(), isFalse);
    expect(TvOnlyScreens.active, isFalse);
  });

  testWidgets('con el panel de un aparato (permisos, «Olvidar») y con su '
      'confirmación abiertos, las teclas de fuera siguen sin entrar',
      (tester) async {
    final tv = CastReceiverRuntime(
        navigator: () => null, advertise: false, useTls: false);
    tv.sessions.load([
      HubSession(
          token: 'pase-1',
          pairedAt: DateTime(2026, 12, 1),
          name: 'Pixel de Ana',
          deviceId: 'movil-ana'),
    ]);
    await pumpScreen(tester, ConectarMovilScreen(runtime: tv));
    TvOnlyPrompts.checks.add(() => tvDialogOnTop(_nav(tester)));
    expect(find.text('Pixel de Ana'), findsOneWidget);
    await down(tester);
    await ok(tester);
    await settle(tester);
    expect(find.text('Manejar esta tele'), findsOneWidget);
    expect(_keyBlocked(), isTrue, reason: 'panel de permisos');
    for (var i = 0; i < 3; i++) {
      await down(tester);
    }
    await ok(tester);
    await settle(tester);
    expect(find.textContaining('¿Olvidar'), findsOneWidget);
    expect(_keyBlocked(), isTrue, reason: 'confirmación de «Olvidar»');
    expect(_keyBlocked(back: true), isTrue,
        reason: 'una pregunta no se contesta desde fuera, ni con «atrás»');
    await dpad(tester, LogicalKeyboardKey.escape);
    await settle(tester);
    expect(tv.sessions.all, hasLength(1), reason: 'no se olvidó nada');
  });
}
