// Las reglas publicadas (`docs/dev/grupos.rules`) contra un Firestore de
// verdad. NO corre en la suite normal: hay que pedirlo.
//
// Emulador oficial, en este equipo y sin cuenta (ver docs/dev/grupos.md):
//   GRUPOS_EMULADOR=1 flutter test test/services/groups/group_real_rules_test.dart
//
// Proyecto real, a mano y de tarde en tarde (gasta ~60 lecturas y ~40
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
    for (final d in devices) {
      try {
        await d.deleteAccount();
      } catch (_) {}
    }
    client.close();
    if (config != null) {
      // ignore: avoid_print
      print('Gastado: ${_Spent.reads} lecturas y ${_Spent.writes} escrituras '
          '(${devices.length} identidades, ya borradas).');
    }
  });

  test('un grupo de principio a fin, con las reglas de verdad', () async {
    if (config == null) {
      markTestSkipped('solo a mano: GRUPOS_EMULADOR=1 o GRUPOS_REAL=1');
      return;
    }
    final ana = device(), beto = device(), caro = device(), intruso = device();
    final g = id('g'), inv = id('i');

    // Crear: grupo, dueño y cabecera, de una vez.
    await ana.createGroup(g, bytes('meta'), bytes('ana'));
    final a = await ana.signIn();
    final info = await ana.group(g);
    expect(info.ownerId, a);
    expect(info.gen, 1);
    await expectLater(ana.createGroup(id('g'), bytes('meta'), bytes('ana')),
        failsWith(GroupError.alreadyOwner));

    // Quien no es miembro no lee ni escribe.
    await expectLater(intruso.read(g), failsWith(GroupError.expelled));
    await expectLater(intruso.put(g, GroupPart.progress, bytes('x')),
        failsWith(GroupError.expelled));
    await expectLater(intruso.join(g, 'no-existe', bytes('x')), failsSomehow);
    await expectLater(
        intruso.putInvite(invite(id('i'), g)), failsWith(GroupError.notOwner));

    // Invitar y entrar.
    await expectLater(
        ana.putInvite(invite(id('i'), g, life: const Duration(days: 8))),
        failsSomehow);
    await ana.putInvite(invite(inv, g));
    expect((await beto.findInvite(inv))!.groupId, g);
    await beto.join(g, inv, bytes('beto'));
    await expectLater(beto.join(g, inv, bytes('beto')), failsSomehow);
    await caro.join(g, inv, bytes('caro'));
    expect((await ana.group(g)).gen, 3);

    // Cada uno, sus tres documentos; los demás los leen.
    await beto.put(g, GroupPart.progress, bytes('avances'));
    await beto.put(g, GroupPart.list, bytes('lista'));
    final b = await beto.signIn(), c = await caro.signIn();
    final all = await ana.read(g);
    expect(all, hasLength(5));
    expect({
      for (final d in all)
        if (d.memberId == b) d.part: String.fromCharCodes(d.blob),
    }, {
      GroupPart.head: 'beto',
      GroupPart.progress: 'avances',
      GroupPart.list: 'lista',
    });

    // Solo lo nuevo, y sin novedades, nada.
    final since = all.map((d) => d.at).reduce(max);
    expect(await ana.read(g, since: since), isEmpty);
    await caro.put(g, GroupPart.list, bytes('lista de caro'));
    final fresh = await ana.read(g, since: since);
    expect(fresh.single.memberId, c);
    expect(fresh.single.part, GroupPart.list);

    // El mismo documento, no dos veces en un minuto; y no es una expulsión.
    await expectLater(beto.put(g, GroupPart.progress, bytes('otra vez')),
        failsWith(GroupError.server));
    await expectLater(
        beto.put(g, GroupPart.head, bytes('beto 2')), failsWith(GroupError.server));
    // Ni un documento desmesurado, aunque el cliente no lo frenara.
    await expectLater(ana.put(g, GroupPart.progress, Uint8List(200001)),
        failsWith(GroupError.tooLarge));

    // Solo quien creó el grupo quita a otro; el quitado no vuelve.
    await expectLater(
        beto.remove(g, c, ban: true), failsWith(GroupError.notOwner));
    await expectLater(beto.deleteGroup(g), failsWith(GroupError.notOwner));
    await ana.remove(g, c, ban: true);
    await expectLater(caro.read(g), failsWith(GroupError.expelled));
    await expectLater(
        caro.join(g, inv, bytes('caro')), failsWith(GroupError.expelled));
    expect((await ana.read(g)).where((d) => d.memberId == c), isEmpty);

    // Beto sale y no deja nada.
    await beto.remove(g, b);
    expect((await ana.read(g)).single.memberId, a);
    expect((await ana.group(g)).gen, 5);

    // Pasado el minuto, lo mío se actualiza (cabecera incluida).
    if (isEmulator || Platform.environment['GRUPOS_ESPERA'] == '1') {
      await ana.put(g, GroupPart.progress, bytes('uno'));
      await Future<void>.delayed(const Duration(seconds: 62));
      await ana.put(g, GroupPart.progress, bytes('dos'));
      await ana.put(g, GroupPart.head, bytes('ana 2'));
      expect({
        for (final d in await ana.read(g)) d.part: String.fromCharCodes(d.blob),
      }, {
        GroupPart.head: 'ana 2',
        GroupPart.progress: 'dos',
      });
    }

    // Borrar: no queda nada, y puedo crear otro.
    await ana.deleteInvite(inv);
    expect(await beto.findInvite(inv), isNull);
    await ana.deleteGroup(g);
    await expectLater(ana.group(g), failsWith(GroupError.gone));
    await expectLater(ana.read(g), failsWith(GroupError.expelled));
    final g2 = id('g');
    await ana.createGroup(g2, bytes('meta'), bytes('ana'));
    await ana.deleteGroup(g2);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('caben ocho y ni uno más (solo en el emulador: son nueve identidades)',
      () async {
    if (config == null || !isEmulator) {
      markTestSkipped('solo con GRUPOS_EMULADOR=1');
      return;
    }
    final ana = device();
    final g = id('g'), inv = id('i');
    await ana.createGroup(g, bytes('meta'), bytes('ana'));
    await ana.putInvite(invite(inv, g));
    for (var i = 0; i < 7; i++) {
      await device().join(g, inv, bytes('m$i'));
    }
    await expectLater(
        device().join(g, inv, bytes('noveno')), failsWith(GroupError.full));
    expect(await ana.read(g), hasLength(8));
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
    await ana.createGroup(g, bytes('meta'), bytes('ana'));
    await ana.putInvite(invite(inv, g, life: const Duration(seconds: 3)));
    await Future<void>.delayed(const Duration(seconds: 4));
    await expectLater(beto.join(g, inv, bytes('beto')), failsSomehow);
    await expectLater(beto.read(g), failsWith(GroupError.expelled));
    await ana.deleteInvite(inv);
    await ana.deleteGroup(g);
  });
}

abstract final class _Spent {
  static int reads = 0, writes = 0;
}
