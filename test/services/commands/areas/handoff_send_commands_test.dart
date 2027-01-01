// `handoff.targets` y `handoff.send`: quién puede, qué contestan y qué NO
// sale nunca (direcciones, identificadores de aparato).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_send_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_events.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart' show handoffNoticeAllows;

class _Host implements HandoffSendHost {
  List<HandoffSendTarget> list = [
    (id: handoffTargetId('tv-dormitorio'), name: 'Dormitorio'),
  ];
  String answer = HandoffSendCode.moved;
  final sent = <String>[];
  Future<void>? hold;

  @override
  Future<List<HandoffSendTarget>> targets() async => list;

  @override
  Future<String> send(String id) async {
    sent.add(id);
    await hold;
    if (answer == 'boom') throw StateError('http://192.0.2.77:5000/roto');
    return answer;
  }
}

const _device = CommandContext(
    role: CommandRole.device, face: CommandFace.app, deviceName: 'Pixel');
const _web = CommandContext(role: CommandRole.web, face: CommandFace.web);
const _guest = CommandContext(role: CommandRole.guest, face: CommandFace.web);
const _sendOnly = CommandContext(
    role: CommandRole.device, face: CommandFace.app, allowed: {'send', 'bring'});

void main() {
  late _Host host;
  late AppCommands registry;
  var on = true, locked = false;

  setUp(() {
    on = true;
    locked = false;
    host = _Host();
    registry = AppCommands()
      ..registerAll(handoffSendCommands(host,
          enabled: () => on, locked: () => locked));
  });

  Future<CommandResult> call(String name,
          [Map<String, dynamic> args = const {},
          CommandContext context = _web]) =>
      registry.dispatch(context, name, args);

  final id = handoffTargetId('tv-dormitorio');

  test('las dos órdenes: miembros sí (página y app), visitas no', () {
    expect(registry.all.map((c) => c.name).toSet(),
        HandoffSendCommands.names.toSet());
    for (final c in registry.all) {
      expect(c.roles, CommandRoles.members, reason: c.name);
      expect(c.roles, isNot(contains(CommandRole.guest)), reason: c.name);
      expect(c.permission, 'control', reason: c.name);
    }
    expect(registry.namesFor(CommandRole.guest), isEmpty);
  });

  test('targets: {items:[{id, name}]} y nada más', () async {
    final r = await call(HandoffSendCommands.targets);
    expect(r.toJson(), {
      'ok': true,
      'r': {
        'items': [
          {'id': id, 'name': 'Dormitorio'}
        ]
      }
    });
  });

  test('targets sin ninguna TV: error none', () async {
    host.list = [];
    final r = await call(HandoffSendCommands.targets);
    expect(r.toJson(), {'ok': false, 'e': 'none'});
  });

  test('send: moved, y llega el id pedido', () async {
    final r = await call(HandoffSendCommands.send, {'id': id}, _device);
    expect(r.toJson(), {
      'ok': true,
      'r': {'code': 'moved'}
    });
    expect(host.sent, [id]);
  });

  test('send: cada error sale con su nombre; uno desconocido es failed',
      () async {
    for (final code in [
      'no_source', 'parental', 'unreachable', 'failed', 'cannot_move', //
      'nothing',
    ]) {
      host.answer = code;
      final r = await call(HandoffSendCommands.send, {'id': id});
      expect(r.toJson(), {'ok': false, 'e': code});
    }
    host.answer = 'algo-interno';
    expect((await call(HandoffSendCommands.send, {'id': id})).toJson(),
        {'ok': false, 'e': 'failed'});
  });

  test('un fallo interno no cuenta nada: failed, sin direcciones', () async {
    host.answer = 'boom';
    final r = await call(HandoffSendCommands.send, {'id': id});
    expect(r.toJson(), {'ok': false, 'e': 'failed'});
    expect(jsonEncode(r.toJson()), isNot(contains('192.0.2.77')));
  });

  test('un id que no es de los nuestros (una dirección, texto libre) es bad '
      'y no llega a la TV', () async {
    for (final bad in ['192.0.2.7', 'http://192.0.2.7:5000', 'tv-dormitorio', '']) {
      final r = await call(HandoffSendCommands.send, {'id': bad});
      expect(r.ok, isFalse, reason: bad);
      expect(r.toJson()['e'], CommandError.bad, reason: bad);
    }
    expect((await call(HandoffSendCommands.send)).ok, isFalse);
    expect(host.sent, isEmpty);
  });

  test('de uno en uno: el segundo mientras dura el primero es busy', () async {
    var release = () {};
    host.hold = Future<void>(() async {
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    final first = call(HandoffSendCommands.send, {'id': id});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final second = await call(HandoffSendCommands.send, {'id': id}, _device);
    expect(second.toJson(), {'ok': false, 'e': 'busy'});
    expect((await first).ok, isTrue);
    host.hold = null;
    expect((await call(HandoffSendCommands.send, {'id': id})).ok, isTrue);
    release();
  });

  test('interruptor apagado: off en las dos', () async {
    on = false;
    for (final name in HandoffSendCommands.names) {
      final r = await call(name, {'id': id});
      expect(r.toJson(), {'ok': false, 'e': CommandError.off}, reason: name);
    }
    expect(host.sent, isEmpty);
  });

  test('app cerrada con PIN: locked en las dos', () async {
    locked = true;
    for (final name in HandoffSendCommands.names) {
      final r = await call(name, {'id': id});
      expect(r.toJson(), {'ok': false, 'e': CommandError.locked}, reason: name);
    }
    expect(host.sent, isEmpty);
  });

  test('un pase sin permiso de manejar no lista ni envía', () async {
    for (final name in HandoffSendCommands.names) {
      final r = await call(name, {'id': id}, _sendOnly);
      expect(r.ok, isFalse, reason: name);
    }
    expect(host.sent, isEmpty);
  });

  test('una visita no lista ni envía', () async {
    for (final name in HandoffSendCommands.names) {
      expect((await call(name, {'id': id}, _guest)).ok, isFalse, reason: name);
    }
    expect(host.sent, isEmpty);
  });

  group('aviso de cómo acabó (tema notice)', () {
    test('lo recibe la página (papel web miembro) y la app; la visita no',
        () {
      expect(handoffNoticeAllows(_web, on: true), isTrue);
      expect(handoffNoticeAllows(_device, on: true), isTrue);
      expect(handoffNoticeAllows(_guest, on: true), isFalse);
    });

    test('sin permiso de manejar o con un interruptor apagado, nadie', () {
      expect(handoffNoticeAllows(_sendOnly, on: true), isFalse);
      expect(handoffNoticeAllows(_web, on: false), isFalse);
    });

    test('por el cable de avisos: la página suscrita lo recibe tal cual, la '
        'visita no puede suscribirse', () async {
      final events = registry.events
        ..define(HubTopic.notice, (c) => handoffNoticeAllows(c, on: on));
      final got = <Map<String, dynamic>>[];
      expect(
          events.subscribe(Object(), _web, (topic, data) async => got.add(data),
              [HubTopic.notice]),
          isTrue);
      expect(
          events.subscribe(Object(), _guest, (topic, data) async => got.add(data),
              [HubTopic.notice]),
          isFalse);
      await events.publish(
          HubTopic.notice,
          (_) => {
                'kind': HandoffSendCode.noticeKind,
                'code': HandoffSendCode.moved,
                'name': 'Dormitorio',
              });
      expect(got, [
        {'kind': 'handoff', 'code': 'moved', 'name': 'Dormitorio'}
      ]);
      // Apagado el interruptor, el siguiente aviso ya no sale.
      on = false;
      await events.publish(
          HubTopic.notice,
          (_) => {
                'kind': HandoffSendCode.noticeKind,
                'code': HandoffSendCode.parentalTimeout,
                'name': 'Dormitorio',
              });
      expect(got, hasLength(1));
    });
  });

  test('el id es opaco: ni el identificador del aparato ni nada reversible a '
      'simple vista; estable y distinto por aparato', () {
    expect(id, matches(RegExp(r'^[0-9a-f]{16}$')));
    expect(id, isNot(contains('dormitorio')));
    expect(handoffTargetId('tv-dormitorio'), id);
    expect(handoffTargetId('tv-cocina'), isNot(id));
  });

  test('el nombre sale saneado: sin control ni marcas de sentido, sin '
      'direcciones, 24 caracteres', () {
    expect(handoffTargetName('  Salón\n\u202egrande\u0000 '), 'Salón grande');
    expect(handoffTargetName('http://192.0.2.9:5000/x'), '');
    expect(handoffTargetName('Televisor del dormitorio de invitados').runes,
        hasLength(lessThanOrEqualTo(24)));
    expect(handoffTargetName('客厅的电视'), '客厅的电视');
  });

  test('canario: con las claves del proveedor declaradas, lo que sale de las '
      'dos órdenes no lleva ninguna, ni direcciones', () async {
    const user = 'usuario-canario-7', pass = 'clave-canario-9';
    registry.secrets = () => [user, pass, 'proveedor.example'];
    // Un anfitrión torpe que metiera la dirección en el nombre no la saca:
    // el nombre saneado la descarta antes, y el registro, después.
    host.list = [
      (id: id, name: handoffTargetName('http://proveedor.example/$user/$pass')),
      (id: handoffTargetId('tv-cocina'), name: handoffTargetName('Cocina')),
    ];
    final listed = jsonEncode((await call(HandoffSendCommands.targets)).toJson());
    final sent = jsonEncode(
        (await call(HandoffSendCommands.send, {'id': id})).toJson());
    for (final out in [listed, sent]) {
      expect(out, isNot(contains('canario')));
      expect(out, isNot(contains('://')));
      expect(out, isNot(contains('proveedor')));
      expect(out, isNot(contains('tv-')));
      expect(out, isNot(matches(RegExp(r'\d+\.\d+\.\d+\.\d+'))));
    }
    expect(listed, contains('Cocina'));
  });
}
