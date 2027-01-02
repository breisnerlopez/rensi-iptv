// Lo que solo se contesta delante de la TV no lo contesta el mando del móvil:
// con una confirmación del asistente, el PIN parental (lo pida quien lo pida),
// una confirmación destructiva (la abra quien la abra) o la app cerrada, las teclas que llegan de fuera (`CastRemoteInput`,
// lo que el receptor hace con un `remoteKey`) no pulsan nada; las del mando
// físico, sí.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:rensi_iptv/widgets/cast/cast_tv_overlays.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_pin_pad.dart';
import 'package:rensi_iptv/widgets/tv_only_checks.dart';
import 'package:rensi_iptv/widgets/tv_only_guard.dart';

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

  for (final who in ['el asistente', 'una orden del asistente']) {
    testWidgets('PIN parental pedido por $who: el móvil no teclea ni acepta; '
        'el mando de la TV sí', (tester) async {
      final ctx = await mount(tester);
      await setPin(tester, '1234');
      final host = AssistantAppHost(() => ctx);
      addTearDown(host.dispose);

      bool? ok;
      unawaited((who == 'el asistente'
              ? host.verifyPin()
              // El PIN de la app (un título protegido) abierto por una orden.
              : TvOnlyPrompts.originate(
                  () => showParentalPinDialog(ctx, always: true)))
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

  testWidgets('PIN parental que pide la app por su cuenta (lo abrió quien '
      'maneja la TV, también con el móvil): el móvil no teclea, no acepta ni '
      'lo cierra; el mando de la TV sí', (tester) async {
    final ctx = await mount(tester);
    await setPin(tester, '1234');
    bool? ok;
    unawaited(showParentalPinDialog(ctx, always: true).then((v) => ok = v));
    await letDataIn(tester);
    expect(find.byType(TvPinPad), findsOneWidget);
    expect(TvOnlyPrompts.active, isTrue, reason: 'el PIN es solo-TV siempre');
    CastRemoteInput.debugForgetNotice();
    expect(CastRemoteInput.owesBusyNotice(), isTrue);
    expect(await phone(tester, ['ok', 'right', 'ok', 'enter', 'back']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: '1234'), [false]);
    expect(ok, isNull);
    expect(find.byType(TvPinPad), findsOneWidget);
    expect(pressed, 0);
    await typePin(tester, '1234');
    expect(ok, isTrue);
    expect(TvOnlyPrompts.active, isFalse);
    await expectPhoneWorks(tester);
  });

  testWidgets('poner un PIN nuevo: el móvil no lo escribe (dejaría fuera al '
      'dueño)', (tester) async {
    final ctx = await mount(tester);
    String? pin = 'sin contestar';
    unawaited(showNewParentalPinDialog(ctx).then((v) => pin = v));
    await settle(tester);
    expect(TvOnlyPrompts.active, isTrue);
    expect(await phone(tester, ['ok', 'ok', 'ok', 'ok', 'enter', 'back']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: '9999'), [false]);
    expect(pin, 'sin contestar');
    await systemBack(tester);
    await settle(tester);
    expect(pin, isNull);
    expect(TvOnlyPrompts.active, isFalse);
  });

  testWidgets('confirmación destructiva: ni la que abre la app, ni la de una '
      'orden del asistente, ni «¿Recibir la configuración?» las acepta el '
      'móvil; solo el mando de la TV', (tester) async {
    final ctx = await mount(tester);
    Future<bool?> delete() =>
        showRensiDialog<bool>(ctx, title: '¿Borrar la lista?', actions: const [
          RensiDialogAction(label: 'Cancelar', value: false),
          // Con el foco ya en «Borrar»: al móvil le bastaría un OK.
          RensiDialogAction(
              label: 'Borrar',
              value: true,
              autofocus: true,
              style: RensiButtonStyle.destructive),
        ]);

    for (final which in ['app', 'orden', 'configuración']) {
      bool? answer;
      final asked = switch (which) {
        'app' => delete(),
        'orden' => TvOnlyPrompts.originate(delete),
        _ => askReceiveConfig(Navigator.of(ctx, rootNavigator: true), 'móvil'),
      };
      unawaited(asked.then((v) => answer = v));
      await settle(tester);
      expect(TvOnlyPrompts.active, isTrue, reason: which);
      expect(await phone(tester, ['ok', 'right', 'down', 'ok', 'enter', 'back']),
          everyElement(isFalse),
          reason: which);
      expect(answer, isNull, reason: which);
      if (which == 'configuración') {
        await dpad(tester, LogicalKeyboardKey.arrowRight);
      }
      await dpad(tester, LogicalKeyboardKey.select);
      expect(answer, isTrue, reason: which);
      expect(TvOnlyPrompts.active, isFalse);
    }
    await expectPhoneWorks(tester);

    // Una pregunta sin nada que borrar la sigue contestando el móvil.
    bool? plain;
    unawaited(showRensiDialog<bool>(ctx, title: '¿Seguir viendo?', actions: const [
      RensiDialogAction(label: 'Sí', value: true, autofocus: true),
      RensiDialogAction(label: 'No', value: false),
    ]).then((v) => plain = v));
    await settle(tester);
    expect(TvOnlyPrompts.active, isFalse);
    expect(await phone(tester, ['ok']), [true]);
    expect(plain, isTrue);
  });

  testWidgets('la app cerrada con su PIN: ninguna tecla del móvil, ni ATRÁS',
      (tester) async {
    await mount(tester);
    AppLock.set(true);
    expect(TvOnlyPrompts.active, isTrue);
    expect(
        await phone(tester, ['ok', 'up', 'down', 'left', 'right', 'enter',
          'back', 'menu']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: '1234'), [false]);
    expect(pressed, 0);
    AppLock.set(false);
    await expectPhoneWorks(tester);
  });

  testWidgets('zona delicada (una pantalla de cuentas, una fila de Ajustes): '
      'el móvil sube, baja y sale, pero no pulsa, no escribe ni cambia valores',
      (tester) async {
    final typed = TextEditingController();
    addTearDown(typed.dispose);
    var inside = 0, outside = 0;
    late BuildContext ctx;
    await pumpTv(
      tester,
      Builder(builder: (c) {
        ctx = c;
        return Scaffold(
          body: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              FilledButton(
                  autofocus: true,
                  onPressed: () => outside++,
                  child: const Text('fuera')),
              TvOnlyGuard.whenFocused(
                reason: 'fila delicada',
                child: FilledButton(
                    onPressed: () => inside++, child: const Text('dentro')),
              ),
            ]),
          ),
        );
      }),
    );
    expect(TvOnlyPrompts.active, isFalse);
    // Con el foco en la fila delicada solo puede moverse o salir. (Aquí lo
    // baja el mando de la TV; que el móvil lo baja y el OK que llega detrás
    // no la pulsa está en cast_receiver_runtime_test, con sockets reales.)
    await dpad(tester, LogicalKeyboardKey.arrowDown);
    expect((TvOnlyPrompts.active, TvOnlyPrompts.navigable), (true, true));
    expect(await phone(tester, ['ok', 'enter', 'left', 'right', 'menu']),
        everyElement(isFalse));
    expect(await phone(tester, ['text'], text: 'x'), [false]);
    expect(inside, 0);
    // El mando de la TV sí la pulsa.
    await dpad(tester, LogicalKeyboardKey.select);
    expect(inside, 1);
    for (final k in ['up', 'down', 'back']) {
      expect(CastRemoteInput.refuses(k), isFalse, reason: 'puede seguir: $k');
    }
    await dpad(tester, LogicalKeyboardKey.arrowUp);
    expect(TvOnlyPrompts.active, isFalse);
    expect(await phone(tester, ['ok']), [true]);
    expect(outside, 1);

    // Una pantalla entera: mientras esté montada, y se sale con ATRÁS.
    unawaited(Navigator.of(ctx).push(MaterialPageRoute<void>(
      builder: (_) => TvOnlyGuard(
        reason: 'cuenta del proveedor',
        child: Scaffold(
          body: Column(children: [
            TextField(autofocus: true, controller: typed),
            FilledButton(onPressed: () => inside++, child: const Text('Guardar')),
          ]),
        ),
      ),
    )));
    await settle(tester);
    expect(TvOnlyPrompts.navigable, isTrue);
    expect(await phone(tester, ['text'], text: 'http://otro-proveedor'), [false]);
    expect(typed.text, isEmpty, reason: 'no escribe otra cuenta');
    expect(await phone(tester, ['down', 'ok', 'enter']), [true, false, false]);
    expect(inside, 1);
    // Con una pregunta encima, ni moverse ni salir.
    final prompt = TvOnlyPrompts.enter('PIN');
    expect(TvOnlyPrompts.navigable, isFalse);
    expect(await phone(tester, ['up', 'down', 'back']), everyElement(isFalse));
    TvOnlyPrompts.leave(prompt);
    expect(await phone(tester, ['back']), [true]);
    await systemBack(tester); // lo que el sistema hace con ese ATRÁS
    await settle(tester);
    expect(find.text('Guardar'), findsNothing, reason: 'el móvil salió');
    expect(TvOnlyPrompts.active, isFalse);
  });

  testWidgets('con una pregunta solo-TV, al móvil se le debe un aviso: uno, '
      'no uno por tecla', (tester) async {
    await mount(tester);
    CastRemoteInput.debugForgetNotice();
    final t0 = DateTime(2027, 1, 1, 12);
    expect(CastRemoteInput.owesBusyNotice(now: t0), isFalse);
    final prompt = TvOnlyPrompts.enter('pregunta del asistente');
    expect(CastRemoteInput.owesBusyNotice(now: t0), isTrue);
    expect(
        CastRemoteInput.owesBusyNotice(
            now: t0.add(const Duration(seconds: 1))),
        isFalse);
    expect(
        CastRemoteInput.owesBusyNotice(
            now: t0.add(CastRemoteInput.noticeEvery)),
        isTrue);
    TvOnlyPrompts.leave(prompt);
    expect(
        CastRemoteInput.owesBusyNotice(
            now: t0.add(const Duration(minutes: 1))),
        isFalse);
    // El texto existe en los diez idiomas.
    for (final locale in AppLocalizations.supportedLocales) {
      final loc = await AppLocalizations.delegate.load(locale);
      expect(loc.cst_answer_on_tv.trim(), isNotEmpty,
          reason: locale.languageCode);
    }
  });

  test('el arranque apunta las preguntas de la app, y repetirlo no duplica',
      () {
    TvOnlyPrompts.reset();
    installTvOnlyChecks();
    final n = TvOnlyPrompts.checks.length;
    expect(n, greaterThanOrEqualTo(1));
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
        contains('if (refuses(key)) return false;'));
  });
}
