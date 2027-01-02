// Lo que solo se contesta delante de la TV no lo contesta el mando del móvil:
// con una confirmación del asistente, el PIN parental o una confirmación
// destructiva en pantalla, las teclas que llegan de fuera (`CastRemoteInput`,
// lo que el receptor hace con un `remoteKey`) no pulsan nada; las del mando
// físico, sí.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';
import 'package:rensi_iptv/widgets/tv_only_checks.dart';

import '../../screens/settings/settings_harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() async {
    await setUpHarness();
    TvOnlyPrompts.reset();
    // Lo que hace main.dart al arrancar.
    installTvOnlyChecks();
  });
  tearDown(() async {
    TvOnlyPrompts.reset();
    AppLock.set(false);
    await tearDownHarness();
  });

  var pressed = 0;

  /// Una pantalla con un botón enfocado: sirve de testigo de que las teclas
  /// del móvil SÍ llegan cuando no hay ninguna pregunta.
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

  /// El móvil emparejado: lo mismo que hace el receptor con cada `remoteKey`.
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

  testWidgets('confirmación del asistente: el móvil no pulsa «Sí» ni la '
      'cierra; el mando de la TV sí', (tester) async {
    final ctx = await mount(tester);
    await expectPhoneWorks(tester);
    final host = AssistantAppHost(() => ctx);
    addTearDown(host.dispose);

    bool? answer;
    unawaited(host
        .confirm(AssistantConfirm.clearFavorites)
        .then((v) => answer = v));
    await settle(tester);
    expect(TvOnlyPrompts.active, isTrue);

    // Intenta llegar a «Sí» y pulsarlo, y también cerrarla con ATRÁS.
    expect(await phone(tester, ['right', 'down', 'ok', 'back']),
        everyElement(isFalse));
    expect(answer, isNull, reason: 'la pregunta sigue abierta, sin respuesta');
    expect(pressed, 1, reason: 'tampoco pulsa lo que hay debajo');

    // El mando físico: hasta «Sí» y OK.
    await dpad(tester, LogicalKeyboardKey.arrowRight);
    await dpad(tester, LogicalKeyboardKey.select);
    expect(answer, isTrue);
    expect(TvOnlyPrompts.active, isFalse);
    await expectPhoneWorks(tester);
  });

  for (final who in ['la app', 'el asistente']) {
    testWidgets('PIN parental pedido por $who: el móvil no teclea ni acepta; '
        'el mando de la TV sí', (tester) async {
      final ctx = await mount(tester);
      await setPin(tester, '1234');
      final host = AssistantAppHost(() => ctx);
      addTearDown(host.dispose);

      bool? ok;
      unawaited((who == 'la app'
              ? showParentalPinDialog(ctx, always: true)
              : host.verifyPin())
          .then((v) => ok = v));
      await letDataIn(tester);
      expect(find.byType(TvPinPad), findsOneWidget);
      expect(TvOnlyPrompts.active, isTrue);

      expect(
          await phone(tester, ['ok', 'ok', 'right', 'ok', 'enter', 'back']),
          everyElement(isFalse));
      expect(await phone(tester, ['text'], text: '1234'), [false]);
      expect(ok, isNull);
      expect(find.byType(TvPinPad), findsOneWidget);

      // Si el móvil hubiera tecleado algo, este PIN ya no sería el correcto.
      await typePin(tester, '1234');
      expect(ok, isTrue);
      expect(TvOnlyPrompts.active, isFalse);
      await expectPhoneWorks(tester);
    });
  }

  testWidgets('confirmación destructiva de la app y «¿Recibir la '
      'configuración?»: solo con el mando de la TV', (tester) async {
    final ctx = await mount(tester);
    for (final destructive in [true, false]) {
      bool? answer;
      final asked = destructive
          ? showRensiDialog<bool>(ctx, title: '¿Borrar la lista?', actions: const [
              RensiDialogAction(label: 'Cancelar', value: false),
              // Con el foco ya en «Borrar»: al móvil le bastaría un OK.
              RensiDialogAction(
                  label: 'Borrar',
                  value: true,
                  autofocus: true,
                  style: RensiButtonStyle.destructive),
            ])
          : askReceiveConfig(Navigator.of(ctx, rootNavigator: true), 'móvil');
      unawaited(asked.then((v) => answer = v));
      await settle(tester);
      expect(TvOnlyPrompts.active, isTrue);
      expect(await phone(tester, ['right', 'down', 'ok', 'back']),
          everyElement(isFalse));
      expect(answer, isNull);
      if (!destructive) await dpad(tester, LogicalKeyboardKey.arrowRight);
      await dpad(tester, LogicalKeyboardKey.select);
      expect(answer, isTrue);
      expect(TvOnlyPrompts.active, isFalse);
    }
    await expectPhoneWorks(tester);
  });

  testWidgets('un aviso sin nada destructivo no es una pregunta solo-TV: el '
      'móvil lo cierra', (tester) async {
    final ctx = await mount(tester);
    String? answer;
    unawaited(showRensiDialog<String>(ctx, title: 'Hecho', actions: const [
      RensiDialogAction(label: 'Vale', value: 'vale'),
    ]).then((v) => answer = v));
    await settle(tester);
    expect(TvOnlyPrompts.active, isFalse);
    expect(await phone(tester, ['ok']), [true]);
    expect(answer, 'vale');
  });

  testWidgets('con la app cerrada por su PIN, el móvil no pulsa teclas',
      (tester) async {
    await mount(tester);
    AppLock.set(true);
    expect(await phone(tester, ['ok', 'back']), everyElement(isFalse));
    expect(pressed, 0);
    AppLock.set(false);
    await expectPhoneWorks(tester);
  });

  test('el arranque apunta las preguntas de la app, y repetirlo no duplica',
      () {
    TvOnlyPrompts.reset();
    installTvOnlyChecks();
    final n = TvOnlyPrompts.checks.length;
    expect(n, greaterThanOrEqualTo(3));
    installTvOnlyChecks();
    expect(TvOnlyPrompts.checks, hasLength(n));
    expect(File('lib/main.dart').readAsStringSync(),
        contains('installTvOnlyChecks();'));
  });

  test('toda tecla u orden del móvil pasa por CastRemoteInput, que es quien '
      'cede: nadie más inyecta teclas en la app', () {
    final injectors = <String>[];
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      if (RegExp(r'onKeyData\?*\.call|channelBuffers\.push|'
              r'userUpdateTextEditingValue')
          .hasMatch(src)) {
        injectors.add(f.path.replaceAll(r'\', '/'));
      }
    }
    expect(
        injectors.toSet(),
        {
          'lib/widgets/cast/cast_remote_input.dart',
          // El ATRÁS del mando físico que nadie consumió: no viene de fuera.
          'lib/input/remote_key_interceptor.dart',
        },
        reason: 'quien meta teclas o texto de fuera debe ceder ante '
            'TvOnlyPrompts.active, como CastRemoteInput.handle');
    expect(
        File('lib/widgets/cast/cast_remote_input.dart').readAsStringSync(),
        contains('if (TvOnlyPrompts.active) return false;'));
  });
}
