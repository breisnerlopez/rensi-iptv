// Pases del servicio de control: papel, cara, caducidad y «Olvidar».
import 'package:flutter_test/flutter_test.dart';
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
    expect(old.toJson(), {'t': 'viejo', 'iat': 1000, 'name': 'Pixel', 'did': 'movil'});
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

  test('al identificarse, un aparato que volvió a emparejarse deja atrás su '
      'pase anterior; uno ya identificado no puede echar a otro', () {
    s.add('viejo');
    s.identify('viejo', name: 'Dormitorio', deviceId: 'D');
    s.add('otro');
    s.identify('otro', name: 'Cocina', deviceId: 'C');
    s.add('nuevo');
    s.identify('nuevo', name: 'Dormitorio', deviceId: 'D');
    expect(revoked, ['viejo']);
    // «Cocina», ya identificada, dice ahora ser el dormitorio.
    s.identify('otro', name: 'Dormitorio', deviceId: 'D');
    expect(revoked, ['viejo']);
    expect(s.find('nuevo'), isNotNull);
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
    expect(a.allowed, isNull, reason: 'por defecto, todo lo de su papel');
    expect(s.setAllowed(a.id, {HubPermission.send, 'ser-dueño'}), isTrue);
    final back = HubSession.fromJson(s.find('a')!.toJson())!;
    expect(back.allowed, {HubPermission.send});
    expect(
        HubSession.fromJson({'t': 'x', 'iat': 1, 'can': 'todo'})!.allowed, isNull);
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
}
