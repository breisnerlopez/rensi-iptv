import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/screens/groups/group_invite_opener.dart';
import 'package:rensi_iptv/screens/groups/group_join_screen.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import 'group_screen_support.dart';

/// El enlace `rensi://grupo?c=…` de la página de invitación, con el lado
/// nativo simulado: lo que entrega `take` y el aviso `onLink`.
void main() {
  groupScreenSetUp();

  late GroupWorld world;
  late Person ana, beto;
  late String code;
  String? pending;
  var pinOk = true;
  var pinAsked = 0;

  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> arrive(WidgetTester tester, String? link) async {
    pending = link;
    await messenger().handlePlatformMessage(
      GroupInviteOpener.channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('onLink')),
      (_) {},
    );
    await settle(tester);
  }

  setUp(() async {
    world = GroupWorld();
    ana = await world.person('Ana');
    beto = await world.person('Beto');
    await world.together(ana, []);
    code = (await ana.service.invite()).code;
    await beto.device.use();
    pending = null;
    pinOk = true;
    pinAsked = 0;
    messenger().setMockMethodCallHandler(GroupInviteOpener.channel,
        (call) async {
      if (call.method != 'take') return null;
      final link = pending;
      pending = null;
      return link;
    });
    GroupInviteOpener.service = () async => beto.service;
    GroupInviteOpener.guard = (_) async {
      pinAsked++;
      return pinOk;
    };
    GroupInviteOpener.unlocked = () async => true;
  });

  tearDown(() async {
    GroupInviteOpener.stop();
    messenger().setMockMethodCallHandler(GroupInviteOpener.channel, null);
    await world.close();
  });

  Future<void> app(WidgetTester tester, Size surface) async {
    await show(tester, const Scaffold(body: Text('inicio')), surface);
    final state = tester.state<NavigatorState>(find.byType(Navigator).first);
    GroupInviteOpener.navigator = () => state;
  }

  for (final (name, surface) in [
    ('TV 960×540', tvSurface),
    ('teléfono 390×844', phoneSurface),
  ]) {
    testWidgets('$name: el enlace que abrió la app lleva a «Unirme» con el '
        'código puesto, sin unirse sola', (tester) async {
      await app(tester, surface);
      pending = code;
      await GroupInviteOpener.start();
      await settle(tester);
      expect(find.byType(GroupJoinScreen), findsOneWidget);
      expect(find.text('Unirme'), findsOneWidget);
      expect(beto.service.hasGroup, isFalse);
      expect(pinAsked, 1);
      if (surface == tvSurface) {
        expect(focused(), 'f:grupo-unirse:unirme');
      }
      await tapKey(tester, 'f:grupo-unirse:unirme');
      expect(beto.service.hasGroup, isTrue);
      // Atrás desde «Mi grupo» vuelve a donde estaba la app.
      expect(find.byType(GroupHomeScreen), findsOneWidget);
      await back(tester);
      expect(find.text('inicio'), findsOneWidget);
      await finish(tester);
    });
  }

  testWidgets('con la app abierta, un enlace nuevo también entra; y cada '
      'enlace se usa una vez', (tester) async {
    await app(tester, phoneSurface);
    await GroupInviteOpener.start();
    await settle(tester);
    expect(find.byType(GroupHomeScreen), findsNothing);
    await arrive(tester, GroupCode.format(code));
    expect(find.byType(GroupJoinScreen), findsOneWidget);
    await back(tester);
    await back(tester);
    expect(find.text('inicio'), findsOneWidget);
    // El aviso sin enlace nuevo no reabre nada.
    await arrive(tester, null);
    expect(find.byType(GroupHomeScreen), findsNothing);
    await finish(tester);
  });

  testWidgets('lo que no es un código no abre nada', (tester) async {
    await app(tester, phoneSurface);
    await GroupInviteOpener.start();
    for (final bad in ['', 'K7QM', 'UUUUUUUUUUUU', 'K7QM2XRD', 'K7QM2XRD9ABCD', '<b>x</b>']) {
      await arrive(tester, bad);
      expect(find.byType(GroupHomeScreen), findsNothing, reason: bad);
    }
    expect(pinAsked, 0);
    await finish(tester);
  });

  testWidgets('con la app bloqueada («Pedir el PIN al abrir») no se pinta '
      'nada hasta que se desbloquea; entonces entra', (tester) async {
    final lock = Completer<bool>();
    GroupInviteOpener.unlocked = () => lock.future;
    await app(tester, tvSurface);
    pending = code;
    // Como en el arranque: no se espera.
    unawaited(GroupInviteOpener.start());
    await settle(tester);
    expect(find.byType(GroupHomeScreen), findsNothing);
    expect(pinAsked, 0, reason: 'el PIN parental no se pide bajo el bloqueo');
    expect(find.text('inicio'), findsOneWidget);
    lock.complete(true);
    await settle(tester);
    expect(pinAsked, 1);
    expect(find.byType(GroupJoinScreen), findsOneWidget);
    expect(beto.service.hasGroup, isFalse);
    await finish(tester);
  });

  testWidgets('un segundo enlace que llega mientras el primero espera al '
      'bloqueo no se pierde: se abre el último', (tester) async {
    await ana.device.use();
    final second = (await ana.service.invite()).code;
    await beto.device.use();
    expect(second, isNot(code));
    final lock = Completer<bool>();
    GroupInviteOpener.unlocked = () => lock.future;
    await app(tester, phoneSurface);
    unawaited(GroupInviteOpener.start());
    await arrive(tester, code);
    await arrive(tester, second);
    expect(find.byType(GroupHomeScreen), findsNothing);
    lock.complete(true);
    await settle(tester);
    expect(find.byType(GroupJoinScreen), findsOneWidget);
    expect(pinAsked, 1);
    expect(
        tester.widget<GroupJoinScreen>(find.byType(GroupJoinScreen)).initialCode,
        second);
    await finish(tester);
  });

  testWidgets('si se marcha sin desbloquear la app, el enlace se descarta y '
      'el siguiente vuelve a funcionar', (tester) async {
    var open = false;
    GroupInviteOpener.unlocked = () async => open;
    await app(tester, phoneSurface);
    await GroupInviteOpener.start();
    await arrive(tester, code);
    expect(find.byType(GroupHomeScreen), findsNothing);
    expect(pinAsked, 0);
    // El código no se quedó guardado para más tarde.
    open = true;
    await arrive(tester, null);
    expect(find.byType(GroupHomeScreen), findsNothing);
    await arrive(tester, code);
    expect(find.byType(GroupJoinScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('si no se puede saber si la app está bloqueada, no abre',
      (tester) async {
    GroupInviteOpener.unlocked = () async => throw StateError('sin bloqueo');
    await app(tester, phoneSurface);
    await GroupInviteOpener.start();
    await arrive(tester, code);
    expect(find.byType(GroupHomeScreen), findsNothing);
    expect(pinAsked, 0);
    await finish(tester);
  });

  testWidgets('sin el PIN parental no se entra', (tester) async {
    pinOk = false;
    await app(tester, tvSurface);
    await GroupInviteOpener.start();
    await arrive(tester, code);
    expect(pinAsked, 1);
    expect(find.byType(GroupHomeScreen), findsNothing);
    expect(find.text('inicio'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('quien ya está en un grupo ve su grupo, no «Unirme»',
      (tester) async {
    await beto.device.use();
    await beto.service.join(code: code, nick: 'Beto');
    await app(tester, phoneSurface);
    await GroupInviteOpener.start();
    await arrive(tester, 'K7QM2XRD9ABC');
    expect(find.byType(GroupHomeScreen), findsOneWidget);
    expect(find.byType(GroupJoinScreen), findsNothing);
    await finish(tester);
  });

  testWidgets('compilada sin el servicio, el enlace no hace nada',
      (tester) async {
    GroupInviteOpener.service = () async => GroupService(
          backend: null,
          progress: beto.service.progress,
          deviceName: () async => 'TV',
          store: beto.device.store,
          secrets: beto.device.secrets,
        );
    await app(tester, phoneSurface);
    await GroupInviteOpener.start();
    await arrive(tester, code);
    expect(find.byType(GroupHomeScreen), findsNothing);
    expect(pinAsked, 0);
    await finish(tester);
  });
}
