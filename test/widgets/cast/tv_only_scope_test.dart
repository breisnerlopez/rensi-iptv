// Lo que decide quién entra y qué puede es solo de quien está delante de la
// TV: «Conectar el móvil» entera y la sección de Ajustes › Enviar a la TV.
// Mientras están en pantalla, las teclas y el texto del móvil contestan busy.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/devices/conectar_movil_screen.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/companion_commands.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:rensi_iptv/widgets/cast/cast_settings_section.dart';
import 'package:rensi_iptv/widgets/cast/tv_only_scope.dart';

import '../../integration/harness.dart';
import '../../services/commands/areas/companion_fakes.dart';

const _phone = CommandContext(
    role: CommandRole.device, face: CommandFace.app, deviceName: 'Pixel');
const _web = CommandContext(role: CommandRole.web, face: CommandFace.web);

void main() {
  late AppCommands registry;

  setUp(() async {
    await setUpHarness(prefs: {'companion_control': true});
    registry = AppCommands()..registerAll(FakeTv().commands);
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    RemoteTextTargets.reset();
    await tearDownHarness();
  });

  Future<Map<String, dynamic>> key(CommandContext who) async =>
      (await registry.dispatch(who, NavCommands.key, {'key': 'ok'})).toJson();

  Future<void> expectBusy(String where) async {
    expect(TvOnlyPrompts.active, isTrue, reason: where);
    for (final who in [_phone, _web]) {
      expect(await key(who), {'ok': false, 'e': 'busy'}, reason: where);
      final typed = (await registry
              .dispatch(who, TextCommands.set, {'value': 'x'}))
          .toJson();
      expect(typed['ok'], isFalse, reason: where);
    }
  }

  testWidgets('«Conectar el móvil» abierta: el móvil y la página no la '
      'manejan; al salir vuelven a poder', (tester) async {
    final tv = CastReceiverRuntime(
        navigator: () => null, advertise: false, useTls: false);
    await pumpScreen(tester, ConectarMovilScreen(runtime: tv));
    await expectBusy('conectar el móvil');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(TvOnlyPrompts.active, isFalse);
    expect((await key(_phone))['e'], isNot('busy'));
  });

  testWidgets('Ajustes › Enviar a la TV (interruptores de recibir y de '
      'enviar, entrada a «Conectar el móvil»): tampoco', (tester) async {
    final tv = CastReceiverRuntime(
        navigator: () => null, advertise: false, useTls: false);
    await pumpScreen(
        tester,
        Scaffold(
            body: SingleChildScrollView(
                child: CastSettingsSection(runtime: tv))));
    expect(find.byKey(const ValueKey('cast_connect_phone')), findsOneWidget);
    await expectBusy('ajustes › enviar a la tv');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(TvOnlyPrompts.active, isFalse);
  });

  testWidgets('la marca dura lo que dura la pantalla, también con algo '
      'abierto encima', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await pumpScreen(
        tester,
        Navigator(
            key: nav,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const TvOnlyScope(
                    reason: 'prueba', child: Scaffold(body: Text('dentro'))))));
    expect(TvOnlyPrompts.active, isTrue);
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('encima'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(TvOnlyPrompts.active, isTrue, reason: 'sigue debajo');
  });
}
