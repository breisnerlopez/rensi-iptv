import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_crypto_test.dart' show fastCrypto;
import 'group_harness.dart';

Matcher fails(GroupError error) =>
    throwsA(isA<GroupException>().having((e) => e.error, 'error', error));

/// Personas y aparatos: varios aparatos de una persona, volver a mi sitio,
/// quién lleva el grupo y la clave nueva al quitar a alguien.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late GroupClock clock;
  late MemoryGroupServer server;
  late GroupDevice ana, beto, caro;
  final devices = <GroupDevice>[];

  Future<GroupDevice> device(String name, {String? deviceName}) async {
    final d = GroupDevice(name, server, clock, deviceName: deviceName);
    devices.add(d);
    await d.setUp();
    return d;
  }

  Future<String> together(List<GroupDevice> others) async {
    await ana.use();
    await ana.service.create(name: 'Casa', nick: 'Ana');
    final code = (await ana.service.invite()).code;
    for (final d in others) {
      await d.use();
      await d.service.join(code: code, nick: d.name);
    }
    return code;
  }

  Future<void> settle(List<GroupDevice> all) async {
    for (var round = 0; round < 2; round++) {
      for (final d in all) {
        clock.advance(const Duration(seconds: 61));
        expect(await d.sync(full: true), isTrue, reason: d.name);
        expect(d.service.hasPending, isFalse, reason: d.name);
      }
    }
  }

  /// Otro aparato de [owner], metido con su código de aparato.
  Future<GroupDevice> second(GroupDevice owner, String deviceName) async {
    await owner.use();
    final code = (await owner.service.inviteDevice()).code;
    final d = await device(owner.name, deviceName: deviceName);
    await d.use();
    await d.service.join(code: code, nick: 'da igual');
    return d;
  }

  List<String> names(GroupDevice d) =>
      [for (final m in d.service.members) m.name];

  setUp(() async {
    clock = GroupClock();
    server = MemoryGroupServer(clock: () => clock.now);
    devices.clear();
    ana = await device('Ana');
    beto = await device('Beto');
    caro = await device('Caro');
  });

  tearDown(() async {
    for (final d in devices) {
      await d.close();
    }
    await GetIt.instance.reset();
  });

  group('una persona, varios aparatos', () {
    test('el móvil de Beto mete su TV: sigue siendo un solo miembro, con dos '
        'aparatos, aunque Beto no lleve el grupo', () async {
      await together([beto]);
      final tv = await second(beto, 'Chromecast');
      await settle([ana, beto, tv]);
      expect(names(ana), ['Ana', 'Beto']);
      final seen = ana.service.members.last;
      expect(seen.devices, unorderedEquals(['TV de Beto', 'Chromecast']));
      expect(seen.id, ana.idOf(beto));
      // En la TV se llama como se llamaba, no como se escribió al entrar.
      expect(tv.service.membership!.nick, 'Beto');
      expect(tv.service.members.first.isMe, isTrue);
      expect(tv.service.members.first.devices,
          unorderedEquals(['Chromecast', 'TV de Beto']));
      expect(names(tv), ['Beto', 'Ana']);
      // Y queda como la persona de ese aparato: viajará en su copia.
      expect(tv.persons.value, beto.persons.value);
      final g = server.groups.values.single;
      expect(g.persons, hasLength(2));
      expect(server.membersOf(server.groups.keys.single), hasLength(3));
    });

    test('el código de aparato sirve una vez y dura minutos', () async {
      await together([beto]);
      await beto.use();
      final code = (await beto.service.inviteDevice()).code;
      final tv = await device('Beto', deviceName: 'Chromecast');
      await tv.use();
      await tv.service.join(code: code, nick: 'Beto');
      final otra = await device('Beto', deviceName: 'Tableta');
      await otra.use();
      await expectLater(otra.service.join(code: code, nick: 'Beto'),
          fails(GroupError.badCode));
      await beto.use();
      final late = await beto.service.inviteDevice();
      expect(late.expires.difference(beto.now),
          lessThanOrEqualTo(GroupBackend.deviceInviteLife));
      clock.advance(const Duration(minutes: 10));
      await otra.use();
      await expectLater(otra.service.join(code: late.code, nick: 'Beto'),
          fails(GroupError.codeExpired));
      // No se guarda como la invitación del grupo.
      expect(beto.service.liveInvite, isNull);
    });

    test('cuatro aparatos por persona', () async {
      await together([]);
      for (final name in ['Chromecast', 'Tableta', 'Móvil']) {
        await second(ana, name);
      }
      await ana.use();
      final code = (await ana.service.inviteDevice()).code;
      final fifth = await device('Ana', deviceName: 'Otro más');
      await fifth.use();
      await expectLater(fifth.service.join(code: code, nick: 'Ana'),
          fails(GroupError.tooManyDevices));
      expect(fifth.service.hasGroup, isFalse);
    });

    test('lo que ve en cualquiera de sus aparatos es su actividad; y en uno '
        'puede seguir donde lo dejó en otro', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await beto.movie('b-1', 'Matrix (1999)', tmdb: 603);
      await beto.movie('b-2', 'Dune (2021)', tmdb: 438631);
      await together([beto]);
      final tv = await second(beto, 'Chromecast');
      await tv.movie('t-9', 'Matrix (1999)', tmdb: 603);
      await beto.watch('b-1', 0.25);
      await beto.watch('b-2', 0.5);
      await settle([ana, beto, tv]);
      clock.advance(const Duration(minutes: 10));
      await tv.watch('t-9', 0.75);
      await settle([ana, beto, tv]);
      final seen = ana.service.activityOf(ana.idOf(beto));
      expect({for (final a in seen) a.key}, {'m:603', 'm:438631'});
      // De cada título, lo último: Matrix va por donde la dejó en la TV.
      final matrix = seen.firstWhere((a) => a.key == 'm:603');
      expect(matrix.position.inSeconds / matrix.duration.inSeconds,
          closeTo(0.75, 0.01));
      // Beto, en el móvil, sigue donde la dejó en la TV.
      await beto.use();
      final f = await beto.service.follow(beto.idOf(beto), 'm:603');
      expect(f, isNotNull);
      expect(await beto.fractionOf('b-1'), closeTo(0.75, 0.01));
      await beto.service.undoFollow('m:603');
      expect(await beto.fractionOf('b-1'), closeTo(0.25, 0.01));
    });

    test('«la vi» cuenta una vez por persona', () async {
      await together([beto]);
      final tv = await second(beto, 'Chromecast');
      await ana.use();
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto, tv]);
      await beto.use();
      await beto.service.setMark('movie|603', GroupMark.seen);
      await settle([ana, beto, tv]);
      expect(ana.service.list.single.seenBy, ['Beto']);
      // En su otro aparato es SU marca, no la de otro.
      expect(tv.service.list.single.mine, GroupMark.seen);
      expect(tv.service.list.single.seenBy, isEmpty);
    });

    test('quitar a alguien lo quita con todos sus aparatos', () async {
      await together([beto, caro]);
      final tv = await second(beto, 'Chromecast');
      await settle([ana, beto, caro, tv]);
      await ana.use();
      await ana.service.expel(ana.idOf(beto));
      expect(names(ana), ['Ana', 'Caro']);
      expect(await beto.sync(), isFalse);
      expect(await tv.sync(), isFalse);
      expect(beto.service.ended, GroupError.expelled);
      expect(tv.service.ended, GroupError.expelled);
      expect(server.groups.values.single.persons, hasLength(2));
      expect(server.membersOf(server.groups.keys.single), hasLength(2));
    });
  });

  group('volver a mi sitio', () {
    test('restauro la copia en un aparato nuevo y entro con el código del '
        'grupo: soy el mismo miembro, sin duplicado', () async {
      final code = await together([beto, caro]);
      await ana.use();
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto, caro]);
      // La copia lleva quién soy; nunca la clave del grupo.
      final nuevo = await device('Beto', deviceName: 'Teléfono nuevo');
      nuevo.persons.value = beto.persons.value;
      expect(nuevo.secrets.value, isNull);
      await nuevo.use();
      await nuevo.service.join(code: code, nick: 'Otro nombre');
      await settle([ana, beto, caro, nuevo]);
      expect(names(ana), ['Ana', 'Beto', 'Caro']);
      expect(ana.service.members[1].devices,
          unorderedEquals(['TV de Beto', 'Teléfono nuevo']));
      expect(nuevo.service.membership!.nick, 'Beto');
      expect(nuevo.service.list.single.title, 'Matrix');
      expect(server.groups.values.single.persons, hasLength(3));
    });

    test('tras reinstalar, quito yo mismo el aparato que quedó; a los de '
        'otros no', () async {
      final code = await together([beto, caro]);
      await settle([ana, beto, caro]);
      final nuevo = await device('Beto', deviceName: 'Reinstalado');
      nuevo.persons.value = beto.persons.value;
      await nuevo.use();
      await nuevo.service.join(code: code, nick: 'Beto');
      await settle([ana, caro, nuevo]);
      final mine = nuevo.service.devicesOf(nuevo.idOf(nuevo));
      expect([for (final d in mine) d.name], ['Reinstalado', 'TV de Beto']);
      expect(mine.first.isThis, isTrue);
      await expectLater(nuevo.service.removeDevice(nuevo.deviceOf(caro)),
          fails(GroupError.notOwner));
      await nuevo.service.removeDevice(mine.last.id);
      expect(nuevo.service.members.first.devices, ['Reinstalado']);
      await settle([ana, caro, nuevo]);
      expect(ana.service.members[1].devices, ['Reinstalado']);
      expect(names(ana), ['Ana', 'Beto', 'Caro']);
      // El viejo, si algún día se enciende, ya no está; no es un veto.
      expect(await beto.sync(), isFalse);
      expect(beto.service.ended, GroupError.expelled);
    });

    test('quien no tiene mi copia no puede ocupar mi sitio', () async {
      final code = await together([beto]);
      await settle([ana, beto]);
      // Un tercero entra con el código: es alguien nuevo, no Beto.
      await caro.use();
      await caro.service.join(code: code, nick: 'Beto');
      await settle([ana, beto, caro]);
      expect(ana.service.members, hasLength(3));
      expect(ana.idOf(caro), isNot(ana.idOf(beto)));
    });

    test('la pertenencia no lleva la semilla a la copia ni la copia la clave',
        () async {
      await together([beto]);
      expect(beto.persons.value, isNotNull);
      final key = beto.service.membership!.key;
      expect(beto.persons.value, isNot(contains(String.fromCharCodes(key))));
      expect(beto.persons.value!.length, 44);
    });
  });

  group('quién lleva el grupo', () {
    test('traspaso: Beto pasa a llevarlo, invita y quita; Ana ya no, y puede '
        'salir', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await beto.use();
      await expectLater(beto.service.transferOwnership(beto.idOf(caro)),
          fails(GroupError.notOwner));
      await ana.use();
      await ana.service.transferOwnership(ana.idOf(beto));
      expect(ana.service.membership!.isOwner, isFalse);
      expect(ana.service.liveInvite, isNull);
      await expectLater(ana.service.invite(), fails(GroupError.notOwner));
      await settle([ana, beto, caro]);
      expect(beto.service.membership!.isOwner, isTrue);
      expect(caro.service.members.firstWhere((m) => m.name == 'Beto').isOwner,
          isTrue);
      expect(caro.service.members.firstWhere((m) => m.name == 'Ana').isOwner,
          isFalse);
      await beto.use();
      final code = (await beto.service.invite()).code;
      final dani = await device('Dani');
      await dani.use();
      await dani.service.join(code: code, nick: 'Dani');
      await ana.use();
      await ana.service.leave();
      expect(ana.service.hasGroup, isFalse);
      await settle([beto, caro, dani]);
      expect(names(beto), ['Beto', 'Caro', 'Dani']);
    });

    test('quien lo lleva da señal cada semana: no se lo quitan por no '
        'cambiar nada', () async {
      await together([beto]);
      await settle([ana, beto]);
      final writes = server.writes;
      for (var week = 0; week < 8; week++) {
        clock.advance(const Duration(days: 7));
        expect(await ana.sync(auto: true), isTrue);
        expect(await beto.sync(full: true), isTrue);
      }
      expect(ana.service.membership!.isOwner, isTrue);
      expect(beto.service.membership!.isOwner, isFalse);
      // Una escritura por semana, y solo de quien lo lleva.
      expect(server.writes - writes, inInclusiveRange(7, 9));
    });

    test('grupo sin dueño: si quien lo lleva desaparece, a los 46 días lo '
        'recoge otro miembro y el grupo sigue', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      clock.advance(const Duration(days: 40));
      expect(await beto.sync(full: true), isTrue);
      expect(beto.service.membership!.isOwner, isFalse);
      clock.advance(const Duration(days: 7));
      expect(await beto.sync(full: true), isTrue);
      expect(beto.service.membership!.isOwner, isTrue);
      expect(await caro.sync(full: true), isTrue);
      expect(caro.service.membership!.isOwner, isFalse);
      expect(caro.service.members.firstWhere((m) => m.name == 'Beto').isOwner,
          isTrue);
      await beto.use();
      expect((await beto.service.invite()).code, hasLength(12));
      // Ana vuelve un día: es una más.
      expect(await ana.sync(full: true), isTrue);
      expect(ana.service.membership!.isOwner, isFalse);
      await ana.use();
      await expectLater(ana.service.invite(), fails(GroupError.notOwner));
    });
  });

  group('clave nueva al quitar a alguien', () {
    test('lo que se escribe después no se abre con la clave del quitado, y '
        'los que quedan siguen leyéndose', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await ana.movie('a-18', 'Dune (2021)', tmdb: 438631);
      await together([beto, caro]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto, caro]);
      final old = caro.service.membership!.key;
      final g = ana.service.membership!.groupId;
      final anaDevice = ana.deviceOf(ana);
      await ana.use();
      await ana.service.expel(ana.idOf(caro));
      expect(ana.service.membership!.epoch, 1);
      await ana.watch('a-18', 0.3);
      await settle([ana, beto]);
      // Beto recibió la clave y lee lo nuevo.
      expect(beto.service.membership!.epoch, 1);
      expect({for (final a in beto.service.activityOf(beto.idOf(ana))) a.key},
          {'m:603', 'm:438631'});
      expect(names(beto), ['Beto', 'Ana']);
      // Aunque Caro consiguiera los documentos, su clave ya no los abre.
      final crypto = fastCrypto();
      for (final part in [GroupPart.head, GroupPart.progress, GroupPart.list]) {
        final doc = server.docs[g]![MemoryGroupServer.keyOf(anaDevice, part)];
        if (doc == null) continue;
        final context =
            part == GroupPart.head ? '$g|$anaDevice' : '$g|$anaDevice|${part.name}';
        expect(await crypto.open(doc.blob, old, context), isNull,
            reason: part.name);
        expect(
            await crypto.open(
                doc.blob, ana.service.membership!.key, context),
            isNotNull,
            reason: part.name);
      }
      // Y el reparto no lleva nada para ella.
      final keys = server.docs[g]![MemoryGroupServer.keyOf(
          anaDevice, GroupPart.keys)]!;
      expect(String.fromCharCodes(keys.blob),
          isNot(contains(ana.deviceOf(caro))));
      expect(String.fromCharCodes(keys.blob), contains(ana.deviceOf(beto)));
    });

    test('quien entra después, con invitación nueva, lee a todos; y quien '
        'estaba apagado se pone al día al volver', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await beto.movie('b-1', 'Dune (2021)', tmdb: 438631);
      await together([beto, caro]);
      await ana.watch('a-17', 0.4);
      await beto.watch('b-1', 0.2);
      await settle([ana, beto, caro]);
      await ana.use();
      await ana.service.expel(ana.idOf(caro));
      // Beto sigue apagado. Entra Dani.
      await settle([ana]);
      await ana.use();
      final code = (await ana.service.invite()).code;
      final dani = await device('Dani');
      await dani.use();
      await dani.service.join(code: code, nick: 'Dani');
      await settle([ana, dani]);
      expect(dani.service.activityOf(dani.idOf(ana)).single.key, 'm:603');
      // Lo de Beto aún va con la clave anterior: Dani no lo abre todavía,
      // pero lo ve como miembro en cuanto vuelve.
      await settle([beto, ana, dani]);
      expect(names(dani), ['Dani', 'Ana', 'Beto']);
      expect(dani.service.activityOf(dani.idOf(beto)).single.key, 'm:438631');
      expect(beto.service.activityOf(beto.idOf(ana)).single.key, 'm:603');
    });

    test('tras un traspaso, quien lo lleva ahora también cambia la clave',
        () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await ana.use();
      await ana.service.transferOwnership(ana.idOf(beto));
      await settle([ana, beto, caro]);
      await beto.use();
      await beto.service.expel(beto.idOf(caro));
      await ana.watch('a-17', 0.4);
      await settle([beto, ana]);
      expect(ana.service.membership!.epoch, 1);
      expect(beto.service.activityOf(beto.idOf(ana)).single.key, 'm:603');
      expect(await caro.sync(), isFalse);
    });
  });

  group('no compartir este título', () {
    test('deja de verse, también lo ya subido; lo demás sigue', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await ana.movie('a-18', 'Dune (2021)', tmdb: 438631);
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await ana.watch('a-18', 0.3);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)), hasLength(2));
      await ana.use();
      await ana.service.setHidden('m:603', true);
      expect(ana.service.isHidden('m:603'), isTrue);
      expect(ana.service.hasPending, isTrue);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)).single.key, 'm:438631');
      expect('${await ana.plain(GroupPart.progress)}', isNot(contains('603')));
      // Sigo viéndola y sigue sin salir.
      clock.advance(const Duration(minutes: 5));
      await ana.watch('a-17', 0.6);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)).single.key, 'm:438631');
      // En mi historial no cambia nada.
      expect(await ana.fractionOf('a-17'), closeTo(0.6, 0.01));
      await ana.use();
      await ana.service.setHidden('m:603', false);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)), hasLength(2));
    });

    test('se recuerda al cerrar la app y al salir del grupo', () async {
      await together([beto]);
      await beto.use();
      await beto.service.setHidden('m:603', true);
      beto.create();
      await beto.service.load();
      expect(beto.service.hidden, {'m:603'});
      await beto.service.leave();
      expect(beto.service.hidden, {'m:603'});
    });
  });
}
