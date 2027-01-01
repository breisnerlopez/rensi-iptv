// «Pasar a la otra TV» pedido desde fuera (`handoff.targets` / `handoff.send`)
// con dos aparatos de verdad en 127.0.0.1 y el proveedor que cuenta flujos:
// es el «Enviar a…» de la TV, con su misma espera y su misma cuenta.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/handoff_remote_send.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_send_commands.dart';

import 'handoff_pair.dart';

const _web = CommandContext(role: CommandRole.web, face: CommandFace.web);

void main() {
  late FakeProvider provider;
  late PairDevice salon, dormitorio, cocina;
  late AppCommands registry;
  late List<PairDevice> inSight;
  RemoteSendBlock block = RemoteSendBlock.none;
  HandoffRef? watching;
  final late = <String>[];

  setUp(() async {
    HttpOverrides.global = null;
    block = RemoteSendBlock.none;
    late.clear();
    provider = FakeProvider();
    salon = PairDevice('Salón', 'tv-salon', provider, pin: '111111');
    dormitorio =
        PairDevice('Dormitorio', 'tv-dormitorio', provider, pin: '222222');
    // Se ve en la red, pero el salón nunca se conectó con ella.
    cocina = PairDevice('Cocina', 'tv-cocina', provider, pin: '333333');
    for (final d in [salon, dormitorio, cocina]) {
      await d.start();
    }
    await salon.pairWith(dormitorio);
    inSight = [salon, dormitorio, cocina];
    watching = movie();
    salon.host.watch(movie(), at: 90000);
    final host = HandoffRemoteSend(
      discover: () async => [for (final d in inSight) d.asDevice],
      trustedIds: salon.trust.ids,
      ownId: () => salon.id,
      playing: () async => (
        draft: block == RemoteSendBlock.none && watching != null
            ? HandoffDraft(watching!)
            : null,
        block: watching == null ? RemoteSendBlock.nothing : block,
      ),
      onLate: (code, name) => late.add('$code $name'),
      newController: (draft, to, onLateParental) => salon.controller(
          [for (final d in inSight) if (d.id == to.tvId) d],
          draft: draft,
          preferId: to.tvId,
          preferName: to.name,
          onLateParental: onLateParental),
      cacheFor: Duration.zero,
    );
    registry = AppCommands()..registerAll(handoffSendCommands(host));
  });
  tearDown(() async {
    for (final d in [salon, dormitorio, cocina]) {
      await d.stop();
    }
  });

  Future<Map<String, dynamic>> call(String name,
          [Map<String, dynamic> args = const {}]) async =>
      (await registry.dispatch(_web, name, args)).toJson();

  final dorm = handoffTargetId('tv-dormitorio');

  test('targets: solo las TV que se ven Y ya conectadas; ni esta, ni la que '
      'nunca se conectó; sin direcciones ni identificadores', () async {
    final r = await call(HandoffSendCommands.targets);
    expect(r['r'], {
      'items': [
        {'id': dorm, 'name': 'Dormitorio'}
      ]
    });
    final out = jsonEncode(r);
    expect(out, isNot(contains('127.0.0.1')));
    expect(out, isNot(contains('tv-')));
  });

  test('targets sin ninguna a la vista: none', () async {
    inSight = [salon, cocina];
    expect(await call(HandoffSendCommands.targets), {'ok': false, 'e': 'none'});
  });

  test('send: se ve allí y solo entonces el salón suelta; dos flujos como '
      'mucho y uno al acabar', () async {
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r, {
      'ok': true,
      'r': {'code': 'moved'}
    });
    expect(dormitorio.host.opened.single.posMs, 90000);
    expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
    expect(provider.max, 2);
    expect(provider.open, 1);
    expect(salon.host.stops, 1);
  });

  test('con el teléfono viendo otra cosa (3 conexiones): nunca 4', () async {
    provider.tryOpen('Teléfono');
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r['ok'], isTrue);
    expect(provider.max, 3);
    expect(provider.open, 2);
  });

  test('la otra TV no tiene esa lista: no_source, y aquí se sigue viendo',
      () async {
    dormitorio.host.sources = {'otra'};
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r, {'ok': false, 'e': 'no_source'});
    expect(salon.host.stops, 0);
    expect(salon.host.streaming, isTrue);
    expect(provider.open, 1);
  });

  Future<void> until(bool Function() ok, String why) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue, reason: why);
  }

  test('la otra TV pide su PIN parental: contesta parental enseguida y aquí '
      'se sigue viendo; cuando allí ponen el PIN y empieza, aquí se suelta y '
      'se avisa «moved»: nunca quedan dos flujos', () async {
    dormitorio.host.parental = true;
    final clock = Stopwatch()..start();
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r, {'ok': false, 'e': 'parental'});
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)),
        reason: 'no espera al PIN para contestar');
    expect(salon.host.stops, 0);
    expect(salon.host.streaming, isTrue);
    expect(provider.open, 1);
    expect(late, isEmpty);
    // Mientras nadie pone el PIN, nada cambia.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(salon.host.stops, 0);
    // Lo ponen en la otra TV.
    dormitorio.host.pendingPin!();
    await until(() => late.isNotEmpty, 'avisa del final');
    expect(late, ['moved Dormitorio']);
    expect(salon.host.stops, 1);
    expect(dormitorio.host.streaming, isTrue);
    expect(provider.open, 1, reason: 'un solo flujo al acabar');
    expect(provider.max, 2);
    expect(provider.log, ['abre Salón', 'abre Dormitorio', 'cierra Salón']);
  });

  test('nadie pone el PIN: vence, se avisa «parental_timeout» y aquí se '
      'sigue viendo, con un solo flujo', () async {
    dormitorio.host.parental = true;
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r, {'ok': false, 'e': 'parental'});
    await until(() => late.isNotEmpty, 'avisa del final');
    expect(late, ['parental_timeout Dormitorio']);
    expect(salon.host.stops, 0);
    expect(salon.host.streaming, isTrue);
    expect(provider.open, 1);
    expect(provider.max, 1);
  });

  test('la otra TV ya veía otra cosa y nadie pone el PIN: eso no cuenta como '
      '«ya se ve lo enviado»', () async {
    dormitorio.host.watch(channel());
    dormitorio.host.parental = true;
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r, {'ok': false, 'e': 'parental'});
    await until(() => late.isNotEmpty, 'avisa del final');
    expect(late, ['parental_timeout Dormitorio']);
    expect(salon.host.stops, 0);
  });

  test('abre pero no llega a verse: failed, se le manda soltar y aquí se '
      'reanuda', () async {
    dormitorio.host
      ..untold = true
      ..untoldState = HandoffReply.opening;
    final r = await call(HandoffSendCommands.send, {'id': dorm});
    expect(r, {'ok': false, 'e': 'failed'});
    expect(dormitorio.host.released, 1);
    expect(salon.host.stops, 0);
    expect(salon.host.resumes, 1);
  });

  test('apagada o ya fuera de la red: unreachable', () async {
    await dormitorio.stop();
    expect(await call(HandoffSendCommands.send, {'id': dorm}),
        {'ok': false, 'e': 'unreachable'});
    inSight = [salon];
    expect(await call(HandoffSendCommands.send, {'id': dorm}),
        {'ok': false, 'e': 'unreachable'});
    expect(salon.host.stops, 0);
  });

  test('una TV a la vista con la que nunca se conectó no es destino: '
      'unreachable, sin pedirle nada', () async {
    final r = await call(
        HandoffSendCommands.send, {'id': handoffTargetId('tv-cocina')});
    expect(r, {'ok': false, 'e': 'unreachable'});
    expect(cocina.requests, isEmpty);
  });

  test('aquí no se ve nada: nothing', () async {
    watching = null;
    expect(await call(HandoffSendCommands.send, {'id': dorm}),
        {'ok': false, 'e': 'nothing'});
    expect(dormitorio.requests, isEmpty);
  });

  test('lo que se ve no se puede pasar (lista de archivo): cannot_move',
      () async {
    block = RemoteSendBlock.cannotMove;
    expect(await call(HandoffSendCommands.send, {'id': dorm}),
        {'ok': false, 'e': 'cannot_move'});
    expect(dormitorio.requests, isEmpty);
  });
}
