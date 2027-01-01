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

  testWidgets('cuenta lo que se ve, no lo que está montado: con otra '
      'pantalla encima no; con un emergente suyo encima sí', (tester) async {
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
        builder: (_) => const Scaffold(body: Text('otra pantalla'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(TvOnlyPrompts.active, isFalse, reason: 'ya no es lo que se ve');
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(TvOnlyPrompts.active, isTrue);
    showDialog<void>(
        context: nav.currentContext!,
        builder: (_) => const AlertDialog(title: Text('¿Olvidar?')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(TvOnlyPrompts.active, isTrue, reason: 'su diálogo sigue siendo suyo');
  });

  testWidgets('Ajustes sigue montado al salir a Inicio (sección del armazón '
      'que recuerda su última categoría): entrar en Enviar a la TV, salir a '
      'Inicio, y las teclas del móvil funcionan', (tester) async {
    final tv = CastReceiverRuntime(
        navigator: () => null, advertise: false, useTls: false);
    final section = ValueNotifier(1);
    final home = FocusNode(), index = FocusNode();
    addTearDown(home.dispose);
    addTearDown(index.dispose);
    await pumpScreen(
        tester,
        Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: section,
            builder: (_, shown, __) => IndexedStack(index: shown, children: [
              Center(
                  child: TextButton(
                      focusNode: home,
                      onPressed: () {},
                      child: const Text('INICIO'))),
              // Ajustes: índice de categorías a un lado, su panel al otro.
              Row(children: [
                TextButton(
                    focusNode: index,
                    onPressed: () {},
                    child: const Text('Enviar a la TV')),
                Expanded(
                    child: SingleChildScrollView(
                        child: CastSettingsSection(runtime: tv))),
              ]),
            ]),
          ),
        ));
    // Con la categoría solo resaltada en el índice aún no es «dentro».
    index.requestFocus();
    await tester.pump();
    expect(TvOnlyPrompts.active, isFalse, reason: 'foco en el índice');
    expect((await key(_phone))['e'], isNot('busy'));
    // Dentro del panel: solo delante de la TV.
    Focus.of(tester.element(find.byKey(const ValueKey('cast_receive'))))
        .traversalDescendants
        .first
        .requestFocus();
    await tester.pump();
    await expectBusy('dentro del panel');
    // Se sale a Inicio: Ajustes sigue montado, oculto.
    section.value = 0;
    home.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CastSettingsSection, skipOffstage: false),
        findsOneWidget,
        reason: 'sigue montado');
    expect(TvOnlyPrompts.active, isFalse);
    for (final who in [_phone, _web]) {
      expect((await key(who))['e'], isNot('busy'));
    }
  });
}
