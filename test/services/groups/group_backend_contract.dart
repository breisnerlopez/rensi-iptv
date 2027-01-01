import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';
import 'package:rensi_iptv/services/groups/group_person.dart';
import 'package:rensi_iptv/services/groups/group_watch.dart';

import '../../../tool/fake_grupos/fake_firestore.dart';
import '../../../tool/fake_grupos/memory_group_backend.dart';
import '../../../tool/fake_grupos/serve.dart';

/// Un servicio de grupos y los aparatos que hablan con él.
abstract class GroupWorld {
  DateTime now = DateTime.utc(2027, 1, 10, 20);
  void advance(Duration d) => now = now.add(d);

  /// Lo que haga falta antes y después de cada prueba.
  Future<void> start() async {}
  Future<void> stop() async {}

  /// Un aparato nuevo, con su propia identidad.
  GroupBackend device();

  set offline(bool on);
  set exhausted(bool on);

  /// Lo que el servicio ha cobrado en total.
  int get reads;
  int get writes;

  /// No queda ningún documento de grupos.
  bool get isEmpty;
}

class MemoryWorld extends GroupWorld {
  late final server = MemoryGroupServer(clock: () => now);

  @override
  GroupBackend device() => MemoryGroupBackend(server);
  @override
  set offline(bool on) => server.offline = on;
  @override
  set exhausted(bool on) => server.exhausted = on;
  @override
  int get reads => server.reads;
  @override
  int get writes => server.writes;
  @override
  bool get isEmpty =>
      server.groups.isEmpty &&
      server.docs.isEmpty &&
      server.owners.isEmpty &&
      server.watch.isEmpty;
}

class MemoryIdentity extends GroupIdentityStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> delete() async => value = null;
}

/// El cliente REST de verdad contra Firestore simulado, sin red.
class FirestoreWorld extends GroupWorld {
  late final server = FakeFirestore(clock: () => now);
  bool _offline = false;

  GroupConfig get config => const GroupConfig().withQaBase('http://fake');

  http.Client get client => MockClient((request) async {
        if (_offline) throw http.ClientException('sin red');
        final r = await server.handle(
            request.method, request.url, request.headers, request.body);
        return http.Response.bytes(utf8.encode(r.text), r.status, headers: {
          'content-type': 'application/json; charset=utf-8',
          'date': _httpDate(r.date),
        });
      });

  static String _httpDate(DateTime t) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', //
      'Nov', 'Dec',
    ];
    final u = t.toUtc();
    String two(int n) => '$n'.padLeft(2, '0');
    return '${days[u.weekday - 1]}, ${two(u.day)} ${months[u.month - 1]} '
        '${u.year} ${two(u.hour)}:${two(u.minute)}:${two(u.second)} GMT';
  }

  FirestoreGroupBackend deviceWith(MemoryIdentity identity) =>
      FirestoreGroupBackend(
        config: config,
        client: client,
        identity: identity,
        clock: () => now,
      );

  @override
  GroupBackend device() => deviceWith(MemoryIdentity());
  @override
  set offline(bool on) => _offline = on;
  @override
  set exhausted(bool on) => server.exhausted = on;
  @override
  int get reads => server.reads;
  @override
  int get writes => server.writes;
  @override
  bool get isEmpty => server.docs.isEmpty;
}

/// Lo mismo, pero por la red de verdad: el servidor de
/// `tool/fake_grupos/serve.dart` escuchando en 127.0.0.1.
class LoopbackWorld extends FirestoreWorld {
  HttpServer? _server;
  final _clients = <http.Client>[];

  @override
  Future<void> start() async =>
      _server = await serveFakeFirestore(server);

  @override
  Future<void> stop() async {
    for (final c in _clients) {
      c.close();
    }
    await _server?.close(force: true);
  }

  @override
  GroupConfig get config =>
      const GroupConfig().withQaBase('http://127.0.0.1:${_server!.port}/');

  @override
  http.Client get client {
    final real = http.Client();
    _clients.add(real);
    return MockClient.streaming((request, body) async {
      // «Sin red»: un puerto de este equipo donde no escucha nadie.
      if (!_offline) return real.send(_copy(request, await body.toBytes()));
      throw const SocketException('sin red');
    });
  }

  static http.Request _copy(http.BaseRequest r, List<int> body) =>
      http.Request(r.method, r.url)
        ..headers.addAll(r.headers)
        ..bodyBytes = body;
}

final _people = Expando<GroupPerson>();
final _seeds = Random(7);

/// Atajos para las pruebas: cada aparato es, salvo que se diga, una persona
/// distinta.
extension GroupBackendTesting on GroupBackend {
  GroupPerson get person => _people[this] ??= GroupPerson(
      Uint8List.fromList(List.generate(32, (_) => _seeds.nextInt(256))));
  set person(GroupPerson p) => _people[this] = p;

  Future<void> make(String groupId, Uint8List meta, Uint8List head) =>
      createGroup(groupId, meta, head,
          GroupSeat(person: person.id, lock: person.lock(0)));

  /// Entra como lo haría la app: mira la invitación y, si la persona ya
  /// estuvo, vuelve a su sitio.
  Future<void> enter(String groupId, String inviteId, Uint8List head) async {
    final found = await findInvite(inviteId);
    final invite = GroupInvite(
      id: inviteId,
      groupId: groupId,
      wrappedKey: found?.wrappedKey ?? Uint8List(0),
      expires: found?.expires ?? DateTime.utc(2000),
      person: found?.person ?? '',
    );
    final p = person;
    final known = invite.isForDevice ? null : await seat(groupId, p.id);
    return join(
      invite,
      head,
      known == null
          ? GroupSeat(person: p.id, lock: p.lock(0))
          : GroupSeat(
              person: p.id,
              lock: p.lock(known.index + 1),
              index: known.index + 1,
              proof: p.proof(known.index),
            ),
    );
  }
}

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

Matcher failsWith(GroupError error) =>
    throwsA(isA<GroupException>().having((e) => e.error, 'error', error));

Matcher get failsSomehow => throwsA(isA<GroupException>());

/// Lo que cualquier servicio de grupos tiene que cumplir. Es lo mismo que
/// dicen las reglas publicadas, visto desde la app.
void groupBackendContract(String name, GroupWorld Function() make) {
  group('contrato · $name', () {
    late GroupWorld world;
    late GroupBackend ana, beto, caro;

    GroupInvite invite(String id, String groupId,
            {Duration life = const Duration(hours: 48)}) =>
        GroupInvite(
          id: id,
          groupId: groupId,
          wrappedKey: bytes('clave-envuelta'),
          expires: world.now.add(life),
        );

    /// Ana crea `g1` e invita con `inv1`.
    Future<void> casa() async {
      await ana.make('g1', bytes('meta'), bytes('ana'));
      await ana.putInvite(invite('inv1', 'g1'));
    }

    setUp(() async {
      world = make();
      await world.start();
      addTearDown(world.stop);
      ana = world.device();
      beto = world.device();
      caro = world.device();
    });

    test('cada aparato tiene su identidad, y es siempre la misma', () async {
      final a = await ana.signIn(), b = await beto.signIn();
      expect(a, isNot(b));
      expect(await ana.signIn(), a);
      expect(a, isNotEmpty);
    });

    test('la hora es la del servicio y no cuesta lecturas', () async {
      await ana.signIn();
      final reads = world.reads;
      expect((await ana.now()).difference(world.now).inSeconds.abs(),
          lessThan(2));
      expect(world.reads, reads);
    });

    test('quien crea el grupo es su dueño y su primer miembro', () async {
      await ana.make('g1', bytes('meta'), bytes('ana'));
      final info = await ana.group('g1');
      expect(info.ownerId, await ana.signIn());
      expect(utf8.decode(info.meta), 'meta');
      expect(info.gen, 1);
      final docs = await ana.read('g1');
      expect(docs.single.memberId, await ana.signIn());
      expect(docs.single.part, GroupPart.head);
      expect(utf8.decode(docs.single.blob), 'ana');
    });

    test('una identidad, un grupo creado a la vez', () async {
      await ana.make('g1', bytes('meta'), bytes('ana'));
      await expectLater(
          ana.make('g2', bytes('meta'), bytes('ana')),
          failsWith(GroupError.alreadyOwner));
      await expectLater(ana.group('g2'), failsWith(GroupError.gone));
      await ana.deleteGroup('g1');
      await ana.make('g2', bytes('meta'), bytes('ana'));
      expect((await ana.group('g2')).gen, 1);
    });

    test('quien no es miembro no lee ni escribe nada del grupo', () async {
      await casa();
      await expectLater(beto.read('g1'), failsWith(GroupError.expelled));
      for (final part in GroupPart.values) {
        await expectLater(
            beto.put('g1', part, bytes('x')), failsWith(GroupError.expelled));
      }
      await expectLater(
          beto.remove('g1', await ana.signIn()), failsWith(GroupError.notOwner));
      await expectLater(beto.deleteGroup('g1'), failsWith(GroupError.notOwner));
      expect(await ana.read('g1'), hasLength(1));
    });

    test('un grupo que no existe ha desaparecido', () async {
      await expectLater(ana.group('nada'), failsWith(GroupError.gone));
    });

    test('invitación: solo el dueño la crea; cualquiera que tenga su id la '
        'lee', () async {
      await casa();
      final got = (await beto.findInvite('inv1'))!;
      expect(got.groupId, 'g1');
      expect(utf8.decode(got.wrappedKey), 'clave-envuelta');
      expect(got.expires.difference(world.now), const Duration(hours: 48));
      expect(await beto.findInvite('otra'), isNull);
      await expectLater(
          beto.putInvite(invite('inv2', 'g1')), failsWith(GroupError.notOwner));
      expect(await caro.findInvite('inv2'), isNull);
    });

    test('una invitación no puede durar más de siete días ni nacer caducada',
        () async {
      await casa();
      await expectLater(
          ana.putInvite(invite('larga', 'g1', life: const Duration(days: 8))),
          failsSomehow);
      await expectLater(
          ana.putInvite(
              invite('muerta', 'g1', life: const Duration(minutes: -1))),
          failsSomehow);
      expect(await beto.findInvite('larga'), isNull);
      expect(await beto.findInvite('muerta'), isNull);
    });

    test('anular una invitación: solo quien la creó; la que no existe no '
        'molesta', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      try {
        await beto.deleteInvite('inv1');
      } on GroupException catch (e) {
        expect(e.error, GroupError.notOwner);
      }
      expect(await caro.findInvite('inv1'), isNotNull);
      await ana.deleteInvite('inv1');
      expect(await caro.findInvite('inv1'), isNull);
      await ana.deleteInvite('inv1');
    });

    test('con invitación viva se entra, y consta en el grupo', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      expect((await ana.group('g1')).gen, 2);
      final docs = await beto.read('g1');
      expect({for (final d in docs) utf8.decode(d.blob)}, {'ana', 'beto'});
      expect(docs.every((d) => d.part == GroupPart.head), isTrue);
    });

    test('no se entra dos veces, ni sin invitación, ni con la de otro grupo, '
        'ni con una caducada', () async {
      await casa();
      await beto.make('g2', bytes('meta'), bytes('beto'));
      await beto.putInvite(invite('inv-de-g2', 'g2'));
      await expectLater(
          caro.enter('g1', 'no-existe', bytes('caro')), failsSomehow);
      await expectLater(
          caro.enter('g1', 'inv-de-g2', bytes('caro')), failsSomehow);
      await expectLater(caro.enter('g1', '', bytes('caro')), failsSomehow);
      world.advance(const Duration(hours: 49));
      await expectLater(caro.enter('g1', 'inv1', bytes('caro')), failsSomehow);
      await expectLater(caro.read('g1'), failsWith(GroupError.expelled));
      expect((await ana.group('g1')).gen, 1);
      // Con una nueva sí; y repetir no la mete otra vez.
      await ana.putInvite(invite('inv3', 'g1'));
      await caro.enter('g1', 'inv3', bytes('caro'));
      await expectLater(caro.enter('g1', 'inv3', bytes('caro')), failsSomehow);
      expect((await ana.group('g1')).gen, 2);
    });

    test('caben ocho personas y ni una más', () async {
      await casa();
      for (var i = 0; i < 7; i++) {
        await world.device().enter('g1', 'inv1', bytes('m$i'));
      }
      await expectLater(world.device().enter('g1', 'inv1', bytes('novena')),
          failsWith(GroupError.full));
      final info = await ana.group('g1');
      expect([info.persons, info.devices], [8, 8]);
      expect(await ana.read('g1'), hasLength(8));
    });

    GroupInvite mine(String id, GroupBackend from,
            {Duration life = const Duration(minutes: 9)}) =>
        GroupInvite(
          id: id,
          groupId: 'g1',
          wrappedKey: bytes('clave-y-semilla'),
          expires: world.now.add(life),
          person: from.person.id,
        );

    test('otro aparato mío: cualquier miembro se invita a sí mismo, entra '
        'como la misma persona y el código se gasta', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      // Beto no lleva el grupo, pero mete su otro aparato.
      await beto.putInvite(mine('mio', beto));
      final tv = world.device()..person = beto.person;
      await tv.enter('g1', 'mio', bytes('tv de beto'));
      final info = await ana.group('g1');
      expect([info.persons, info.devices, info.gen], [2, 3, 3]);
      final heads = {
        for (final d in await ana.read('g1'))
          if (d.part == GroupPart.head) d.memberId: d.person,
      };
      expect(heads[await tv.signIn()], beto.person.id);
      expect(heads[await beto.signIn()], beto.person.id);
      expect(heads[await ana.signIn()], ana.person.id);
      expect((await ana.seat('g1', beto.person.id))!.devices, 2);
      // De un solo uso.
      expect(await caro.findInvite('mio'), isNull);
      final otra = world.device()..person = beto.person;
      await expectLater(otra.enter('g1', 'mio', bytes('x')), failsSomehow);
    });

    test('la invitación de aparato no sirve para meter a otra persona, ni '
        'dura más de diez minutos, ni se hace a nombre de otro', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await expectLater(
          beto.putInvite(mine('larga', beto, life: const Duration(minutes: 11))),
          failsSomehow);
      await expectLater(beto.putInvite(mine('de-ana', ana)), failsSomehow);
      await expectLater(caro.putInvite(mine('de-fuera', caro)), failsSomehow);
      await beto.putInvite(mine('mio', beto));
      // Caro la usa diciendo ser ella misma: no entra.
      await expectLater(
          caro.join(mine('mio', beto), bytes('caro'),
              GroupSeat(person: caro.person.id, lock: caro.person.lock(0))),
          failsSomehow);
      await expectLater(caro.read('g1'), failsWith(GroupError.expelled));
      expect((await ana.group('g1')).persons, 2);
      // Caducada tampoco.
      world.advance(const Duration(minutes: 10));
      final tv = world.device()..person = beto.person;
      await expectLater(tv.enter('g1', 'mio', bytes('tv')), failsSomehow);
    });

    test('con la invitación general no se entra como alguien que ya está',
        () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      // Caro conoce la etiqueta de Beto (la ve cualquier miembro), no su
      // semilla.
      final fake = GroupPerson(Uint8List(32));
      await expectLater(
          caro.join(
              GroupInvite(
                  id: 'inv1',
                  groupId: 'g1',
                  wrappedKey: Uint8List(0),
                  expires: world.now),
              bytes('caro'),
              GroupSeat(
                person: beto.person.id,
                lock: fake.lock(1),
                index: 1,
                proof: fake.proof(0),
              )),
          failsSomehow);
      await expectLater(
          caro.join(
              GroupInvite(
                  id: 'inv1',
                  groupId: 'g1',
                  wrappedKey: Uint8List(0),
                  expires: world.now),
              bytes('caro'),
              GroupSeat(person: beto.person.id, lock: fake.lock(0))),
          failsSomehow);
      expect((await ana.seat('g1', beto.person.id))!.devices, 1);
    });

    test('quien restaura su copia vuelve a su sitio: misma persona, y la '
        'prueba no sirve dos veces', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      final nuevo = world.device()..person = beto.person;
      await nuevo.enter('g1', 'inv1', bytes('beto, restaurado'));
      final info = await ana.group('g1');
      expect([info.persons, info.devices], [2, 3]);
      final seat = (await ana.seat('g1', beto.person.id))!;
      expect([seat.devices, seat.index], [2, 1]);
      // Quien vio pasar la prueba no puede repetirla.
      await expectLater(
          caro.join(
              GroupInvite(
                  id: 'inv1',
                  groupId: 'g1',
                  wrappedKey: Uint8List(0),
                  expires: world.now),
              bytes('caro'),
              GroupSeat(
                person: beto.person.id,
                lock: GroupPerson(Uint8List(32)).lock(0),
                index: 2,
                proof: beto.person.proof(0),
              )),
          failsSomehow);
      // Y con la siguiente, otra vez.
      final otro = world.device()..person = beto.person;
      await otro.enter('g1', 'inv1', bytes('tercero'));
      expect((await ana.seat('g1', beto.person.id))!.devices, 3);
    });

    test('una persona, cuatro aparatos como mucho', () async {
      await casa();
      for (var i = 0; i < 3; i++) {
        await ana.putInvite(mine('mio$i', ana));
        final d = world.device()..person = ana.person;
        await d.enter('g1', 'mio$i', bytes('ana $i'));
      }
      await ana.putInvite(mine('mio4', ana));
      final quinto = world.device()..person = ana.person;
      await expectLater(quinto.enter('g1', 'mio4', bytes('ana 5')),
          failsWith(GroupError.tooManyDevices));
      final info = await ana.group('g1');
      expect([info.persons, info.devices], [1, 4]);
    });

    test('un aparato quita a otro de su misma persona, y a nadie más',
        () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await caro.enter('g1', 'inv1', bytes('caro'));
      final viejo = world.device()..person = beto.person;
      await viejo.enter('g1', 'inv1', bytes('el de antes'));
      await viejo.put('g1', GroupPart.progress, bytes('p'));
      await expectLater(caro.remove('g1', await viejo.signIn()),
          failsWith(GroupError.notOwner));
      await expectLater(
          beto.remove('g1', await caro.signIn()), failsWith(GroupError.notOwner));
      await beto.remove('g1', await viejo.signIn());
      final info = await ana.group('g1');
      expect([info.persons, info.devices], [3, 3]);
      expect((await ana.seat('g1', beto.person.id))!.devices, 1);
      expect(
          (await ana.read('g1')).where((d) => d.memberId == _idOf(viejo)),
          isEmpty);
      await expectLater(viejo.read('g1'), failsWith(GroupError.expelled));
      // El último aparato de una persona se lleva a la persona.
      await beto.remove('g1', await beto.signIn());
      expect(await ana.seat('g1', beto.person.id), isNull);
      expect((await ana.group('g1')).persons, 2);
    });

    test('las invitaciones de quien ya no está dejan de valer', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await beto.putInvite(mine('mio', beto));
      await ana.remove('g1', await beto.signIn(), ban: true);
      final tv = world.device()..person = beto.person;
      await expectLater(tv.enter('g1', 'mio', bytes('tv')), failsSomehow);
      await expectLater(tv.read('g1'), failsWith(GroupError.expelled));
    });

    test('traspaso: quien lleva el grupo lo pasa a otro miembro, y desde '
        'entonces manda el otro', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await caro.enter('g1', 'inv1', bytes('caro'));
      final b = await beto.signIn(), c = await caro.signIn();
      await expectLater(
          beto.transfer('g1', c), failsWith(GroupError.notOwner));
      await expectLater(
          ana.transfer('g1', 'nadie'), failsWith(GroupError.notOwner));
      await ana.transfer('g1', b);
      final info = await caro.group('g1');
      expect(info.ownerId, b);
      expect(info.gen, 4);
      // Ana ya no invita ni quita; Beto sí.
      await expectLater(
          ana.putInvite(invite('inv2', 'g1')), failsWith(GroupError.notOwner));
      await expectLater(
          ana.remove('g1', c, ban: true), failsWith(GroupError.notOwner));
      await beto.putInvite(invite('inv3', 'g1'));
      await beto.remove('g1', c, ban: true);
      // Ana queda libre para crear otro; Beto, no.
      await ana.remove('g1', await ana.signIn());
      await ana.make('g2', bytes('meta'), bytes('ana'));
      await expectLater(beto.make('g3', bytes('meta'), bytes('beto')),
          failsWith(GroupError.alreadyOwner));
    });

    test('no se traspasa a quien ya lleva otro grupo', () async {
      await casa();
      await beto.make('g2', bytes('meta'), bytes('beto'));
      await beto.putInvite(invite('inv2', 'g2'));
      await ana.putInvite(mine('x', ana));
      final otro = world.device();
      await otro.make('g3', bytes('meta'), bytes('otro'));
      await otro.enter('g1', 'inv1', bytes('otro'));
      await expectLater(ana.transfer('g1', await otro.signIn()),
          failsWith(GroupError.alreadyOwner));
      expect((await ana.group('g1')).ownerId, await ana.signIn());
    });

    test('recién traspasado no se puede recoger, aunque la cabecera de quien '
        'lo recibe sea vieja: tiene 45 días para dar señal', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await caro.enter('g1', 'inv1', bytes('caro'));
      // Un grupo con meses: las cabeceras de Beto y Caro son de entonces.
      for (var week = 0; week < 9; week++) {
        world.advance(const Duration(days: 7));
        await ana.put('g1', GroupPart.head, bytes('ana sigue'));
      }
      await ana.transfer('g1', await beto.signIn());
      // Antes de que Beto llegue a enterarse, nadie se lo queda.
      await expectLater(caro.claim('g1'), failsWith(GroupError.notOwner));
      await expectLater(ana.claim('g1'), failsWith(GroupError.notOwner));
      world.advance(const Duration(days: 44));
      await expectLater(caro.claim('g1'), failsWith(GroupError.notOwner));
      // Si en 45 días no aparece, sí.
      world.advance(const Duration(days: 2));
      await caro.claim('g1');
      expect((await ana.group('g1')).ownerId, await caro.signIn());
      // Y a quien lo recoge tampoco se lo quitan al momento.
      await expectLater(ana.claim('g1'), failsWith(GroupError.notOwner));
    });

    test('la invitación general de quien llevaba el grupo deja de valer al '
        'traspasarlo, y quien lo lleva ahora puede anularla', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await ana.transfer('g1', await beto.signIn());
      await expectLater(caro.enter('g1', 'inv1', bytes('caro')),
          failsWith(GroupError.codeExpired));
      expect(await caro.findInvite('inv1'), isNotNull);
      await beto.deleteInvite('inv1');
      expect(await caro.findInvite('inv1'), isNull);
      // Con una de quien lo lleva ahora, sí.
      await beto.putInvite(invite('inv2', 'g1'));
      await caro.enter('g1', 'inv2', bytes('caro'));
      // Una de aparato sigue siendo de quien la creó.
      await ana.putInvite(GroupInvite(
        id: 'mio',
        groupId: 'g1',
        wrappedKey: bytes('k'),
        expires: world.now.add(const Duration(minutes: 5)),
        person: ana.person.id,
      ));
      try {
        await beto.deleteInvite('mio');
      } on GroupException {
        // Puede decirlo o callarlo; lo que importa es que sigue ahí.
      }
      expect(await caro.findInvite('mio'), isNotNull);
    });

    test('el nombre del grupo lo vuelve a cifrar solo quien lo lleva',
        () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await expectLater(
          beto.setMeta('g1', bytes('otro')), failsWith(GroupError.notOwner));
      final gen = (await ana.group('g1')).gen;
      await ana.setMeta('g1', bytes('con la clave nueva'));
      final info = await beto.group('g1');
      expect(utf8.decode(info.meta), 'con la clave nueva');
      expect(info.gen, gen + 1);
      await expectLater(ana.setMeta('no-existe', bytes('x')), failsSomehow);
      // No a ráfagas.
      await expectLater(
          ana.setMeta('g1', bytes('otra')), failsWith(GroupError.server));
      world.advance(const Duration(seconds: 61));
      await ana.setMeta('g1', bytes('otra'));
    });

    test('grupo sin dueño: mientras quien lo lleva da señal, nadie lo recoge; '
        'tras 45 días callado, un miembro sí', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await expectLater(beto.claim('g1'), failsWith(GroupError.notOwner));
      await expectLater(caro.claim('g1'), failsSomehow);
      world.advance(const Duration(days: 44));
      await expectLater(beto.claim('g1'), failsWith(GroupError.notOwner));
      // Ana da señal: vuelve a empezar la cuenta.
      await ana.put('g1', GroupPart.head, bytes('ana sigue'));
      world.advance(const Duration(days: 44));
      await expectLater(beto.claim('g1'), failsWith(GroupError.notOwner));
      world.advance(const Duration(days: 2));
      await beto.claim('g1');
      expect((await ana.group('g1')).ownerId, await beto.signIn());
      // Quien lo recoge da señal enseguida: si no, se lo podrían recoger a él.
      await beto.put('g1', GroupPart.head, bytes('beto lo lleva'));
      await beto.putInvite(invite('inv9', 'g1'));
      // Ana vuelve: es un miembro más, y puede crear otro grupo.
      await expectLater(
          ana.putInvite(invite('inv8', 'g1')), failsWith(GroupError.notOwner));
      await expectLater(ana.claim('g1'), failsWith(GroupError.notOwner));
      await ana.make('g2', bytes('meta'), bytes('ana'));
    });

    test('grupo sin dueño: si quien lo lleva se fue sin pasarlo, se recoge '
        'ya', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await ana.remove('g1', await ana.signIn());
      await ana.deleteInvite('inv1');
      await beto.claim('g1');
      expect((await beto.group('g1')).ownerId, await beto.signIn());
      await beto.deleteGroup('g1');
      expect(world.isEmpty, isTrue);
    });

    test('«ver a la vez»: cada aparato dice su estado, lo leen los miembros '
        'y nadie más', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      final a = ana as GroupWatchChannel, b = beto as GroupWatchChannel;
      expect(await b.readWatch('g1'), isEmpty);
      await a.putWatch('g1', bytes('ana ve algo'));
      final got = (await b.readWatch('g1')).single;
      expect(got.memberId, await ana.signIn());
      expect(utf8.decode(got.blob), 'ana ve algo');
      // No entra en la consulta normal del grupo.
      expect((await beto.read('g1')).map((d) => utf8.decode(d.blob)),
          isNot(contains('ana ve algo')));
      final c = caro as GroupWatchChannel;
      await expectLater(c.readWatch('g1'), failsWith(GroupError.expelled));
      await expectLater(c.putWatch('g1', bytes('x')), failsSomehow);
      await expectLater(a.putWatch('g1', Uint8List(2049)),
          failsWith(GroupError.tooLarge));
      // No más de una vez cada pocos segundos.
      world.advance(const Duration(seconds: 2));
      await expectLater(a.putWatch('g1', bytes('otra vez')), failsSomehow);
      world.advance(a.minWatchGap);
      await a.putWatch('g1', bytes('ahora sí'));
      expect(utf8.decode((await b.readWatch('g1')).single.blob), 'ahora sí');
      // Retirarlo respeta el mismo ritmo: borrar y volver a crear no es una
      // forma de escribir sin espera.
      await expectLater(a.clearWatch('g1'), failsWith(GroupError.server));
      world.advance(a.minWatchGap);
      await a.clearWatch('g1');
      await a.clearWatch('g1');
      expect(await b.readWatch('g1'), isEmpty);
    });

    test('«ver a la vez»: al salir o al quitar un aparato no queda su estado, '
        'y al borrar el grupo, nada', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await caro.enter('g1', 'inv1', bytes('caro'));
      for (final d in [ana, beto, caro]) {
        await (d as GroupWatchChannel).putWatch('g1', bytes('x'));
      }
      await beto.remove('g1', await beto.signIn());
      await ana.remove('g1', await caro.signIn(), ban: true);
      final left = await (ana as GroupWatchChannel).readWatch('g1');
      expect(left.single.memberId, await ana.signIn());
      await ana.deleteInvite('inv1');
      await ana.deleteGroup('g1');
      expect(world.isEmpty, isTrue);
    });

    test('el reparto de claves es un documento más de cada aparato',
        () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await ana.put('g1', GroupPart.keys, bytes('reparto'));
      final got = (await beto.read('g1'))
          .singleWhere((d) => d.part == GroupPart.keys);
      expect(got.memberId, await ana.signIn());
      expect(utf8.decode(got.blob), 'reparto');
    });

    test('cada uno escribe solo lo suyo, en tres partes', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await beto.put('g1', GroupPart.progress, bytes('avances de beto'));
      await beto.put('g1', GroupPart.list, bytes('lista de beto'));
      final me = await beto.signIn();
      final mine = {
        for (final d in await ana.read('g1'))
          if (d.memberId == me) d.part: utf8.decode(d.blob),
      };
      expect(mine, {
        GroupPart.head: 'beto',
        GroupPart.progress: 'avances de beto',
        GroupPart.list: 'lista de beto',
      });
      // Lo de Ana no ha cambiado.
      expect(
          (await beto.read('g1'))
              .where((d) => d.memberId != me)
              .map((d) => utf8.decode(d.blob)),
          ['ana']);
    });

    test('«lo escrito después de»: ni se repite lo ya visto ni se pierde lo '
        'nuevo', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      var since = 0;
      Future<List<String>> fresh() async {
        final docs = await ana.read('g1', since: since);
        for (final d in docs) {
          if (d.at > since) since = d.at;
        }
        return [for (final d in docs) utf8.decode(d.blob)];
      }

      expect(await fresh(), ['ana', 'beto']);
      expect(await fresh(), isEmpty);
      await beto.put('g1', GroupPart.progress, bytes('p1'));
      expect(await fresh(), ['p1']);
      expect(await fresh(), isEmpty);
      world.advance(const Duration(minutes: 2));
      await beto.put('g1', GroupPart.progress, bytes('p2'));
      await ana.put('g1', GroupPart.list, bytes('l1'));
      expect(await fresh(), ['p2', 'l1']);
      expect(await fresh(), isEmpty);
    });

    test('el mismo documento no se escribe dos veces en un minuto, y eso no '
        'es una expulsión', () async {
      await casa();
      await ana.put('g1', GroupPart.progress, bytes('uno'));
      world.advance(const Duration(seconds: 30));
      await expectLater(ana.put('g1', GroupPart.progress, bytes('dos')),
          failsWith(GroupError.server));
      // Otra parte sí puede.
      await ana.put('g1', GroupPart.list, bytes('lista'));
      world.advance(const Duration(seconds: 31));
      await ana.put('g1', GroupPart.progress, bytes('tres'));
      world.advance(const Duration(seconds: 61));
      await ana.put('g1', GroupPart.head, bytes('ana otra vez'));
      final docs = {
        for (final d in await ana.read('g1')) d.part: utf8.decode(d.blob),
      };
      expect(docs[GroupPart.progress], 'tres');
      expect(docs[GroupPart.head], 'ana otra vez');
      expect(ana.minWriteGap, greaterThanOrEqualTo(const Duration(minutes: 1)));
    });

    test('un documento desmesurado no entra', () async {
      await casa();
      await expectLater(
          ana.put('g1', GroupPart.progress, Uint8List(200001)),
          failsWith(GroupError.tooLarge));
      await expectLater(ana.put('g1', GroupPart.head, Uint8List(5000)),
          failsWith(GroupError.tooLarge));
      await ana.put('g1', GroupPart.progress, Uint8List(200000));
    });

    test('quien sale no deja nada, y puede volver con una invitación',
        () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await beto.put('g1', GroupPart.progress, bytes('p'));
      await beto.put('g1', GroupPart.list, bytes('l'));
      final me = await beto.signIn();
      await beto.remove('g1', me);
      expect((await ana.read('g1')).where((d) => d.memberId == me), isEmpty);
      expect((await ana.group('g1')).gen, 3);
      await expectLater(beto.read('g1'), failsWith(GroupError.expelled));
      world.advance(const Duration(minutes: 2));
      await beto.enter('g1', 'inv1', bytes('beto'));
      expect(await beto.read('g1'), hasLength(2));
    });

    test('solo el dueño quita a otro; el quitado no vuelve con esa identidad',
        () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await caro.enter('g1', 'inv1', bytes('caro'));
      await caro.put('g1', GroupPart.progress, bytes('p'));
      final c = await caro.signIn();
      await expectLater(
          beto.remove('g1', c, ban: true), failsWith(GroupError.notOwner));
      expect(await caro.read('g1'), hasLength(4));
      await ana.remove('g1', c, ban: true);
      expect((await ana.read('g1')).where((d) => d.memberId == c), isEmpty);
      await expectLater(caro.read('g1'), failsWith(GroupError.expelled));
      await expectLater(
          caro.put('g1', GroupPart.progress, bytes('x')),
          failsWith(GroupError.expelled));
      // Y al intentar volver se le dice por qué no entra.
      await expectLater(
          caro.enter('g1', 'inv1', bytes('caro')),
          failsWith(GroupError.banned));
      // Beto sigue.
      expect(await beto.read('g1'), hasLength(2));
    });

    test('borrar el grupo: solo el dueño, y no queda nada', () async {
      await casa();
      await beto.enter('g1', 'inv1', bytes('beto'));
      await beto.put('g1', GroupPart.progress, bytes('p'));
      await expectLater(beto.deleteGroup('g1'), failsWith(GroupError.notOwner));
      await ana.deleteInvite('inv1');
      await ana.deleteGroup('g1');
      await expectLater(beto.group('g1'), failsWith(GroupError.gone));
      await expectLater(beto.read('g1'), failsWith(GroupError.expelled));
      // Salir de un grupo que ya no existe no es un error.
      await beto.remove('g1', await beto.signIn());
      expect(world.isEmpty, isTrue);
      await ana.deleteGroup('g1');
    });

    test('sin red, todo dice «sin red»', () async {
      await casa();
      world.offline = true;
      await expectLater(ana.read('g1'), failsWith(GroupError.offline));
      await expectLater(ana.put('g1', GroupPart.list, bytes('l')),
          failsWith(GroupError.offline));
      await expectLater(ana.group('g1'), failsWith(GroupError.offline));
      await expectLater(beto.findInvite('inv1'), failsWith(GroupError.offline));
      world.offline = false;
      expect(await ana.read('g1'), hasLength(1));
    });

    test('con la cuota agotada, todo dice «cuota», también al leer', () async {
      await casa();
      await beto.signIn();
      world.exhausted = true;
      await expectLater(ana.read('g1'), failsWith(GroupError.quota));
      await expectLater(ana.put('g1', GroupPart.list, bytes('l')),
          failsWith(GroupError.quota));
      await expectLater(ana.group('g1'), failsWith(GroupError.quota));
      await expectLater(beto.findInvite('inv1'), failsWith(GroupError.quota));
      await expectLater(
          beto.enter('g1', 'inv1', bytes('beto')), failsWith(GroupError.quota));
      world.exhausted = false;
      expect(await ana.read('g1'), hasLength(1));
    });

    test('la cuenta del aparato casa con lo que cobra el servicio', () async {
      var reads = 0, writes = 0;
      for (final b in [ana, beto, caro]) {
        b.onCost = ({int reads = 0, int writes = 0}) {
          _Total.reads += reads;
          _Total.writes += writes;
        };
      }
      _Total.reads = _Total.writes = 0;
      await casa();
      await beto.findInvite('inv1');
      await beto.group('g1');
      await beto.enter('g1', 'inv1', bytes('beto'));
      await beto.read('g1');
      await beto.put('g1', GroupPart.progress, bytes('p'));
      world.advance(const Duration(minutes: 2));
      await beto.put('g1', GroupPart.head, bytes('beto2'));
      final all = await ana.read('g1');
      reads = _Total.reads;
      writes = _Total.writes;
      expect(writes, world.writes, reason: 'escrituras');
      expect(reads, world.reads, reason: 'lecturas');
      // Lo de cada día, exacto: una consulta sin novedades son dos lecturas
      // (la consulta vacía y la regla que comprueba que soy miembro).
      await ana.read('g1', since: all.last.at);
      expect(world.reads - reads, 2);
      expect(_Total.reads - reads, 2);
      // Y subir un avance, una escritura y una lectura.
      world.advance(const Duration(minutes: 2));
      final r = world.reads, w = world.writes;
      await beto.put('g1', GroupPart.progress, bytes('p2'));
      expect([world.reads - r, world.writes - w], [1, 1]);
      // Lo raro también se cuenta: quitar, salir y borrar.
      await caro.enter('g1', 'inv1', bytes('caro'));
      await caro.put('g1', GroupPart.list, bytes('l'));
      await ana.remove('g1', await caro.signIn(), ban: true);
      await beto.remove('g1', await beto.signIn());
      await ana.put('g1', GroupPart.progress, bytes('p'));
      await ana.deleteInvite('inv1');
      await ana.deleteGroup('g1');
      expect(_Total.writes, world.writes, reason: 'escrituras al final');
      expect(_Total.reads, world.reads, reason: 'lecturas al final');
    });
  });
}

String _idOf(GroupBackend b) => switch (b) {
      MemoryGroupBackend m => m.uid,
      FirestoreGroupBackend f => f.uid,
      _ => '',
    };

abstract final class _Total {
  static int reads = 0, writes = 0;
}
