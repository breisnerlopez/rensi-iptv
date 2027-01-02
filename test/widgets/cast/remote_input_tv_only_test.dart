// Lo que solo se contesta delante de la TV no lo contesta el mando del móvil
// (Modo Mando): con la app cerrada con PIN, una confirmación destructiva o
// el PIN parental en pantalla, las teclas que llegan de fuera
// (`CastRemoteInput`) no pulsan ni escriben; las del mando físico, sí. En una
// zona delicada (listas y cuentas, aparatos, copia) el móvil solo pasa y sale.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';
import 'package:rensi_iptv/widgets/tv_only_guard.dart';

import '../../screens/settings/settings_harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    TvOnlyPrompts.reset();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    AppLock.set(false);
    await tearDownHarness();
  });

  var pressed = 0;

  Future<BuildContext> mount(WidgetTester tester) async {
    pressed = 0;
    late BuildContext ctx;
    await pumpTv(
      tester,
      Builder(builder: (c) {
        ctx = c;
        return Scaffold(
          body: Center(
            child: FilledButton(
                autofocus: true,
                onPressed: () => pressed++,
                child: const Text('fondo')),
          ),
        );
      }),
    );
    return ctx;
  }

  /// El móvil emparejado: lo mismo que hace el receptor con cada tecla.
  Future<List<bool>> phone(WidgetTester tester, List<String> keys,
      {String? text}) async {
    final out = <bool>[];
    for (final k in keys) {
      out.add(CastRemoteInput.handle(k, text: text));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await settle(tester);
    return out;
  }

  Future<void> expectPhoneWorks(WidgetTester tester) async {
    final before = pressed;
    expect(await phone(tester, ['ok']), [true]);
    expect(pressed, before + 1, reason: 'sin pregunta, el móvil maneja la TV');
  }

  testWidgets('la app cerrada con su PIN: ninguna tecla ni texto del móvil',
      (tester) async {
    await mount(tester);
    await expectPhoneWorks(tester);
    AppLock.set(true);
    expect(
        await phone(tester,
            ['ok', 'up', 'down', 'left', 'right', 'enter', 'back', 'menu']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: '1234'), [false]);
    expect(pressed, 1);
    AppLock.set(false);
    await expectPhoneWorks(tester);
  });

  testWidgets('confirmación destructiva: el móvil ni la acepta ni la cierra; '
      'el mando de la TV sí. Una pregunta normal sí la contesta',
      (tester) async {
    final ctx = await mount(tester);
    bool? answer;
    unawaited(
        showRensiDialog<bool>(ctx, title: '¿Borrar la lista?', actions: const [
      RensiDialogAction(label: 'Cancelar', value: false),
      // Con el foco ya en «Borrar»: al móvil le bastaría un OK.
      RensiDialogAction(
          label: 'Borrar',
          value: true,
          autofocus: true,
          style: RensiButtonStyle.destructive),
    ]).then((v) => answer = v));
    await settle(tester);
    expect(await phone(tester, ['ok', 'right', 'down', 'ok', 'enter', 'back']),
        everyElement(isFalse));
    expect(answer, isNull);
    await dpad(tester, LogicalKeyboardKey.select);
    expect(answer, isTrue);
    expect(RensiDestructivePrompts.open, isFalse);

    bool? plain;
    unawaited(
        showRensiDialog<bool>(ctx, title: '¿Seguir viendo?', actions: const [
      RensiDialogAction(label: 'Sí', value: true, autofocus: true),
      RensiDialogAction(label: 'No', value: false),
    ]).then((v) => plain = v));
    await settle(tester);
    expect(await phone(tester, ['ok']), [true]);
    expect(plain, isTrue);
  });

  testWidgets('PIN parental: el móvil no teclea, no acepta ni lo cierra; '
      'tampoco pone uno nuevo', (tester) async {
    final ctx = await mount(tester);
    await setPin(tester, '1234');
    bool? ok;
    unawaited(showParentalPinDialog(ctx, always: true).then((v) => ok = v));
    await letDataIn(tester);
    expect(find.byType(TvPinPad), findsOneWidget);
    expect(await phone(tester, ['ok', 'right', 'ok', 'enter', 'back']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: '1234'), [false]);
    expect(ok, isNull);
    // Si el móvil hubiera tecleado algo, este PIN ya no sería el correcto.
    await typePin(tester, '1234');
    expect(ok, isTrue);
    expect(TvOnlyPrompts.active, isFalse);

    String? pin = 'sin contestar';
    unawaited(showNewParentalPinDialog(ctx).then((v) => pin = v));
    await settle(tester);
    expect(await phone(tester, ['ok', 'ok', 'ok', 'ok', 'enter', 'back']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: '9999'), [false]);
    expect(pin, 'sin contestar');
    await systemBack(tester);
    await settle(tester);
    expect(pin, isNull);
    expect(TvOnlyPrompts.active, isFalse);
  });

  testWidgets('zona delicada (cuenta del proveedor, aparatos, copia): el '
      'móvil sube, baja y sale, pero no pulsa ni escribe', (tester) async {
    final ctx = await mount(tester);
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    var saved = 0;
    unawaited(Navigator.of(ctx).push(MaterialPageRoute<void>(
      builder: (_) => TvOnlyGuard(
        reason: 'cuenta del proveedor',
        child: Scaffold(
          body: Column(children: [
            TextField(autofocus: true, controller: typed),
            FilledButton(onPressed: () => saved++, child: const Text('Guardar')),
          ]),
        ),
      ),
    )));
    await settle(tester);
    expect(TvOnlyPrompts.navigable, isTrue);
    expect(await phone(tester, ['text'], text: 'http://otro-proveedor'),
        [false]);
    expect(typed.text, isEmpty, reason: 'no escribe otra cuenta');
    expect(await phone(tester, ['ok', 'enter', 'left', 'right', 'menu']),
        everyElement(isFalse));
    expect(saved, 0);
    for (final k in ['up', 'down', 'back']) {
      expect(CastRemoteInput.refuses(k), isFalse, reason: k);
    }
    expect(await phone(tester, ['back']), [true]);
    await systemBack(tester); // lo que el sistema hace con ese ATRÁS
    await settle(tester);
    expect(find.text('Guardar'), findsNothing);
    expect(TvOnlyPrompts.active, isFalse);
    await expectPhoneWorks(tester);
  });

  test('las pantallas delicadas llevan zona y las teclas del móvil solo '
      'entran por CastRemoteInput', () {
    for (final path in [
      'lib/screens/playlist_screen.dart',
      'lib/screens/playlist_type_screen.dart',
      'lib/screens/xtream-codes/new_xtream_code_playlist_screen.dart',
      'lib/screens/m3u/new_m3u_playlist_screen.dart',
      'lib/screens/backup/backup_widgets.dart',
      'lib/widgets/cast/cast_settings_section.dart',
    ]) {
      expect(File(path).readAsStringSync(), contains('TvOnlyGuard('),
          reason: path);
    }
    expect(File('lib/widgets/cast/cast_remote_input.dart').readAsStringSync(),
        contains('if (refuses(key)) return false;'));
    final runtime =
        File('lib/widgets/cast/cast_receiver_runtime.dart').readAsStringSync();
    expect(runtime.indexOf('if (await _appLocked()) return;'),
        inInclusiveRange(1, runtime.indexOf('CastRemoteInput.handle(')));
  });
}
