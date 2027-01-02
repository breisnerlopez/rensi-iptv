// Pases del servicio de control: papel, cara, caducidad y «Olvidar».
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_sessions.dart';

void main() {
  late DateTime now;
  late List<String> revoked;
  late int saves;
  late HubSessions s;

  setUp(() {
    now = DateTime(2027, 1, 1, 12);
    revoked = [];
    saves = 0;
    s = HubSessions(
        now: () => now, onRevoked: revoked.add, onChanged: () => saves++);
  });

  test('un pase nuevo es de un aparato con la app, salvo que se diga otra cosa',
      () {
    final tv = s.add('t-tv');
    expect(tv.role, CommandRole.device);
    expect(tv.face, CommandFace.app);
    final web = s.add('t-web', role: CommandRole.web, face: CommandFace.web);
    expect(s.find('t-web'), same(web));
    expect(s.tokens, ['t-tv', 't-web']);
    expect(saves, 2);
  });

  test('«Olvidar» quita el pase y avisa para cortar su conexión', () {
    s.add('a');
    s.add('b');
    s.revoke('a');
    expect(revoked, ['a']);
    expect(s.touch('a'), isFalse);
    expect(s.touch('b'), isTrue);
    s.revokeAll();
    expect(revoked, ['a', 'b']);
    expect(s.isEmpty, isTrue);
  });

  test('la lista guardada por una versión anterior se lee igual', () {
    final old = HubSession.fromJson(
        {'t': 'viejo', 'iat': 1000, 'name': 'Pixel', 'did': 'movil'})!;
    expect(old.role, CommandRole.device);
    expect(old.name, 'Pixel');
    // Migración: un pase de la versión publicada no trae lista de permisos.
    // Conserva enviar y traer; «manejar» lo tiene que dar el dueño en la TV.
    expect(old.allowed, {HubPermission.send, HubPermission.bring});
    expect(old.allowed, isNot(contains(HubPermission.control)));
    expect(old.toJson(), {
      't': 'viejo',
      'iat': 1000,
      'name': 'Pixel',
      'did': 'movil',
      'can': ['bring', 'send'],
    });
    // Y una vez guardado con su lista, ya no vuelve a migrarse: si el dueño le
    // da «manejar», lo conserva al reiniciar.
    s.load([old]);
    s.setAllowed(old.id, HubPermission.all);
    expect(HubSession.fromJson(s.find('viejo')!.toJson())!.allowed,
        HubPermission.all);
    // Un pase nuevo nace con todo lo de su papel, escrito.
    final fresh = s.add('nuevo');
    expect(HubSession.fromJson(fresh.toJson())!.allowed, HubPermission.all);
    final web = HubSession.fromJson(HubSession(
            token: 'w',
            pairedAt: now,
            role: CommandRole.web,
            face: CommandFace.web,
            lastSeen: now)
        .toJson())!;
    expect(web.role, CommandRole.web);
    expect(web.face, CommandFace.web);
    expect(web.lastSeen, now);
  });

  test('un papel desconocido o el de dueño en el almacén no entran', () {
    expect(HubSession.fromJson({'t': 'x', 'iat': 1, 'role': 'admin'}), isNull);
    expect(HubSession.fromJson({'t': 'x', 'iat': 1, 'role': 'owner'}), isNull);
    expect(HubSession.fromJson({'t': '', 'iat': 1}), isNull);
    expect(HubSession.fromJson({'t': 7}), isNull);
  });

  test('el navegador caduca a los 30 días sin uso; la visita, a las 12 h; el '
      'aparato con la app, nunca', () {
    s.add('tv');
    s.add('web', role: CommandRole.web, face: CommandFace.web);
    s.add('visita', role: CommandRole.guest, face: CommandFace.web);
    now = now.add(const Duration(hours: 11));
    expect(s.touch('visita'), isTrue);
    now = now.add(const Duration(hours: 2));
    expect(s.touch('visita'), isFalse, reason: 'aunque la usara hace poco');
    expect(revoked, ['visita']);
    now = now.add(const Duration(days: 29));
    expect(s.touch('web'), isTrue, reason: 'usarlo lo renueva');
    now = now.add(const Duration(days: 29));
    expect(s.touch('web'), isTrue);
    now = now.add(const Duration(days: 31));
    expect(s.prune(), 1);
    expect(revoked, ['visita', 'web']);
    now = now.add(const Duration(days: 900));
    expect(s.touch('tv'), isTrue);
  });

  test('lo caducado no revive al leer el almacén', () {
    s.load([
      HubSession(token: 'tv', pairedAt: DateTime(2020)),
      HubSession(
          token: 'web',
          pairedAt: DateTime(2026, 1, 1),
          role: CommandRole.web,
          face: CommandFace.web),
    ]);
    expect(s.tokens, ['tv']);
    expect(revoked, ['web']);
  });

  test('como mucho 6 pases de navegador o visita: sale el menos usado', () {
    for (var i = 0; i < 6; i++) {
      s.add('w$i', role: CommandRole.web, face: CommandFace.web);
      now = now.add(const Duration(hours: 2));
    }
    s.add('tv1');
    s.add('tv2');
    expect(s.touch('w0'), isTrue); // el más antiguo, recién usado
    s.add('w6', role: CommandRole.web, face: CommandFace.web);
    expect(revoked, ['w1']);
    expect(s.tokens, containsAll(['w0', 'w6', 'tv1', 'tv2']));
  });

  test('declarar el id de otro aparato no lo echa: el id lo dice quien llega '
      'y no da derecho a nada', () {
    s.add('victima');
    s.identify('victima', name: 'Dormitorio', deviceId: 'D');
    s.add('recien-llegado');
    s.identify('recien-llegado', name: 'Dormitorio', deviceId: 'D');
    expect(revoked, isEmpty);
    expect(s.find('victima'), isNotNull);
    expect(s.find('recien-llegado')!.deviceId, 'D');
  });

  test('el id de un pase es estable y no es el pase', () {
    final a = s.add('secreto-muy-largo');
    expect(a.id, hasLength(16));
    expect('secreto-muy-largo', isNot(contains(a.id)));
    expect(s.byId(a.id)!.token, 'secreto-muy-largo');
    expect(HubSession.fromJson(a.toJson())!.id, a.id);
  });

  test('permisos por pase: se guardan, se leen y lo que no se entiende no '
      'concede nada', () {
    final a = s.add('a');
    expect(a.allowed, HubPermission.all,
        reason: 'por defecto, todo lo de su papel, y escrito');
    expect(s.setAllowed(a.id, {HubPermission.send, 'ser-dueño'}), isTrue);
    final back = HubSession.fromJson(s.find('a')!.toJson())!;
    expect(back.allowed, {HubPermission.send});
    expect(
        HubSession.fromJson({'t': 'x', 'iat': 1, 'can': 'todo'})!.allowed, isEmpty);
    expect(HubSession.fromJson({'t': 'x', 'iat': 1, 'can': ['root', 7]})!.allowed,
        isEmpty);
    expect(s.setAllowed('no-existe', {}), isFalse);
  });

  test('olvidar por id avisa con su nombre', () async {
    final seen = <HubNotice>[];
    s.notices.listen(seen.add);
    final a = s.add('a', name: 'Cocina');
    expect(s.forget(a.id), isTrue);
    expect(s.forget(a.id), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(seen.single.kind, HubNotice.forgotten);
    expect(seen.single.name, 'Cocina');
    expect(revoked, ['a']);
  });

  group('retirar el pase viejo al volver a emparejarse', () {
    test('con la prueba de que lo tenía se retira ESE y solo ese', () {
      s.add('viejo');
      s.add('ajeno');
      s.add('nuevo');
      expect(s.retireOld('nuevo', passRetireProof('viejo', 'nuevo')), isTrue);
      expect(s.tokens, ['ajeno', 'nuevo']);
      expect(revoked, ['viejo']);
    });

    test('hostil: sin el pase viejo no se retira nada', () {
      s.add('viejo');
      s.add('nuevo');
      s.add('otro');
      // La prueba de otro pase nuevo no vale para este.
      expect(s.retireOld('nuevo', passRetireProof('viejo', 'otro')), isFalse);
      // Ni el propio, ni basura, ni un pase que no existe.
      expect(s.retireOld('nuevo', passRetireProof('nuevo', 'nuevo')), isFalse);
      expect(s.retireOld('nuevo', 'x' * 500), isFalse);
      expect(s.retireOld('nadie', passRetireProof('viejo', 'nadie')), isFalse);
      expect(s.tokens, ['viejo', 'nuevo', 'otro']);
      expect(revoked, isEmpty);
    });

    test('tres intentos por pase: después ni la prueba buena', () {
      s.add('viejo');
      s.add('nuevo');
      for (var i = 0; i < HubSessions.maxRetireTries; i++) {
        expect(s.retireOld('nuevo', 'mal$i'), isFalse);
      }
      expect(s.retireOld('nuevo', passRetireProof('viejo', 'nuevo')), isFalse);
      expect(s.tokens, ['viejo', 'nuevo']);
    });

    test('un aparato no retira el pase de un navegador', () {
      s.add('web', role: CommandRole.web, face: CommandFace.web);
      s.add('nuevo');
      expect(s.retireOld('nuevo', passRetireProof('web', 'nuevo')), isFalse);
      expect(s.tokens, ['web', 'nuevo']);
    });
  });
}
