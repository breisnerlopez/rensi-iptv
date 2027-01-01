// Las reglas publicadas (`docs/dev/grupos.rules`) contra un Firestore de
// verdad. NO corre en la suite normal: hay que pedirlo.
//
// Emulador oficial, en este equipo y sin cuenta (ver docs/dev/grupos.md):
//   GRUPOS_EMULADOR=1 flutter test test/services/groups/group_real_rules_test.dart
//
// Proyecto real, a mano y de tarde en tarde (gasta unas 200 lecturas y 90
// escrituras de la cuota del día, y borra todo lo que crea):
//   GRUPOS_REAL=1 GRUPOS_PROJECT_ID=… GRUPOS_API_KEY=… flutter test \
//     test/services/groups/group_real_rules_test.dart
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';

import 'group_backend_contract.dart';

const _emulatorProject = 'demo-rensi-grupos';

GroupConfig? _config() {
  final env = Platform.environment;
  if (env['GRUPOS_EMULADOR'] == '1') {
    final auth = env['GRUPOS_EMULADOR_AUTH'] ?? '127.0.0.1:9099';
    final store = env['GRUPOS_EMULADOR_FIRESTORE'] ?? '127.0.0.1:8080';
    return GroupConfig(
      projectId: _emulatorProject,
      apiKey: 'emulador',
      authBase: 'http://$auth/identitytoolkit.googleapis.com',
      tokenBase: 'http://$auth/securetoken.googleapis.com',
      storeBase: 'http://$store',
    );
  }
  if (env['GRUPOS_REAL'] == '1') {
    final c = GroupConfig(
      projectId: env['GRUPOS_PROJECT_ID'] ?? '',
      apiKey: env['GRUPOS_API_KEY'] ?? '',
    );
    return c.isConfigured ? c : null;
  }
  return null;
}

void main() {
  final config = _config();
  final isEmulator = Platform.environment['GRUPOS_EMULADOR'] == '1';
  final random = Random.secure();
  String id(String prefix) => '$prefix-prueba-'
      '${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';

  final client = http.Client();
  final devices = <FirestoreGroupBackend>[];

  FirestoreGroupBackend device() {
    final d = FirestoreGroupBackend(
      config: config!,
      client: client,
      identity: MemoryIdentity(),
    );
    d.onCost = ({int reads = 0, int writes = 0}) {
      _Spent.reads += reads;
      _Spent.writes += writes;
    };
    devices.add(d);
    return d;
  }

  GroupInvite invite(String inviteId, String groupId,
          {Duration life = const Duration(hours: 1)}) =>
      GroupInvite(
        id: inviteId,
        groupId: groupId,
        wrappedKey: bytes('clave-envuelta'),
        expires: DateTime.now().add(life),
      );

  tearDownAll(() async {
    // Las identidades de prueba no se quedan en el servicio.
    var deleted = 0;
    final failures = <Object>[];
    for (final d in devices) {
      try {
        await d.deleteAccount();
        deleted++;
      } catch (e) {
        failures.add(e);
      }
    }
    client.close();
    if (config != null) {
      // ignore: avoid_print
      print('Gastado: ${_Spent.reads} lecturas y ${_Spent.writes} escrituras '
          '($deleted de ${devices.length} identidades borradas).');
      expect(failures, isEmpty, reason: 'identidades de prueba sin borrar');
    }
  });

  GroupInvite mine(String inviteId, String groupId, GroupBackend from,
          {Duration life = const Duration(minutes: 9)}) =>
      GroupInvite(
        id: inviteId,
        groupId: groupId,
        wrappedKey: bytes('clave-y-semilla'),
        expires: DateTime.now().add(life),
        person: from.person.id,
      );

  test('un grupo de principio a fin, con las reglas de verdad', () async {
    if (config == null) {
      markTestSkipped('solo a mano: GRUPOS_EMULADOR=1 o GRUPOS_REAL=1');
      return;
    }
    final ana = device(), beto = device(), caro = device(), intruso = device();
    final g = id('g'), inv = id('i');

    // Crear: grupo, dueño, persona y cabecera, de una vez.
    await ana.make(g, bytes('meta'), bytes('ana'));
    final a = await ana.signIn();
    var info = await ana.group(g);
    expect(info.ownerId, a);
    expect([info.gen, info.persons, info.devices], [1, 1, 1]);
    await expectLater(ana.make(id('g'), bytes('meta'), bytes('ana')),
        failsWith(GroupError.alreadyOwner));

    // Quien no es miembro no lee ni escribe.
    await expectLater(intruso.read(g), failsWith(GroupError.expelled));
    await expectLater(intruso.put(g, GroupPart.progress, bytes('x')),
        failsWith(GroupError.expelled));
    await expectLater(intruso.enter(g, 'no-existe', bytes('x')), failsSomehow);
    await expectLater(
        intruso.putInvite(invite(id('i'), g)), failsWith(GroupError.notOwner));
    await expectLater(intruso.putInvite(mine(id('i'), g, intruso)),
        failsWith(GroupError.notOwner));
    await expectLater(intruso.claim(g), failsSomehow);

    // Invitar y entrar.
    await expectLater(
        ana.putInvite(invite(id('i'), g, life: const Duration(days: 8))),
        failsSomehow);
    await ana.putInvite(invite(inv, g));
    expect((await beto.findInvite(inv))!.groupId, g);
    await beto.enter(g, inv, bytes('beto'));
    await expectLater(beto.enter(g, inv, bytes('beto')), failsSomehow);
    await caro.enter(g, inv, bytes('caro'));
    info = await ana.group(g);
    expect([info.gen, info.persons, info.devices], [3, 3, 3]);
    final b = await beto.signIn(), c = await caro.signIn();

    // Otro aparato de Beto: lo mete él, sin ser quien lleva el grupo.
    await expectLater(
        beto.putInvite(
            mine(id('i'), g, beto, life: const Duration(minutes: 11))),
        failsSomehow);
    await expectLater(beto.putInvite(mine(id('i'), g, ana)), failsSomehow);
    final deBeto = id('i');
    await beto.putInvite(mine(deBeto, g, beto));
    // Con ella no entra otra persona.
    await expectLater(
        intruso.join(mine(deBeto, g, beto), bytes('x'),
            GroupSeat(person: intruso.person.id, lock: intruso.person.lock(0))),
        failsSomehow);
    final tv = device()..person = beto.person;
    await tv.enter(g, deBeto, bytes('tv de beto'));
    expect(await caro.findInvite(deBeto), isNull, reason: 'de un solo uso');
    info = await ana.group(g);
    expect([info.persons, info.devices], [3, 4]);
    expect((await ana.seat(g, beto.person.id))!.devices, 2);

    // Con la invitación general nadie entra como otro que ya está.
    await expectLater(
        intruso.join(
            invite(inv, g),
            bytes('x'),
            GroupSeat(
              person: beto.person.id,
              lock: intruso.person.lock(1),
              index: 1,
              proof: intruso.person.proof(0),
            )),
        failsSomehow);
    // Caro restaura su copia en otro aparato: vuelve a su sitio.
    final caro2 = device()..person = caro.person;
    await caro2.enter(g, inv, bytes('caro, restaurada'));
    info = await ana.group(g);
    expect([info.persons, info.devices], [3, 5]);
    final seat = (await ana.seat(g, caro.person.id))!;
    expect([seat.devices, seat.index], [2, 1]);
    // Y quita el aparato viejo sin pasar por quien lleva el grupo; a los de
    // otros, no.
    await expectLater(
        caro2.remove(g, await tv.signIn()), failsWith(GroupError.notOwner));
    await caro2.remove(g, c);
    await expectLater(caro.read(g), failsWith(GroupError.expelled));
    info = await ana.group(g);
    expect([info.persons, info.devices], [3, 4]);
    final c2 = await caro2.signIn();

    // Cada uno, sus documentos; los demás los leen.
    await beto.put(g, GroupPart.progress, bytes('avances'));
    await beto.put(g, GroupPart.list, bytes('lista'));
    await ana.put(g, GroupPart.keys, bytes('reparto'));
    final all = await ana.read(g);
    expect(all, hasLength(7));
    expect({
      for (final d in all)
        if (d.memberId == b) d.part: String.fromCharCodes(d.blob),
    }, {
      GroupPart.head: 'beto',
      GroupPart.progress: 'avances',
      GroupPart.list: 'lista',
    });
    expect({
      for (final d in all)
        if (d.part == GroupPart.head) d.memberId: d.person,
    }, {
      a: ana.person.id,
      b: beto.person.id,
      await tv.signIn(): beto.person.id,
      c2: caro.person.id,
    });

    // «Ver a la vez»: cada uno su estado; lo leen los miembros y nadie más.
    await beto.putWatch(g, bytes('beto ve algo'));
    expect((await ana.readWatch(g)).single.memberId, b);
    await expectLater(beto.putWatch(g, bytes('muy seguido')), failsSomehow);
    await expectLater(intruso.readWatch(g), failsWith(GroupError.expelled));
    await expectLater(intruso.putWatch(g, bytes('x')), failsSomehow);
    await tv.putWatch(g, bytes('la tv también'));
    await caro2.putWatch(g, bytes('caro'));
    expect(await ana.readWatch(g), hasLength(3));

    // Solo lo nuevo, y sin novedades, nada.
    final since = all.map((d) => d.at).reduce(max);
    expect(await ana.read(g, since: since), isEmpty);
    await caro2.put(g, GroupPart.list, bytes('lista de caro'));
    final fresh = await ana.read(g, since: since);
    expect(fresh.single.memberId, c2);
    expect(fresh.single.part, GroupPart.list);

    // El mismo documento, no dos veces en un minuto; y no es una expulsión.
    await expectLater(beto.put(g, GroupPart.progress, bytes('otra vez')),
        failsWith(GroupError.server));
    await expectLater(
        beto.put(g, GroupPart.head, bytes('beto 2')), failsWith(GroupError.server));
    // Ni un documento desmesurado, aunque el cliente no lo frenara.
    await expectLater(ana.put(g, GroupPart.progress, Uint8List(200001)),
        failsWith(GroupError.tooLarge));

    // Mientras quien lo lleva da señal, nadie lo recoge.
    await expectLater(beto.claim(g), failsWith(GroupError.notOwner));
    // Traspaso de ida y vuelta.
    await expectLater(beto.transfer(g, c2), failsWith(GroupError.notOwner));
    await ana.transfer(g, b);
    expect((await caro2.group(g)).ownerId, b);
    await expectLater(
        ana.putInvite(invite(id('i'), g)), failsWith(GroupError.notOwner));
    await beto.transfer(g, a);
    expect((await caro2.group(g)).ownerId, a);

    // Solo quien lleva el grupo quita a otro; el quitado no vuelve.
    await expectLater(
        beto.remove(g, c2, ban: true), failsWith(GroupError.notOwner));
    await expectLater(beto.deleteGroup(g), failsWith(GroupError.notOwner));
    await ana.remove(g, c2, ban: true);
    await expectLater(caro2.read(g), failsWith(GroupError.expelled));
    await expectLater(
        caro2.enter(g, inv, bytes('caro')), failsWith(GroupError.expelled));
    expect((await ana.read(g)).where((d) => d.memberId == c2), isEmpty);
    expect(await ana.seat(g, caro.person.id), isNull);

    // Beto sale con sus dos aparatos y no deja nada.
    await tv.remove(g, await tv.signIn());
    await beto.remove(g, b);
    expect({for (final d in await ana.read(g)) d.memberId}, {a});
    expect(await ana.readWatch(g), isEmpty,
        reason: 'quien sale o es quitado no deja su estado');
    info = await ana.group(g);
    expect([info.persons, info.devices], [1, 1]);

    // Pasado el minuto, lo mío se actualiza (cabecera incluida).
    if (isEmulator || Platform.environment['GRUPOS_ESPERA'] == '1') {
      await ana.put(g, GroupPart.progress, bytes('uno'));
      await Future<void>.delayed(const Duration(seconds: 62));
      await ana.put(g, GroupPart.progress, bytes('dos'));
      await ana.put(g, GroupPart.head, bytes('ana 2'));
      final mineNow = {
        for (final d in await ana.read(g)) d.part: String.fromCharCodes(d.blob),
      };
      expect(mineNow[GroupPart.head], 'ana 2');
      expect(mineNow[GroupPart.progress], 'dos');
    }

    // Borrar: no queda nada, y puedo crear otro.
    await ana.deleteInvite(inv);
    expect(await beto.findInvite(inv), isNull);
    await ana.deleteGroup(g);
    await expectLater(ana.group(g), failsWith(GroupError.gone));
    await expectLater(ana.read(g), failsWith(GroupError.expelled));
    expect(await ana.seat(g, ana.person.id), isNull);

    // Un grupo que se queda sin quien lo lleve: otro miembro lo recoge.
    final g2 = id('g'), inv2 = id('i');
    await ana.make(g2, bytes('meta'), bytes('ana'));
    await ana.putInvite(invite(inv2, g2));
    await beto.enter(g2, inv2, bytes('beto'));
    await ana.remove(g2, a);
    await beto.claim(g2);
    expect((await beto.group(g2)).ownerId, b);
    await beto.deleteGroup(g2);
    await expectLater(beto.group(g2), failsWith(GroupError.gone));
    // Ana, que ya no lleva ninguno, puede crear otro.
    final g3 = id('g');
    await ana.make(g3, bytes('meta'), bytes('ana'));
    await ana.deleteGroup(g3);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('caben ocho personas, y cuatro aparatos por persona (solo en el '
      'emulador: son muchas identidades)',
      () async {
    if (config == null || !isEmulator) {
      markTestSkipped('solo con GRUPOS_EMULADOR=1');
      return;
    }
    final ana = device();
    final g = id('g'), inv = id('i');
    await ana.make(g, bytes('meta'), bytes('ana'));
    await ana.putInvite(invite(inv, g));
    for (var i = 0; i < 7; i++) {
      await device().enter(g, inv, bytes('m$i'));
    }
    await expectLater(
        device().enter(g, inv, bytes('noveno')), failsWith(GroupError.full));
    expect(await ana.read(g), hasLength(8));
    for (var i = 0; i < 3; i++) {
      final code = id('i');
      await ana.putInvite(mine(code, g, ana));
      await (device()..person = ana.person).enter(g, code, bytes('ana $i'));
    }
    final last = id('i');
    await ana.putInvite(mine(last, g, ana));
    await expectLater(
        (device()..person = ana.person).enter(g, last, bytes('ana 5')),
        failsWith(GroupError.tooManyDevices));
    final info = await ana.group(g);
    expect([info.persons, info.devices], [8, 11]);
    await ana.deleteInvite(last);
    await ana.deleteInvite(inv);
    await ana.deleteGroup(g);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('una invitación caducada ya no sirve (solo en el emulador)', () async {
    if (config == null || !isEmulator) {
      markTestSkipped('solo con GRUPOS_EMULADOR=1');
      return;
    }
    final ana = device(), beto = device();
    final g = id('g'), inv = id('i');
    await ana.make(g, bytes('meta'), bytes('ana'));
    await ana.putInvite(invite(inv, g, life: const Duration(seconds: 3)));
    await Future<void>.delayed(const Duration(seconds: 4));
    await expectLater(beto.enter(g, inv, bytes('beto')), failsSomehow);
    await expectLater(beto.read(g), failsWith(GroupError.expelled));
    await ana.deleteInvite(inv);
    await ana.deleteGroup(g);
  });
}

abstract final class _Spent {
  static int reads = 0, writes = 0;
}
