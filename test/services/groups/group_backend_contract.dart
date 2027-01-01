import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';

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
      server.invites.isEmpty;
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
      await ana.createGroup('g1', bytes('meta'), bytes('ana'));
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
      await ana.createGroup('g1', bytes('meta'), bytes('ana'));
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
      await ana.createGroup('g1', bytes('meta'), bytes('ana'));
      await expectLater(
          ana.createGroup('g2', bytes('meta'), bytes('ana')),
          failsWith(GroupError.alreadyOwner));
      await expectLater(ana.group('g2'), failsWith(GroupError.gone));
      await ana.deleteGroup('g1');
      await ana.createGroup('g2', bytes('meta'), bytes('ana'));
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
      await beto.join('g1', 'inv1', bytes('beto'));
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
      await beto.join('g1', 'inv1', bytes('beto'));
      expect((await ana.group('g1')).gen, 2);
      final docs = await beto.read('g1');
      expect({for (final d in docs) utf8.decode(d.blob)}, {'ana', 'beto'});
      expect(docs.every((d) => d.part == GroupPart.head), isTrue);
    });

    test('no se entra dos veces, ni sin invitación, ni con la de otro grupo, '
        'ni con una caducada', () async {
      await casa();
      await beto.createGroup('g2', bytes('meta'), bytes('beto'));
      await beto.putInvite(invite('inv-de-g2', 'g2'));
      await expectLater(
          caro.join('g1', 'no-existe', bytes('caro')), failsSomehow);
      await expectLater(
          caro.join('g1', 'inv-de-g2', bytes('caro')), failsSomehow);
      await expectLater(caro.join('g1', '', bytes('caro')), failsSomehow);
      world.advance(const Duration(hours: 49));
      await expectLater(caro.join('g1', 'inv1', bytes('caro')), failsSomehow);
      await expectLater(caro.read('g1'), failsWith(GroupError.expelled));
      expect((await ana.group('g1')).gen, 1);
      // Con una nueva sí; y repetir no la mete otra vez.
      await ana.putInvite(invite('inv3', 'g1'));
      await caro.join('g1', 'inv3', bytes('caro'));
      await expectLater(caro.join('g1', 'inv3', bytes('caro')), failsSomehow);
      expect((await ana.group('g1')).gen, 2);
    });

    test('caben ocho y ni uno más', () async {
      await casa();
      for (var i = 0; i < 7; i++) {
        await world.device().join('g1', 'inv1', bytes('m$i'));
      }
      await expectLater(world.device().join('g1', 'inv1', bytes('noveno')),
          failsWith(GroupError.full));
      expect(await ana.read('g1'), hasLength(8));
    });

    test('cada uno escribe solo lo suyo, en tres partes', () async {
      await casa();
      await beto.join('g1', 'inv1', bytes('beto'));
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
      await beto.join('g1', 'inv1', bytes('beto'));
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
      await beto.join('g1', 'inv1', bytes('beto'));
      await beto.put('g1', GroupPart.progress, bytes('p'));
      await beto.put('g1', GroupPart.list, bytes('l'));
      final me = await beto.signIn();
      await beto.remove('g1', me);
      expect((await ana.read('g1')).where((d) => d.memberId == me), isEmpty);
      expect((await ana.group('g1')).gen, 3);
      await expectLater(beto.read('g1'), failsWith(GroupError.expelled));
      world.advance(const Duration(minutes: 2));
      await beto.join('g1', 'inv1', bytes('beto'));
      expect(await beto.read('g1'), hasLength(2));
    });

    test('solo el dueño quita a otro; el quitado no vuelve con esa identidad',
        () async {
      await casa();
      await beto.join('g1', 'inv1', bytes('beto'));
      await caro.join('g1', 'inv1', bytes('caro'));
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
      await expectLater(
          caro.join('g1', 'inv1', bytes('caro')),
          failsWith(GroupError.expelled));
      // Beto sigue.
      expect(await beto.read('g1'), hasLength(2));
    });

    test('borrar el grupo: solo el dueño, y no queda nada', () async {
      await casa();
      await beto.join('g1', 'inv1', bytes('beto'));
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
          beto.join('g1', 'inv1', bytes('beto')), failsWith(GroupError.quota));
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
      await beto.join('g1', 'inv1', bytes('beto'));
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
      await caro.join('g1', 'inv1', bytes('caro'));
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

abstract final class _Total {
  static int reads = 0, writes = 0;
}
