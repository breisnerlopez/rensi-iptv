// Lo delicado de «Mi grupo» solo se contesta delante de este aparato: con el
// mando del móvil conectado («Conectar el móvil», `companion_control`), una
// tecla que llega de fuera (`CastRemoteInput`, lo que el receptor hace con un
// `remoteKey`) NO confirma expulsar, borrar el grupo, quitar un aparato ni
// traspasar; la del mando de la TV, sí. El cable es `installTvOnlyChecks()`,
// que `main` llama al arrancar y enchufa `GroupSensitive` a `TvOnlyPrompts`.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_device_screen.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/screens/groups/group_sensitive.dart';
import 'package:rensi_iptv/services/commands/tv_only_prompts.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/widgets/cast/cast_remote_input.dart';
import 'package:rensi_iptv/widgets/tv_only_checks.dart';

import 'group_screen_support.dart';

void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, movil, beto;

  setUp(() async {
    TvOnlyPrompts.reset();
    GroupSensitive.reset();
    CastRemoteInput.debugForgetNotice();
    // Lo que hace main.dart al arrancar.
    installTvOnlyChecks();
    world = GroupWorld();
    ana = await world.person('Ana');
    movil = await world.person('Ana', deviceName: 'Móvil de Ana');
    beto = await world.person('Beto');
    await ana.device.use();
  });

  tearDown(() async {
    await world.close();
    TvOnlyPrompts.reset();
    GroupSensitive.reset();
  });

  Widget home(Person p) => GroupHomeScreen(
        service: p.service,
        now: () => p.device.now,
        askPin: (_) async => true,
      );

  String me(Person p) => p.service.members.firstWhere((m) => m.isMe).id;
  String betoId() => ana.service.members.firstWhere((m) => !m.isMe).id;

  Future<void> addPhone() async {
    await ana.device.use();
    final code = (await ana.service.inviteDevice()).code;
    await movil.device.use();
    await movil.service.join(code: code, nick: 'da igual');
    await world.syncAll([movil, ana, beto]);
    await ana.device.use();
  }

  /// El móvil con la sesión de control abierta: lo mismo que hace el receptor
  /// con cada `remoteKey` que le llega.
  Future<List<bool>> phone(WidgetTester tester, List<String> keys) async {
    final out = <bool>[];
    for (final k in keys) {
      out.add(CastRemoteInput.handle(k));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await settle(tester);
    return out;
  }

  /// Las cuatro confirmaciones: cómo se llega, qué pregunta y cómo se sabe
  /// que se confirmó.
  final cases = <(
    String,
    Future<void> Function(WidgetTester),
    String,
    bool Function()
  )>[
    (
      'expulsar a alguien',
      (tester) async {
        await tapKey(tester, 'f:grupo:miembro:${betoId()}');
        await tapKey(tester, 'f:grupo-miembro:quitar');
      },
      '¿Quitar a Beto del grupo?',
      () => ana.service.members.length == 1,
    ),
    (
      'borrar el grupo',
      (tester) => tapKey(tester, 'f:grupo:borrar'),
      '¿Borrar el grupo para todos?',
      () => !ana.service.hasGroup,
    ),
    (
      'quitar un aparato',
      (tester) async {
        await tapKey(tester, 'f:grupo:miembro:${me(ana)}');
        final other =
            ana.service.devicesOf(me(ana)).firstWhere((d) => !d.isThis);
        await tapKey(tester, 'f:grupo-miembro:aparato:${other.id}');
      },
      '¿Quitar «Móvil de Ana» del grupo?',
      () => ana.service.devicesOf(me(ana)).length == 1,
    ),
    (
      'traspasar el grupo',
      (tester) async {
        await tapKey(tester, 'f:grupo:miembro:${betoId()}');
        await tapKey(tester, 'f:grupo-miembro:traspasar');
      },
      '¿Traspasar el grupo a Beto?',
      () => !(ana.service.membership?.isOwner ?? false),
    ),
  ];

  for (final (name, open, question, done) in cases) {
    testWidgets('$name: el mando del móvil no lo confirma ni lo cierra; el de '
        'la TV sí', (tester) async {
      await world.together(ana, [beto]);
      await addPhone();
      await show(tester, home(ana), tvSurface);
      // «Mi grupo» es zona delicada: el móvil pasa y sale, sin pregunta aún.
      expect(TvOnlyPrompts.navigable, isTrue);

      await open(tester);
      expect(find.text(question), findsOneWidget);
      expect(focused(), 'f:dialogo:0');
      expect(TvOnlyPrompts.active, isTrue, reason: 'solo en este aparato');
      expect(CastRemoteInput.owesBusyNotice(), isTrue,
          reason: 'al móvil se le dice «Contesta en la TV»');

      // El móvil intenta llegar a confirmar, y también cerrarla.
      expect(await phone(tester, ['right', 'ok', 'enter', 'back']),
          everyElement(isFalse));
      expect(find.text(question), findsOneWidget,
          reason: 'sigue abierta, sin respuesta');
      expect(focused(), 'f:dialogo:0', reason: 'ni siquiera movió el foco');
      expect(done(), isFalse);

      // Ni con el foco ya puesto en el botón que confirma (lo lleva ahí el
      // mando de la TV): el OK del móvil no lo pulsa.
      await key(tester, right);
      expect(focused(), 'f:dialogo:1');
      expect(await phone(tester, ['ok', 'enter', 'back']),
          everyElement(isFalse));
      expect(find.text(question), findsOneWidget);
      expect(done(), isFalse);

      // El mando de la TV: OK.
      await key(tester, ok);
      expect(find.text(question), findsNothing);
      expect(done(), isTrue);
      expect(TvOnlyPrompts.navigable, isTrue, reason: 'ya sin pregunta');
      expect(GroupSensitive.open, 0);
      await finish(tester);
    });
  }

  testWidgets('aun sin el cable del arranque, «Mi grupo» es zona delicada: '
      'el móvil no traspasa el grupo ni con el foco ya en «Traspasar»',
      (tester) async {
    GroupSensitive.reset(); // como antes de enchufarlo
    await world.together(ana, [beto]);
    await show(tester, home(ana), tvSurface);
    await tapKey(tester, 'f:grupo:miembro:${betoId()}');
    await tapKey(tester, 'f:grupo-miembro:traspasar');
    expect(find.text('¿Traspasar el grupo a Beto?'), findsOneWidget);
    expect(TvOnlyPrompts.active, isTrue);
    await key(tester, right);
    expect(focused(), 'f:dialogo:1');
    expect(await phone(tester, ['ok', 'enter']), everyElement(isFalse));
    expect(find.text('¿Traspasar el grupo a Beto?'), findsOneWidget);
    expect(ana.service.membership!.isOwner, isTrue);
    await key(tester, ok);
    expect(ana.service.membership!.isOwner, isFalse);
    await finish(tester);
  });

  testWidgets('el código para otro aparato mío tampoco se maneja desde fuera '
      'mientras está en pantalla', (tester) async {
    await world.together(ana, [beto]);
    await ana.device.use();
    await show(tester, home(ana), tvSurface);
    await tapKey(tester, 'f:grupo:aparato');
    expect(find.byType(GroupDeviceScreen), findsOneWidget);
    expect(TvOnlyPrompts.active, isTrue);
    expect(await phone(tester, ['ok', 'back']), everyElement(isFalse));
    expect(find.byType(GroupDeviceScreen), findsOneWidget);
    await back(tester);
    expect(TvOnlyPrompts.navigable, isTrue, reason: 'de vuelta en «Mi grupo»');
    await finish(tester);
  });

  test('el arranque enchufa GroupSensitive a TvOnlyPrompts; repetirlo no '
      'apila nada y cada entrada tiene su salida', () {
    TvOnlyPrompts.reset();
    GroupSensitive.reset();
    expect(GroupSensitive.onEnter, isNull);
    installTvOnlyChecks();
    installTvOnlyChecks();
    expect(GroupSensitive.onEnter, isNotNull);
    expect(GroupSensitive.onLeave, isNotNull);

    GroupSensitive.enter();
    GroupSensitive.enter(); // dos a la vez: una sola pregunta abierta
    expect(TvOnlyPrompts.active, isTrue);
    GroupSensitive.leave();
    expect(TvOnlyPrompts.active, isTrue);
    GroupSensitive.leave();
    expect(TvOnlyPrompts.active, isFalse);

    // Aunque alguien vacíe TvOnlyPrompts con una abierta, la siguiente vale.
    GroupSensitive.enter();
    TvOnlyPrompts.reset();
    installTvOnlyChecks();
    GroupSensitive.leave();
    GroupSensitive.enter();
    expect(TvOnlyPrompts.active, isTrue);
    GroupSensitive.leave();
    expect(TvOnlyPrompts.active, isFalse);

    // Y el arranque de verdad lo llama, y es ahí donde se asigna.
    expect(File('lib/main.dart').readAsStringSync(),
        contains('installTvOnlyChecks();'));
    final wiring = File('lib/widgets/tv_only_checks.dart').readAsStringSync();
    expect(wiring, contains('GroupSensitive.onEnter = _groupEnter;'));
    expect(wiring, contains('GroupSensitive.onLeave = _groupLeave;'));
    final assigners = [
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        if (RegExp(r'GroupSensitive\.on(Enter|Leave)\s*=[^=]')
            .hasMatch(f.readAsStringSync()))
          f.path.replaceAll(r'\', '/'),
    ];
    expect(assigners, ['lib/widgets/tv_only_checks.dart'],
        reason: 'un solo sitio enchufa el gancho');
  });

  test('DriveSync.onForget: nadie se apunta en la app, a propósito', () {
    expect(DriveSync.onForget, isEmpty);
    final users = [
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        if (RegExp(r'\bonForget\s*(\.\.|\.)\s*add(All)?\(')
            .hasMatch(f.readAsStringSync()))
          f.path.replaceAll(r'\', '/'),
    ];
    expect(users, isEmpty,
        reason: 'si alguien se apunta, que lo haga a sabiendas: actualiza el '
            'comentario de DriveSync.onForget y esta prueba');
  });
}
