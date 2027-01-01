import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/services/groups/firestore_group_backend.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';

import 'group_backend_contract.dart';
import 'group_rules_scenario.dart';

void main() {
  groupBackendContract('en memoria', MemoryWorld.new);
  groupBackendContract('Firestore por REST, simulado', FirestoreWorld.new);
  groupBackendContract('Firestore por REST, en 127.0.0.1', LoopbackWorld.new);

  // El mismo guion que se lanza a mano contra el emulador oficial y el
  // proyecto real (`group_real_rules_test.dart`), aquí contra el simulador:
  // si este y las reglas publicadas dejan de decir lo mismo, uno falla.
  group('las reglas, con el guion del emulador', () {
    late _FakeLab lab;
    setUp(() => lab = _FakeLab());
    test('un grupo de principio a fin', () => wholeGroupScenario(lab));
    test('lo que intentaría un cliente modificado, rechazado', () async {
      await hostileScenario(lab);
      expect(lab.world.server.docs, isEmpty, reason: 'no queda nada');
    });
    test('caben ocho personas, y cuatro aparatos por persona',
        () => crowdScenario(lab));
    test('una invitación caducada ya no sirve',
        () => expiredInviteScenario(lab));
  });

  group('Firestore por REST', () {
    late FirestoreWorld world;
    setUp(() => world = FirestoreWorld());

    test('un fallo pasajero al renovar el permiso no me cambia de identidad',
        () async {
      final identity = MemoryIdentity();
      final device = world.deviceWith(identity);
      final me = await device.signIn();
      await device.make('g1', bytes('meta'), bytes('ana'));
      world.advance(const Duration(hours: 2));
      for (final status in [400, 403]) {
        world.server.refreshFails = status;
        await expectLater(device.read('g1'), failsWith(GroupError.server));
      }
      world.server.refreshFails = null;
      expect(await device.read('g1'), hasLength(1));
      expect(await device.signIn(), me);
      expect(world.server.log.where((l) => l.contains('accounts:signUp')),
          hasLength(1));
    });

    test('si el servicio deja de aceptar el permiso antes de tiempo, se '
        'renueva y se repite, sin que se note', () async {
      final device = world.deviceWith(MemoryIdentity());
      final me = await device.signIn();
      await device.make('g1', bytes('meta'), bytes('ana'));
      world.server.revokeTokens();
      expect(await device.read('g1'), hasLength(1));
      expect(await device.signIn(), me);
      expect(world.server.log.where((l) => l.contains('/v1/token')),
          hasLength(1));
      // Si ni renovando vale, es un fallo del servicio, no una expulsión.
      world.server.rejectAll = true;
      await expectLater(device.read('g1'), failsWith(GroupError.server));
    });

    test('borrar el grupo a medias (se va la red) lo deja entero en lo que '
        'importa: sigue existiendo y repetirlo lo termina', () async {
      final ana = world.device(), beto = world.device(), caro = world.device();
      await ana.make('g1', bytes('meta'), bytes('ana'));
      await ana.putInvite(GroupInvite(
        id: 'inv1',
        groupId: 'g1',
        wrappedKey: bytes('clave'),
        expires: world.now.add(const Duration(hours: 1)),
      ));
      await beto.enter('g1', 'inv1', bytes('beto'));
      await caro.enter('g1', 'inv1', bytes('caro'));
      await ana.deleteInvite('inv1');
      // Se corta tras sacar al primero.
      world.server.failAfter = world.server.requests + 5;
      await expectLater(ana.deleteGroup('g1'), failsSomehow);
      world.server.failAfter = null;
      final left = await ana.group('g1');
      expect(left.devices, lessThan(3));
      expect(left.devices, greaterThanOrEqualTo(1));
      expect(world.server.membersOf('g1'), hasLength(left.devices));
      await ana.deleteGroup('g1');
      expect(world.server.docs, isEmpty);
    });

    test('la identidad se guarda y se recupera: tras reiniciar la app soy el '
        'mismo, sin darme de alta otra vez', () async {
      final identity = MemoryIdentity();
      final first = world.deviceWith(identity);
      final me = await first.signIn();
      await first.make('g1', bytes('meta'), bytes('ana'));
      final again = world.deviceWith(identity);
      expect(await again.signIn(), me);
      expect(await again.read('g1'), hasLength(1));
      expect(world.server.log.where((l) => l.contains('accounts:signUp')),
          hasLength(1));
      // Guardado: solo el identificador y el permiso de renovación.
      expect(jsonDecode(identity.value!), {'uid': me, 'refresh': 'r-$me'});
    });

    test('el permiso se renueva solo al caducar, sin cambiar de identidad',
        () async {
      final device = world.deviceWith(MemoryIdentity());
      final me = await device.signIn();
      world.advance(const Duration(minutes: 50));
      expect(await device.signIn(), me);
      expect(world.server.log.where((l) => l.contains('/v1/token')), isEmpty);
      // Un par de minutos antes de que caduque, para no llegar tarde.
      world.advance(const Duration(minutes: 9));
      expect(await device.signIn(), me);
      expect(world.server.log.where((l) => l.contains('/v1/token')),
          hasLength(1));
    });

    test('si el servicio ya no reconoce la identidad, se estrena otra y el '
        'grupo me trata como a un desconocido', () async {
      final identity = MemoryIdentity();
      final first = world.deviceWith(identity);
      final me = await first.signIn();
      await first.make('g1', bytes('meta'), bytes('ana'));
      world.server.forgetUser(me);
      final again = world.deviceWith(identity);
      expect(await again.signIn(), isNot(me));
      await expectLater(again.read('g1'), failsWith(GroupError.expelled));
    });

    test('una identidad guardada ilegible no rompe nada', () async {
      final identity = MemoryIdentity()..value = '{no es json';
      expect(await world.deviceWith(identity).signIn(), isNotEmpty);
    });

    test('sin los valores del servicio no sale ninguna petición', () async {
      final device = FirestoreGroupBackend(
        config: const GroupConfig(),
        client: world.client,
        identity: MemoryIdentity(),
      );
      await expectLater(device.signIn(), failsWith(GroupError.notConfigured));
      await expectLater(device.read('g1'), failsWith(GroupError.notConfigured));
      expect(world.server.log, isEmpty);
    });

    test('un fallo del servicio es «servidor», no una expulsión', () async {
      final device = FirestoreGroupBackend(
        config: world.config,
        identity: MemoryIdentity(),
        client: MockClient((r) async => r.url.path.contains('accounts:')
            ? http.Response(
                '{"idToken":"t","refreshToken":"r","localId":"u","expiresIn":"3600"}',
                200)
            : http.Response('<html>502</html>', 502)),
      );
      await expectLater(device.read('g1'), failsWith(GroupError.server));
      await expectLater(device.group('g1'), failsWith(GroupError.server));
    });

    test('solo se habla con el servicio: nada más sale, y lo que sale del '
        'grupo va en bloques opacos', () async {
      final a = world.device(), b = world.device();
      await a.make('g1', bytes('meta'), bytes('cabecera-secreta'));
      await a.putInvite(GroupInvite(
        id: 'inv1',
        groupId: 'g1',
        wrappedKey: bytes('clave'),
        expires: world.now.add(const Duration(hours: 1)),
      ));
      await b.enter('g1', 'inv1', bytes('beto'));
      await b.put('g1', GroupPart.progress, bytes('avances'));
      await b.read('g1');
      for (final line in world.server.log) {
        expect(line, isNot(contains('cabecera-secreta')));
        expect(line, isNot(contains('avances')));
      }
      expect(
          world.server.log.every((l) =>
              l.contains('/v1/accounts:signUp') ||
              l.contains('/v1/token') ||
              l.contains('/v1/projects/qa/databases/(default)/documents')),
          isTrue);
    });
  });

  group('GroupConfig', () {
    test('sin valores al compilar, la función no existe', () {
      expect(GroupConfig.fromEnvironment.isConfigured, isFalse);
      expect(const GroupConfig(projectId: 'p').isConfigured, isFalse);
      expect(const GroupConfig(projectId: 'p', apiKey: 'k').isConfigured,
          isTrue);
    });

    test('las direcciones son las de Google y llevan el proyecto', () {
      const c = GroupConfig(projectId: 'mi-proyecto', apiKey: 'k');
      expect('${c.signUp}',
          'https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=k');
      expect('${c.refresh}', 'https://securetoken.googleapis.com/v1/token?key=k');
      expect(
          '${c.commit}',
          'https://firestore.googleapis.com/v1/projects/mi-proyecto/databases/'
          '(default)/documents:commit');
      expect(
          '${c.query('groups/g1')}',
          'https://firestore.googleapis.com/v1/projects/mi-proyecto/databases/'
          '(default)/documents/groups/g1:runQuery');
      expect(
          '${c.doc('invites/i1')}',
          'https://firestore.googleapis.com/v1/projects/mi-proyecto/databases/'
          '(default)/documents/invites/i1');
    });

    test('en la app de pruebas, una base simulada nunca recibe los valores '
        'reales', () {
      const real = GroupConfig(projectId: 'real', apiKey: 'clave-real');
      final qa = real.withQaBase('http://10.0.2.2:8793/');
      expect(qa.isConfigured, isTrue);
      expect('${qa.signUp}', 'http://10.0.2.2:8793/v1/accounts:signUp?key=qa');
      expect('${qa.commit}', isNot(contains('real')));
      expect(identical(real.withQaBase('  '), real), isTrue);
    });
  });
}

class _FakeLab extends RulesLab {
  final world = FirestoreWorld();
  @override
  FirestoreGroupBackend device() => world.deviceWith(MemoryIdentity());
  @override
  DateTime get now => world.now;
  @override
  Future<void> wait(Duration time) async => world.advance(time);
  @override
  Future<void> age(String groupId, List<String> devices, Duration time) async =>
      world.advance(time);
  @override
  bool get canWait => true;
  @override
  bool get canTravel => true;
  @override
  bool get canCrowd => true;
}
