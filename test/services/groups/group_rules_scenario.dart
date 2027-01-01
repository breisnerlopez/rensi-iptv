// Las reglas, ejercitadas con el cliente de verdad. El MISMO guion corre en la
// suite normal contra el simulador (`tool/fake_grupos/fake_firestore.dart`,
// que las reescribe a mano) y, a mano, contra el emulador oficial y el
// proyecto real (`group_real_rules_test.dart`): si el simulador y las reglas
// publicadas dejan de decir lo mismo, uno de los dos falla.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';

import 'group_backend_contract.dart';

/// Dónde corre el guion.
abstract class RulesLab {
  FirestoreGroupBackend device();

  /// La hora del servicio.
  DateTime get now;

  /// Deja pasar el tiempo: de verdad, o moviendo el reloj del simulador.
  Future<void> wait(Duration time);

  /// Envejece un grupo [time]: en el simulador pasa el tiempo; en el
  /// emulador se atrasan, con su acceso de administración, las fechas que
  /// miran las reglas (la señal de cada aparato y desde cuándo lo lleva
  /// quien lo lleva). Solo si [canTravel].
  Future<void> age(String groupId, List<String> devices, Duration time);

  /// Se puede esperar un minuto (en el proyecto real no se hace por defecto).
  bool get canWait;

  /// Se pueden saltar semanas (con reloj simulado, o en el emulador).
  bool get canTravel;

  /// Admite muchas identidades (en el proyecto real, no).
  bool get canCrowd;

  final _random = Random.secure();
  String id(String prefix) => '$prefix-prueba-'
      '${List.generate(12, (_) => _random.nextInt(16).toRadixString(16)).join()}';

  GroupInvite invite(String inviteId, String groupId,
          {Duration life = const Duration(hours: 1)}) =>
      GroupInvite(
        id: inviteId,
        groupId: groupId,
        wrappedKey: bytes('clave-envuelta'),
        expires: now.add(life),
      );

  GroupInvite mine(String inviteId, String groupId, GroupBackend from,
          {Duration life = const Duration(minutes: 9)}) =>
      GroupInvite(
        id: inviteId,
        groupId: groupId,
        wrappedKey: bytes('clave-y-semilla'),
        expires: now.add(life),
        person: from.person.id,
      );
}

/// Un grupo de principio a fin.
Future<void> wholeGroupScenario(RulesLab lab) async {
    final ana = lab.device(), beto = lab.device(), caro = lab.device(), intruso = lab.device();
    final g = lab.id('g'), inv = lab.id('i');

    // Crear: grupo, dueño, persona y cabecera, de una vez.
    await ana.make(g, bytes('meta'), bytes('ana'));
    final a = await ana.signIn();
    var info = await ana.group(g);
    expect(info.ownerId, a);
    expect([info.gen, info.persons, info.devices], [1, 1, 1]);
    await expectLater(ana.make(lab.id('g'), bytes('meta'), bytes('ana')),
        failsWith(GroupError.alreadyOwner));

    // Quien no es miembro no lee ni escribe.
    await expectLater(intruso.read(g), failsWith(GroupError.expelled));
    await expectLater(intruso.put(g, GroupPart.progress, bytes('x')),
        failsWith(GroupError.expelled));
    await expectLater(intruso.enter(g, 'no-existe', bytes('x')), failsSomehow);
    await expectLater(
        intruso.putInvite(lab.invite(lab.id('i'), g)), failsWith(GroupError.notOwner));
    await expectLater(intruso.putInvite(lab.mine(lab.id('i'), g, intruso)),
        failsWith(GroupError.notOwner));
    await expectLater(intruso.claim(g), failsSomehow);

    // Invitar y entrar.
    await expectLater(
        ana.putInvite(lab.invite(lab.id('i'), g, life: const Duration(days: 8))),
        failsSomehow);
    await ana.putInvite(lab.invite(inv, g));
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
            lab.mine(lab.id('i'), g, beto, life: const Duration(minutes: 11))),
        failsSomehow);
    await expectLater(beto.putInvite(lab.mine(lab.id('i'), g, ana)), failsSomehow);
    final deBeto = lab.id('i');
    await beto.putInvite(lab.mine(deBeto, g, beto));
    // Con ella no entra otra persona.
    await expectLater(
        intruso.join(lab.mine(deBeto, g, beto), bytes('x'),
            GroupSeat(person: intruso.person.id, lock: intruso.person.lock(0))),
        failsSomehow);
    final tv = lab.device()..person = beto.person;
    await tv.enter(g, deBeto, bytes('tv de beto'));
    expect(await caro.findInvite(deBeto), isNull, reason: 'de un solo uso');
    info = await ana.group(g);
    expect([info.persons, info.devices], [3, 4]);
    expect((await ana.seat(g, beto.person.id))!.devices, 2);

    // Con la invitación general nadie entra como otro que ya está.
    await expectLater(
        intruso.join(
            lab.invite(inv, g),
            bytes('x'),
            GroupSeat(
              person: beto.person.id,
              lock: intruso.person.lock(1),
              index: 1,
              proof: intruso.person.proof(0),
            )),
        failsSomehow);
    // Caro restaura su copia en otro aparato: vuelve a su sitio.
    final caro2 = lab.device()..person = caro.person;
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
        ana.putInvite(lab.invite(lab.id('i'), g)), failsWith(GroupError.notOwner));
    await beto.transfer(g, a);
    expect((await caro2.group(g)).ownerId, a);

    // Solo quien lleva el grupo quita a otro; el quitado no vuelve.
    await expectLater(
        beto.remove(g, c2, ban: true), failsWith(GroupError.notOwner));
    await expectLater(beto.deleteGroup(g), failsWith(GroupError.notOwner));
    await ana.remove(g, c2, ban: true);
    await expectLater(caro2.read(g), failsWith(GroupError.expelled));
    await expectLater(
        caro2.enter(g, inv, bytes('caro')), failsWith(GroupError.banned));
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
    if (lab.canWait) {
      await ana.put(g, GroupPart.progress, bytes('uno'));
      await lab.wait(const Duration(seconds: 62));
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
    final g2 = lab.id('g'), inv2 = lab.id('i');
    await ana.make(g2, bytes('meta'), bytes('ana'));
    await ana.putInvite(lab.invite(inv2, g2));
    await beto.enter(g2, inv2, bytes('beto'));
    await ana.remove(g2, a);
    await beto.claim(g2);
    expect((await beto.group(g2)).ownerId, b);
    await beto.deleteGroup(g2);
    await expectLater(beto.group(g2), failsWith(GroupError.gone));
    // Ana, que ya no lleva ninguno, puede crear otro.
    final g3 = lab.id('g');
    await ana.make(g3, bytes('meta'), bytes('ana'));
    await ana.deleteGroup(g3);
}

/// Caben ocho personas, y cuatro aparatos por persona.
Future<void> crowdScenario(RulesLab lab) async {
    final ana = lab.device();
    final g = lab.id('g'), inv = lab.id('i');
    await ana.make(g, bytes('meta'), bytes('ana'));
    await ana.putInvite(lab.invite(inv, g));
    for (var i = 0; i < 7; i++) {
      await lab.device().enter(g, inv, bytes('m$i'));
    }
    await expectLater(
        lab.device().enter(g, inv, bytes('noveno')), failsWith(GroupError.full));
    expect(await ana.read(g), hasLength(8));
    for (var i = 0; i < 3; i++) {
      final code = lab.id('i');
      await ana.putInvite(lab.mine(code, g, ana));
      await (lab.device()..person = ana.person).enter(g, code, bytes('ana $i'));
    }
    final last = lab.id('i');
    await ana.putInvite(lab.mine(last, g, ana));
    await expectLater(
        (lab.device()..person = ana.person).enter(g, last, bytes('ana 5')),
        failsWith(GroupError.tooManyDevices));
    final info = await ana.group(g);
    expect([info.persons, info.devices], [8, 11]);
    await ana.deleteInvite(last);
    await ana.deleteInvite(inv);
    await ana.deleteGroup(g);
}

/// Una invitación caducada ya no sirve.
Future<void> expiredInviteScenario(RulesLab lab) async {
    final ana = lab.device(), beto = lab.device();
    final g = lab.id('g'), inv = lab.id('i');
    await ana.make(g, bytes('meta'), bytes('ana'));
    await ana.putInvite(lab.invite(inv, g, life: const Duration(seconds: 3)));
    await lab.wait(const Duration(seconds: 4));
    await expectLater(
        beto.enter(g, inv, bytes('beto')), failsWith(GroupError.codeExpired));
    await expectLater(beto.read(g), failsWith(GroupError.expelled));
    await ana.deleteInvite(inv);
    await ana.deleteGroup(g);
}

/// Lo que intentaría un cliente modificado: escrituras tal cual, sin pasar
/// por lo que el cliente de verdad se prohíbe a sí mismo.
Future<void> hostileScenario(RulesLab lab) async {
  final ana = lab.device(), beto = lab.device(), caro = lab.device();
  final g = lab.id('g'), inv = lab.id('i');
  await ana.make(g, bytes('meta'), bytes('ana'));
  await ana.putInvite(lab.invite(inv, g));
  await beto.enter(g, inv, bytes('beto'));
  await caro.enter(g, inv, bytes('caro'));
  final a = await ana.signIn(), b = await beto.signIn(), c = await caro.signIn();
  Map<String, dynamic> del(String path) => {'delete': ana.debugName(path)};
  Map<String, dynamic> out(String who, {int n = -1, int pn = -1}) => {
        'update': {
          'name': ana.debugName('groups/$g'),
          'fields': {
            'out': {'stringValue': who},
          },
        },
        'updateMask': {
          'fieldPaths': ['out'],
        },
        'updateTransforms': [
          for (final e in {'n': n, 'pn': pn, 'gen': 1}.entries)
            {
              'fieldPath': e.key,
              'increment': {'integerValue': '${e.value}'},
            },
        ],
      };

  // Borrar el grupo con gente dentro (para volver a crearlo con el mismo
  // identificador y que los de antes no cuenten): no.
  expect(await ana.debugCommit([del('groups/$g'), del('owners/$a')]), isFalse);
  expect((await ana.group(g)).devices, 3);

  // Sacar a dos de una vez, apuntando uno: no.
  for (final n in [-1, -2]) {
    expect(
        await ana.debugCommit([
          del('groups/$g/members/$b'),
          del('groups/$g/members/$c'),
          del('groups/$g/persons/${beto.person.id}'),
          if (n == -2) del('groups/$g/persons/${caro.person.id}'),
          out(b, n: n, pn: n),
        ]),
        isFalse);
  }
  expect(await ana.read(g), hasLength(3));

  // Entrar colando algo más que los contadores en el grupo (un `out`
  // enorme, que luego leería todo el mundo): no. Sin eso, la misma escritura
  // entra: la negativa es por el campo.
  final dora = lab.device();
  final d = await dora.signIn();
  List<Map<String, dynamic>> entering({String? extra}) => [
        {
          'update': {
            'name': ana.debugName('groups/$g/members/$d'),
            'fields': {
              'blob': {'bytesValue': 'ZG9yYQ=='},
              'inv': {'stringValue': inv},
              'v': {'integerValue': '1'},
              'p': {'stringValue': dora.person.id},
            },
          },
          'updateTransforms': [
            {'fieldPath': 'at', 'setToServerValue': 'REQUEST_TIME'},
          ],
          'currentDocument': {'exists': false},
        },
        {
          'update': {
            'name': ana.debugName('groups/$g/persons/${dora.person.id}'),
            'fields': {
              'n': {'integerValue': '1'},
              'h': {'stringValue': dora.person.lock(0)},
              'i': {'integerValue': '0'},
            },
          },
          'currentDocument': {'exists': false},
        },
        if (extra == null)
          {
            'transform': {
              'document': ana.debugName('groups/$g'),
              'fieldTransforms': [
                for (final k in ['n', 'pn', 'gen'])
                  {
                    'fieldPath': k,
                    'increment': {'integerValue': '1'},
                  },
              ],
            },
          }
        else
          out(extra, n: 1, pn: 1),
      ];
  expect(await dora.debugCommit(entering(extra: 'x' * 100000)), isFalse);
  expect(await dora.debugCommit(entering(extra: d)), isFalse);
  expect(await dora.debugCommit(entering()), isTrue);
  expect((await ana.group(g)).devices, 4);
  await ana.remove(g, d);

  // Borrar lo recién escrito para volver a crearlo sin esperar: no. Tampoco
  // quien lleva el grupo.
  await beto.put(g, GroupPart.progress, bytes('uno'));
  expect(await beto.debugCommit([del('groups/$g/members/$b.p')]), isFalse);
  await ana.put(g, GroupPart.list, bytes('lista'));
  expect(await ana.debugCommit([del('groups/$g/members/$a.l')]), isFalse);
  await beto.putWatch(g, bytes('veo algo'));
  await expectLater(beto.clearWatch(g), failsWith(GroupError.server));
  expect(await ana.readWatch(g), hasLength(1));

  // El nombre (cifrado) solo lo cambia quien lleva el grupo.
  await expectLater(
      beto.setMeta(g, bytes('otro')), failsWith(GroupError.notOwner));
  await expectLater(ana.setMeta(g, Uint8List(2049)), failsSomehow);
  await ana.setMeta(g, bytes('nombre nuevo'));
  expect(String.fromCharCodes((await caro.group(g)).meta), 'nombre nuevo');
  // Y no a ráfagas.
  await expectLater(
      ana.setMeta(g, bytes('otra vez')), failsWith(GroupError.server));

  // Al vetado se le dice que lo está.
  await ana.remove(g, c, ban: true);
  await expectLater(
      caro.enter(g, inv, bytes('caro')), failsWith(GroupError.banned));

  // Recién traspasado, nadie lo recoge aunque la cabecera de quien lo recibe
  // sea vieja: tiene 45 días para dar señal.
  await ana.transfer(g, b);
  await expectLater(ana.claim(g), failsWith(GroupError.notOwner));
  // La invitación de quien lo llevaba deja de valer en el acto, y quien lo
  // lleva ahora puede anularla.
  final eva = lab.device();
  await expectLater(
      eva.enter(g, inv, bytes('eva')), failsWith(GroupError.codeExpired));
  // Otro cualquiera, no.
  await eva.deleteInvite(inv);
  expect(await eva.findInvite(inv), isNotNull);
  await beto.deleteInvite(inv);
  expect(await eva.findInvite(inv), isNull);
  var owner = beto;
  if (lab.canTravel) {
    await lab.age(g, [a, b], const Duration(days: 40));
    await expectLater(ana.claim(g), failsWith(GroupError.notOwner));
    await lab.age(g, [a, b], const Duration(days: 6));
    await ana.claim(g);
    // Ahora las dos cabeceras tienen 46 días. Ana lo pasa a Beto y, antes de
    // que Beto se entere, intenta quedárselo otra vez (o lo intenta Caro, o
    // cualquiera): no.
    await ana.transfer(g, b);
    await expectLater(ana.claim(g), failsWith(GroupError.notOwner));
    await lab.age(g, [a, b], const Duration(days: 46));
    await ana.claim(g);
    owner = ana;
  }

  // Quien lo lleva sale (su cabecera ya no está) y pretende borrarlo con
  // otro aparato dentro: no. Lo recoge quien queda.
  final g4 = lab.id('g'), inv4 = lab.id('i');
  final eli = lab.device(), fer = lab.device();
  await eli.make(g4, bytes('meta'), bytes('eli'));
  await eli.putInvite(lab.invite(inv4, g4));
  await fer.enter(g4, inv4, bytes('fer'));
  final e = await eli.signIn();
  await eli.remove(g4, e);
  expect(
      await eli.debugCommit([
        {'delete': eli.debugName('groups/$g4')},
        {'delete': eli.debugName('owners/$e')},
      ]),
      isFalse);
  expect((await fer.group(g4)).devices, 1);
  await fer.claim(g4);
  await eli.deleteInvite(inv4);
  await fer.deleteGroup(g4);

  // Borrado de verdad: no queda nada, y ese identificador vuelve a valer
  // para un grupo nuevo, vacío.
  await ana.deleteInvite(inv);
  await owner.deleteGroup(g);
  await expectLater(owner.group(g), failsWith(GroupError.gone));
  await expectLater(ana.read(g), failsWith(GroupError.expelled));
  await expectLater(beto.read(g), failsWith(GroupError.expelled));
  await owner.make(g, bytes('meta'), bytes('otra vez'));
  expect(await owner.read(g), hasLength(1));
  expect((await owner.group(g)).devices, 1);
  // Borrarlo dejando dentro la cabecera propia (para seguir «dentro» de lo
  // que se cree después con ese identificador): no.
  expect(
      await owner.debugCommit(
          [del('groups/$g'), del('owners/${await owner.signIn()}')]),
      isFalse);
  await owner.deleteGroup(g);
}
