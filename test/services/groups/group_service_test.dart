import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_quota.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/groups/group_store.dart';
import 'package:rensi_iptv/services/history_received.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_harness.dart';

Matcher fails(GroupError error) =>
    throwsA(isA<GroupException>().having((e) => e.error, 'error', error));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Cada aparato simulado tiene su base de datos, en memoria y aparte.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late GroupClock clock;
  late MemoryGroupServer server;
  late GroupDevice ana, beto, caro;
  final devices = <GroupDevice>[];

  Future<GroupDevice> device(String name,
      {Duration skew = Duration.zero}) async {
    final d = GroupDevice(name, server, clock, skew: skew);
    devices.add(d);
    await d.setUp();
    return d;
  }

  /// Ana crea el grupo y los demás entran con su código.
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

  /// Todos sincronizan hasta que nadie tiene nada nuevo.
  Future<void> settle(List<GroupDevice> all) async {
    for (var round = 0; round < 2; round++) {
      for (final d in all) {
        // El servicio no admite dos subidas del mismo documento en un minuto.
        clock.advance(const Duration(seconds: 61));
        expect(await d.sync(), isTrue, reason: d.name);
        expect(d.service.hasPending, isFalse, reason: d.name);
      }
    }
  }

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

  group('crear, invitar y unirse', () {
    test('quien entra ve el nombre del grupo y a los demás', () async {
      final code = await together([beto]);
      expect(GroupCode.parse(code), code);
      expect(beto.service.membership!.name, 'Casa');
      expect(beto.service.membership!.isOwner, isFalse);
      expect(ana.service.membership!.isOwner, isTrue);
      await settle([ana, beto]);
      expect([for (final m in ana.service.members) m.name], ['Ana', 'Beto']);
      final seen = beto.service.members;
      expect([for (final m in seen) m.name], ['Beto', 'Ana']);
      expect(seen.first.isMe, isTrue);
      expect(seen.last.isOwner, isTrue);
      expect(seen.last.devices, ['TV de Ana']);
    });

    test('se puede escribir el código con guion y en minúsculas', () async {
      await ana.use();
      await ana.service.create(name: 'Casa', nick: 'Ana');
      final code = (await ana.service.invite()).code;
      await beto.use();
      await beto.service
          .join(code: GroupCode.format(code).toLowerCase(), nick: 'Beto');
      expect(beto.service.hasGroup, isTrue);
    });

    test('el apodo se recorta a 20 caracteres', () async {
      await ana.use();
      await ana.service.create(
          name: 'Casa', nick: '  Ana   María de todos los Santos  ');
      expect(ana.service.membership!.nick, 'Ana María de todos l');
    });

    test('un código que no existe o mal escrito no entra', () async {
      await together([]);
      await beto.use();
      await expectLater(beto.service.join(code: 'ZZZZZZZZ', nick: 'Beto'),
          fails(GroupError.badCode));
      await expectLater(beto.service.join(code: 'corto', nick: 'Beto'),
          fails(GroupError.badCode));
      expect(beto.service.hasGroup, isFalse);
    });

    test('la invitación caduca a las 48 horas', () async {
      await ana.use();
      await ana.service.create(name: 'Casa', nick: 'Ana');
      final invite = await ana.service.invite();
      expect(invite.expires.difference(ana.now), const Duration(hours: 48));
      clock.advance(const Duration(hours: 47));
      expect(ana.service.liveInvite?.code, invite.code);
      clock.advance(const Duration(hours: 2));
      expect(ana.service.liveInvite, isNull);
      await beto.use();
      await expectLater(beto.service.join(code: invite.code, nick: 'Beto'),
          fails(GroupError.codeExpired));
    });

    test('una invitación nueva anula la anterior', () async {
      await ana.use();
      await ana.service.create(name: 'Casa', nick: 'Ana');
      final first = (await ana.service.invite()).code;
      final second = (await ana.service.invite()).code;
      expect(second, isNot(first));
      expect(server.invites.length, 1);
      await beto.use();
      await expectLater(beto.service.join(code: first, nick: 'Beto'),
          fails(GroupError.badCode));
      await beto.service.join(code: second, nick: 'Beto');
    });

    test('anular la invitación la deja sin efecto', () async {
      final code = await together([]);
      await ana.service.revokeInvite();
      expect(ana.service.liveInvite, isNull);
      await beto.use();
      await expectLater(beto.service.join(code: code, nick: 'Beto'),
          fails(GroupError.badCode));
    });

    test('solo invita quien creó el grupo', () async {
      await together([beto]);
      await beto.use();
      await expectLater(beto.service.invite(), fails(GroupError.notOwner));
    });

    test('no caben más de ocho', () async {
      final code = await together([beto, caro]);
      for (var i = 0; i < 5; i++) {
        final d = await device('Extra$i');
        await d.use();
        await d.service.join(code: code, nick: d.name);
      }
      final late = await device('Tarde');
      await late.use();
      await expectLater(late.service.join(code: code, nick: 'Tarde'),
          fails(GroupError.full));
      expect(late.service.hasGroup, isFalse);
      expect(server.membersOf(server.groups.keys.single).length, 8);
    });

    test('al volver a abrir la app sigue en el grupo', () async {
      await together([beto]);
      await settle([ana, beto]);
      final again = beto.create();
      await again.load();
      expect(again.membership!.name, 'Casa');
      expect([for (final m in again.members) m.name], ['Beto', 'Ana']);
    });
  });

  group('actividad', () {
    setUp(() async {
      // La misma película en dos proveedores: otro identificador, otro nombre.
      await ana.movie('a-17', 'ES | Matrix (1999) 4K', tmdb: 603);
      await beto.movie('b-900', 'The Matrix [1999] LATINO', tmdb: 603);
    });

    test('cada uno ve por dónde va el otro, sin tocar su historial', () async {
      await together([beto]);
      await ana.watch('a-17', 0.4, title: 'ES | Matrix (1999) 4K');
      await settle([ana, beto]);
      final seen = beto.service.activityOf(beto.idOf(ana));
      expect(seen.single.key, 'm:603');
      expect(seen.single.title, 'Matrix');
      expect(seen.single.year, 1999);
      expect(seen.single.position, const Duration(minutes: 40));
      expect(seen.single.duration, const Duration(minutes: 100));
      // Nada ajeno llega a mi historial sin pedirlo.
      expect(await beto.fractionOf('b-900'), isNull);
      expect(beto.service.activityOf(beto.idOf(beto)), isEmpty);
    });

    test('lo más reciente, primero', () async {
      await ana.movie('a-2', 'Dune (2021)', tmdb: 438631);
      await together([beto]);
      await ana.watch('a-17', 0.4);
      clock.advance(const Duration(minutes: 10));
      await ana.watch('a-2', 0.1);
      await settle([ana, beto]);
      expect([for (final a in beto.service.activityOf(beto.idOf(ana))) a.key],
          ['m:438631', 'm:603']);
      clock.advance(const Duration(minutes: 10));
      await ana.watch('a-17', 0.6);
      await settle([ana, beto]);
      expect([for (final a in beto.service.activityOf(beto.idOf(ana))) a.key],
          ['m:603', 'm:438631']);
    });

    test('un reloj adelantado tres horas no cambia el orden', () async {
      final dani = await device('Dani', skew: const Duration(hours: 3));
      await dani.movie('d-1', 'Matrix (1999)', tmdb: 603);
      await dani.movie('d-2', 'Dune (2021)', tmdb: 438631);
      await together([dani]);
      await dani.watch('d-1', 0.3);
      await settle([dani, ana]);
      clock.advance(const Duration(minutes: 10));
      await dani.watch('d-2', 0.3);
      await settle([dani, ana]);
      final m = dani.store.data;
      // Sus fechas van en la hora del servicio, no en la suya.
      expect(m.skewMs, -const Duration(hours: 3).inMilliseconds);
      expect(m.progress.records['m:603']!.at,
          lessThan(clock.now.millisecondsSinceEpoch));
      expect([for (final a in ana.service.activityOf(ana.idOf(dani))) a.key],
          ['m:438631', 'm:603']);
    });

    test('sin id de TMDb se reconoce por título y año', () async {
      await ana.movie('a-2', 'ES | Dune (2021) 4K');
      await together([beto]);
      await ana.watch('a-2', 0.25);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)).single.key,
          'mt:dune:2021');
    });

    test('una película sin año en el nombre no se comparte', () async {
      await ana.movie('a-4', 'Una cualquiera');
      await together([beto]);
      await ana.watch('a-4', 0.5);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)), isEmpty);
    });

    test('episodios: la serie por su id, temporada y número', () async {
      await ana.series('sa', 'Juego de tronos', tmdb: 1399);
      await together([beto]);
      await ana.watch('sa-e2', 0.5, episode: true);
      await settle([ana, beto]);
      final seen = beto.service.activityOf(beto.idOf(ana));
      expect(seen.single.key, 'e:1399:1:2');
      expect(seen.single.title, 'Juego de tronos');
    });

    test('un episodio de una serie sin id de TMDb no se comparte', () async {
      await ana.series('sx', 'Serie rara (2020)');
      await together([beto]);
      await ana.watch('sx-e1', 0.5, episode: true);
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)), isEmpty);
    });

    test('pausar lo que comparto retira lo mío de los demás', () async {
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await beto.watch('b-900', 0.1);
      await settle([ana, beto]);
      expect(ana.service.activityOf(ana.idOf(beto)), hasLength(1));
      await beto.use();
      await beto.service.setShare(false);
      await settle([beto, ana]);
      expect(ana.service.activityOf(ana.idOf(beto)), isEmpty);
      expect(ana.service.members.last.share, isFalse);
      // Sigo viendo lo de quien sí comparte.
      expect(beto.service.activityOf(beto.idOf(ana)), hasLength(1));
      final doc = await beto.plain(GroupPart.progress);
      expect(doc!['records'], isEmpty);
      await beto.service.setShare(true);
      await settle([beto, ana]);
      expect(ana.service.activityOf(ana.idOf(beto)), hasLength(1));
    });

    test('lo que borro de mi historial deja de verse en el grupo', () async {
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await ana.use();
      await ana.db.delete(ana.db.watchHistories).go();
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)), isEmpty);
    });
  });

  group('seguir donde lo dejó otro', () {
    setUp(() async {
      await ana.movie('a-17', 'ES | Matrix (1999) 4K', tmdb: 603);
      await beto.movie('b-900', 'The Matrix [1999] LATINO', tmdb: 603);
    });

    test('me pongo donde iba, en MI proveedor, y consta de quién', () async {
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await beto.use();
      final f = await beto.service.follow(beto.idOf(ana), 'm:603');
      expect(f!.from, 'Ana');
      expect(f.streamId, 'b-900');
      expect(await beto.fractionOf('b-900'), closeTo(0.4, 0.001));
      expect(beto.service.followOf('m:603')!.from, 'Ana');
      // Ahora es mío: los demás lo ven en mi actividad.
      await settle([beto, ana]);
      expect(ana.service.activityOf(ana.idOf(beto)).single.position,
          const Duration(minutes: 40));
    });

    test('se anuncia como recibido: no se reenvía como visto aquí', () async {
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await beto.use();
      final seen = <HistoryReceived>[];
      final sub = EventBus()
          .on<HistoryReceived>(HistoryReceived.event)
          .listen(seen.add);
      await beto.service.follow(beto.idOf(ana), 'm:603');
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen.single.rows.single.playlistId, beto.playlist);
    });

    test('deshacer devuelve mi avance de antes', () async {
      await together([beto]);
      await beto.watch('b-900', 0.1);
      clock.advance(const Duration(minutes: 5));
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await beto.use();
      await beto.service.follow(beto.idOf(ana), 'm:603');
      expect(await beto.fractionOf('b-900'), closeTo(0.4, 0.001));
      await beto.service.undoFollow('m:603');
      expect(await beto.fractionOf('b-900'), closeTo(0.1, 0.001));
      expect(beto.service.followOf('m:603'), isNull);
    });

    test('deshacer lo que no había empezado lo quita de mi historial',
        () async {
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await beto.use();
      await beto.service.follow(beto.idOf(ana), 'm:603');
      await beto.service.undoFollow('m:603');
      expect(await beto.fractionOf('b-900'), isNull);
      await settle([beto, ana]);
      expect(ana.service.activityOf(ana.idOf(beto)), isEmpty);
    });

    test('seguir dos veces y deshacer vuelve al principio', () async {
      await together([beto]);
      await beto.watch('b-900', 0.1);
      clock.advance(const Duration(minutes: 5));
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await beto.use();
      await beto.service.follow(beto.idOf(ana), 'm:603');
      clock.advance(const Duration(minutes: 5));
      await ana.watch('a-17', 0.8);
      await settle([ana, beto]);
      await beto.use();
      await beto.service.follow(beto.idOf(ana), 'm:603');
      expect(await beto.fractionOf('b-900'), closeTo(0.8, 0.001));
      await beto.service.undoFollow('m:603');
      expect(await beto.fractionOf('b-900'), closeTo(0.1, 0.001));
    });

    test('sin id de TMDb: por título y año, y no por otra del mismo nombre',
        () async {
      await ana.movie('a-2', 'ES | Dune (2021) 4K');
      await beto.movie('b-2', 'Dune (2021) LATINO HD');
      await beto.movie('b-3', 'Dune (1984)');
      await together([beto]);
      await ana.watch('a-2', 0.25);
      await settle([ana, beto]);
      await beto.use();
      final f = await beto.service.follow(beto.idOf(ana), 'mt:dune:2021');
      expect(f!.streamId, 'b-2');
      expect(await beto.fractionOf('b-2'), closeTo(0.25, 0.001));
      expect(await beto.fractionOf('b-3'), isNull);
    });

    test('un episodio cae en el mismo episodio de mi proveedor', () async {
      await ana.series('sa', 'Juego de tronos', tmdb: 1399);
      await beto.series('sb', 'Game of Thrones (2011)', tmdb: 1399);
      await together([beto]);
      await ana.watch('sa-e2', 0.5, episode: true);
      await settle([ana, beto]);
      await beto.use();
      final f = await beto.service.follow(beto.idOf(ana), 'e:1399:1:2');
      expect(f!.streamId, 'sb-e2');
      // El minuto es el mismo; la duración, la de la copia de Beto.
      expect(await beto.positionOf('sb-e2'), const Duration(minutes: 50));
      expect(await beto.fractionOf('sb-e1'), isNull);
    });

    test('lo que no está en mi proveedor no se puede seguir', () async {
      await ana.movie('a-9', 'Solo de Ana (2020)', tmdb: 777);
      await together([beto]);
      await ana.watch('a-9', 0.5);
      await settle([ana, beto]);
      await beto.use();
      expect(await beto.service.follow(beto.idOf(ana), 'm:777'), isNull);
      expect(beto.service.followOf('m:777'), isNull);
      expect(beto.service.activityOf(beto.idOf(beto)), isEmpty);
    });

    test('lo seguido se queda en mi historial al salir del grupo', () async {
      await together([beto]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      await beto.use();
      await beto.service.follow(beto.idOf(ana), 'm:603');
      await beto.service.leave();
      expect(await beto.fractionOf('b-900'), closeTo(0.4, 0.001));
    });
  });

  group('lista del grupo', () {
    test('lo que añade uno lo ven todos, con quién lo puso', () async {
      await together([beto]);
      await ana.service.addToList(
          isShow: false,
          tmdb: 603,
          title: 'Matrix',
          year: 1999,
          poster: '/m.jpg');
      await settle([ana, beto]);
      final item = beto.service.list.single;
      expect(item.key, 'movie|603');
      expect(item.title, 'Matrix');
      expect(item.by, 'Ana');
      expect(item.poster, '/m.jpg');
    });

    test('solo viaja la ruta del póster de TMDb, nunca una dirección',
        () async {
      await together([beto]);
      await ana.service.addToList(
          isShow: true,
          tmdb: 1399,
          title: 'Tronos',
          poster: 'http://proveedor.example/p.jpg');
      await settle([ana, beto]);
      expect(beto.service.list.single.poster, '');
    });

    test('lo que quita uno se quita a todos, y quien llega después no lo ve',
        () async {
      final code = await together([beto]);
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await ana.service.addToList(isShow: true, tmdb: 1399, title: 'Tronos');
      await settle([ana, beto]);
      clock.advance(const Duration(minutes: 1));
      await beto.service.removeFromList('movie|603');
      await settle([beto, ana]);
      expect([for (final i in ana.service.list) i.key], ['tv|1399']);
      await caro.use();
      await caro.service.join(code: code, nick: 'Caro');
      await settle([caro, ana, beto]);
      expect([for (final i in caro.service.list) i.key], ['tv|1399']);
      expect([for (final i in ana.service.list) i.key], ['tv|1399']);
    });

    test('volver a añadir lo quitado gana al borrado', () async {
      await together([beto]);
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto]);
      clock.advance(const Duration(minutes: 1));
      await beto.service.removeFromList('movie|603');
      await settle([beto, ana]);
      clock.advance(const Duration(minutes: 1));
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto]);
      expect(beto.service.list.single.key, 'movie|603');
      expect(ana.service.list.single.key, 'movie|603');
    });

    test('cambios de dos sin red: al volver, todos quedan igual', () async {
      await together([beto]);
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto]);
      server.offline = true;
      clock.advance(const Duration(minutes: 1));
      await beto.service.removeFromList('movie|603');
      clock.advance(const Duration(minutes: 1));
      await ana.service.addToList(isShow: true, tmdb: 1399, title: 'Tronos');
      expect(await ana.sync(), isFalse);
      expect(ana.service.error, GroupError.offline);
      // Lo hecho sin red se ve aquí aunque no haya subido.
      expect(ana.service.list.length, 2);
      server.offline = false;
      await settle([ana, beto]);
      expect([for (final i in ana.service.list) i.key], ['tv|1399']);
      expect([for (final i in beto.service.list) i.key], ['tv|1399']);
      expect(ana.service.error, isNull);
    });

    test('tres a la vez: da igual el orden en que sincronicen', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await ana.service.addToList(isShow: false, tmdb: 1, title: 'Uno');
      clock.advance(const Duration(seconds: 30));
      await beto.service.addToList(isShow: false, tmdb: 2, title: 'Dos');
      clock.advance(const Duration(seconds: 30));
      await caro.service.addToList(isShow: false, tmdb: 3, title: 'Tres');
      clock.advance(const Duration(seconds: 30));
      await ana.service.removeFromList('movie|1');
      await settle([caro, ana, beto]);
      await settle([beto, caro, ana]);
      for (final d in [ana, beto, caro]) {
        expect({for (final i in d.service.list) i.key},
            {'movie|2', 'movie|3'},
            reason: d.name);
      }
      // Y ya nadie tiene nada que subir.
      final writes = server.writes;
      await settle([ana, caro, beto]);
      expect(server.writes, writes);
    });

    test('«la vi» y «me apunto»: cada uno lo suyo, y todos lo ven', () async {
      await together([beto, caro]);
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto, caro]);
      await beto.service.setMark('movie|603', GroupMark.seen);
      await caro.service.setMark('movie|603', GroupMark.joining);
      await settle([beto, caro, ana]);
      final seen = ana.service.list.single;
      expect(seen.seenBy, ['Beto']);
      expect(seen.joining, ['Caro']);
      expect(seen.mine, isNull);
      expect(beto.service.list.single.mine, GroupMark.seen);
      expect(beto.service.list.single.joining, ['Caro']);
      // Cambiar de idea y quitarla.
      clock.advance(const Duration(minutes: 1));
      await beto.service.setMark('movie|603', GroupMark.joining);
      await caro.service.setMark('movie|603', null);
      await settle([beto, caro, ana]);
      expect(ana.service.list.single.seenBy, isEmpty);
      expect(ana.service.list.single.joining, ['Beto']);
      expect(caro.service.list.single.mine, isNull);
    });

    test('qué se puede abrir: lo que está en MI proveedor', () async {
      await beto.movie('b-900', 'The Matrix (1999)', tmdb: 603);
      await beto.series('sb', 'Tronos', tmdb: 1399);
      await together([beto]);
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await ana.service.addToList(isShow: true, tmdb: 1399, title: 'Tronos');
      await ana.service.addToList(isShow: false, tmdb: 9, title: 'Otra');
      await settle([ana, beto]);
      await beto.use();
      expect(await beto.service.openable(), {'movie|603', 'tv|1399'});
      await ana.use();
      expect(await ana.service.openable(), isEmpty);
    });

    test('la lista sobrevive a que se vaya quien la llenó', () async {
      await together([beto, caro]);
      await beto.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([beto, ana, caro]);
      await beto.use();
      await beto.service.leave();
      expect(await ana.sync(full: true), isTrue);
      expect(await caro.sync(full: true), isTrue);
      expect(ana.service.list.single.key, 'movie|603');
      expect(caro.service.list.single.key, 'movie|603');
    });
  });

  group('salir, quitar y borrar', () {
    test('quien sale deja de figurar y no queda nada suyo en el servicio',
        () async {
      await together([beto]);
      await settle([ana, beto]);
      await beto.use();
      await beto.service.leave();
      expect(beto.service.hasGroup, isFalse);
      expect(beto.secrets.value, isNull);
      expect(server.membersOf(server.groups.keys.single), hasLength(1));
      expect(
          server.docs.values.single.values
              .every((d) => d.memberId == ana.deviceOf(ana)),
          isTrue);
      expect(await ana.sync(full: true), isTrue);
      expect([for (final m in ana.service.members) m.name], ['Ana']);
    });

    test('quien creó el grupo no sale: lo borra', () async {
      await together([beto]);
      await ana.use();
      await expectLater(ana.service.leave(), fails(GroupError.notOwner));
      expect(ana.service.hasGroup, isTrue);
    });

    test('el quitado se entera, pierde el acceso y no vuelve con el código',
        () async {
      final code = await together([beto, caro]);
      await settle([ana, beto, caro]);
      await ana.use();
      await ana.service.expel(ana.idOf(beto));
      expect([for (final m in ana.service.members) m.name],
          isNot(contains('Beto')));
      expect(await beto.sync(), isFalse);
      expect(beto.service.hasGroup, isFalse);
      expect(beto.service.ended, GroupError.expelled);
      await beto.use();
      await expectLater(beto.service.join(code: code, nick: 'Beto'),
          fails(GroupError.badCode));
      // Ni con una invitación nueva, con esa identidad.
      await ana.use();
      final fresh = (await ana.service.invite()).code;
      await beto.use();
      await expectLater(beto.service.join(code: fresh, nick: 'Beto'),
          fails(GroupError.banned));
      // Los demás siguen.
      expect(await caro.sync(full: true), isTrue);
      expect([for (final m in caro.service.members) m.name],
          ['Caro', 'Ana']);
    });

    test('solo quita quien creó el grupo', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await beto.use();
      await expectLater(
          beto.service.expel(beto.idOf(caro)), fails(GroupError.notOwner));
      expect(await caro.sync(), isTrue);
    });

    test('al borrar el grupo los demás lo saben y no queda nada', () async {
      await together([beto]);
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto]);
      await ana.use();
      await ana.service.deleteGroup();
      expect(ana.service.hasGroup, isFalse);
      expect(server.groups, isEmpty);
      expect(server.docs, isEmpty);
      expect(server.owners, isEmpty);
      expect(server.invites, isEmpty);
      expect(await beto.sync(), isFalse);
      expect(beto.service.hasGroup, isFalse);
      expect(beto.service.ended, GroupError.gone);
      expect(beto.service.list, isEmpty);
    });
  });

  group('sin red', () {
    test('no se pierde nada: lo visto sube al volver', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto]);
      await settle([ana, beto]);
      server.offline = true;
      await ana.watch('a-17', 0.4);
      expect(await ana.sync(), isFalse);
      expect(ana.service.error, GroupError.offline);
      expect(ana.service.hasGroup, isTrue);
      // Lo último conocido sigue a la vista.
      expect([for (final m in ana.service.members) m.name], ['Ana', 'Beto']);
      server.offline = false;
      await settle([ana, beto]);
      expect(beto.service.activityOf(beto.idOf(ana)).single.key, 'm:603');
    });

    test('crear y unirse sin red fallan sin dejar nada a medias', () async {
      server.offline = true;
      await ana.use();
      await expectLater(ana.service.create(name: 'Casa', nick: 'Ana'),
          fails(GroupError.offline));
      expect(ana.service.hasGroup, isFalse);
      expect(ana.secrets.value, isNull);
      server.offline = false;
      final code = await together([]);
      server.offline = true;
      await beto.use();
      await expectLater(beto.service.join(code: code, nick: 'Beto'),
          fails(GroupError.offline));
      expect(beto.service.hasGroup, isFalse);
    });

    test('un fallo de red no se confunde con que me hayan quitado', () async {
      await together([beto]);
      await settle([ana, beto]);
      server.offline = true;
      expect(await beto.sync(full: true), isFalse);
      expect(beto.service.hasGroup, isTrue);
      expect(beto.service.ended, isNull);
    });
  });

  group('gasto', () {
    test('sin novedades, una pasada son dos lecturas y ninguna escritura',
        () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      final reads = server.reads, writes = server.writes;
      clock.advance(const Duration(minutes: 5));
      expect(await beto.sync(), isTrue);
      // La consulta vacía y la comprobación de que sigo siendo miembro.
      expect(server.reads - reads, 2);
      expect(server.writes, writes);
    });

    test('un cambio: una escritura para quien lo hace, y a los demás les '
        'llega solo ese documento', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await ana.watch('a-17', 0.4);
      final writes = server.writes;
      clock.advance(const Duration(minutes: 5));
      expect(await ana.sync(), isTrue);
      expect(server.writes - writes, 1);
      final reads = server.reads;
      expect(await beto.sync(), isTrue);
      expect(server.reads - reads, 2);
      expect(server.writes - writes, 1);
    });

    test('cada seis horas, una lectura más para saber si alguien salió; si '
        'nadie, no se vuelve a leer el grupo', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      // Caro entró después que Beto: la primera comprobación lo relee todo.
      clock.advance(const Duration(hours: 6, minutes: 1));
      expect(await beto.sync(), isTrue);
      clock.advance(const Duration(hours: 5));
      var reads = server.reads;
      expect(await beto.sync(), isTrue);
      expect(server.reads - reads, 2);
      clock.advance(const Duration(hours: 1, minutes: 1));
      reads = server.reads;
      expect(await beto.sync(), isTrue);
      expect(server.reads - reads, 3);
    });

    test('quien entra se ve en la siguiente pasada, sin releer el grupo',
        () async {
      final code = await together([beto]);
      await settle([ana, beto]);
      await caro.use();
      await caro.service.join(code: code, nick: 'Caro');
      clock.advance(const Duration(minutes: 5));
      final reads = server.reads;
      expect(await beto.sync(), isTrue);
      expect([for (final m in beto.service.members) m.name],
          ['Beto', 'Ana', 'Caro']);
      expect(server.reads - reads, 2);
    });

    test('si alguien salió, se nota en la siguiente comprobación', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await caro.use();
      await caro.service.leave();
      clock.advance(const Duration(minutes: 5));
      expect(await beto.sync(), isTrue);
      expect([for (final m in beto.service.members) m.name],
          ['Beto', 'Ana', 'Caro']);
      clock.advance(const Duration(hours: 6));
      expect(await beto.sync(), isTrue);
      expect([for (final m in beto.service.members) m.name], ['Beto', 'Ana']);
    });

    test('subir un cambio no lee lo de los demás', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await beto.movie('b-1', 'Dune (2021)', tmdb: 438631);
      await together([beto]);
      await settle([ana, beto]);
      await beto.watch('b-1', 0.2);
      await settle([beto]);
      await ana.watch('a-17', 0.4);
      clock.advance(const Duration(minutes: 30));
      final reads = server.reads, writes = server.writes;
      expect(await ana.sync(push: true), isTrue);
      // Solo la comprobación de que sigo siendo miembro.
      expect(server.reads - reads, 1);
      expect(server.writes - writes, 1);
      expect(ana.service.activityOf(ana.idOf(beto)), isEmpty);
      // Lo de Beto llega con la consulta.
      expect(await ana.sync(auto: true), isTrue);
      expect(ana.service.activityOf(ana.idOf(beto)), hasLength(1));
    });

    test('dos cambios en menos de un minuto: el segundo espera y sube '
        'después, sin que el servicio rechace nada', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto]);
      await settle([ana, beto]);
      await ana.watch('a-17', 0.2);
      clock.advance(const Duration(minutes: 2));
      expect(await ana.sync(), isTrue);
      clock.advance(const Duration(seconds: 20));
      await ana.watch('a-17', 0.5);
      final writes = server.writes;
      expect(await ana.sync(), isTrue);
      expect(ana.service.hasPending, isTrue);
      expect(server.writes, writes);
      clock.advance(const Duration(seconds: 45));
      expect(await ana.sync(), isTrue);
      expect(ana.service.hasPending, isFalse);
      expect(server.writes, writes + 1);
      await settle([beto]);
      expect(beto.service.activityOf(beto.idOf(ana)).single.position,
          const Duration(minutes: 50));
    });

    test('un día normal en un grupo de cinco: menos de 50 lecturas y de 8 '
        'escrituras por aparato', () async {
      final dani = await device('Dani'), eva = await device('Eva');
      final all = [ana, beto, caro, dani, eva];
      for (final d in all) {
        for (var i = 0; i < 6; i++) {
          await d.movie('${d.name}-$i', 'Película $i (2020)', tmdb: 100 + i);
        }
      }
      await together([beto, caro, dani, eva]);
      await settle(all);
      // Otro día de cuota. Tres horas de tarde: cada uno ve seis títulos. La
      // app se pone al día al abrirse, al pausar o terminar cada título y
      // un par de veces más navegando; mientras se reproduce, nunca.
      clock.now = DateTime.utc(2027, 1, 13, 1);
      for (final d in all) {
        expect(d.service.usage.reads, 0);
        expect(await d.sync(auto: true), isTrue, reason: d.name);
      }
      for (var title = 0; title < 6; title++) {
        clock.advance(const Duration(minutes: 28));
        for (final d in all) {
          await d.watch('${d.name}-$title', 0.3 + title / 100);
          // Al pausar o terminar: sube lo mío.
          expect(await d.sync(push: true), isTrue, reason: '${d.name} $title');
        }
        if (title.isOdd) continue;
        clock.advance(const Duration(minutes: 2));
        for (final d in all) {
          expect(await d.sync(auto: true), isTrue, reason: '${d.name} $title');
        }
      }
      for (final d in all) {
        final u = d.service.usage;
        printOnFailure('${d.name}: ${u.reads} lecturas, ${u.writes} envíos');
        expect(u.reads, lessThanOrEqualTo(50), reason: '${d.name} lecturas');
        expect(u.writes, lessThanOrEqualTo(8), reason: '${d.name} envíos');
        expect(u.writes, greaterThanOrEqualTo(6), reason: d.name);
      }
      // Y todos saben por dónde va cada uno.
      await settle(all);
      expect(eva.service.activityOf(eva.idOf(ana)), hasLength(6));
    });

    test('el contador es de este aparato y empieza de cero cada día de cuota',
        () async {
      await together([beto]);
      await settle([ana, beto]);
      final before = beto.service.usage;
      expect(before.reads, greaterThan(0));
      expect(before.day, '2027-01-10');
      // Se conserva al cerrar y abrir.
      final again = beto.create();
      await again.load();
      expect(again.usage.reads, before.reads);
      // Medianoche del Pacífico: las 08:00 UTC en enero.
      clock.now = DateTime.utc(2027, 1, 11, 7, 59);
      expect(again.usage.reads, before.reads);
      clock.now = DateTime.utc(2027, 1, 11, 8, 1);
      expect(again.usage.reads, 0);
      expect(again.usage.day, '2027-01-11');
    });

    test('presupuesto: la app deja de consultar sola al llegar al del día; '
        'lo que pide el usuario sigue hasta el tope', () async {
      await together([beto]);
      await settle([ana, beto]);
      clock.advance(const Duration(days: 1));
      final small = beto.create(budget: const GroupBudget(reads: 12));
      await small.load();
      while (small.usage.reads < 12) {
        clock.advance(const Duration(minutes: 15));
        expect(await beto.sync(auto: true), isTrue);
      }
      var requests = server.requests;
      clock.advance(const Duration(minutes: 15));
      expect(await beto.sync(auto: true), isFalse);
      expect(server.requests, requests);
      expect(small.error, isNull);
      // Al abrir la pantalla del grupo sí se pone al día.
      expect(await beto.sync(), isTrue);
      while (small.usage.reads < 36) {
        clock.advance(const Duration(minutes: 1));
        expect(await beto.sync(), isTrue);
      }
      requests = server.requests;
      expect(await beto.sync(), isFalse);
      expect(server.requests, requests);
      // Mañana, otra vez.
      clock.advance(const Duration(days: 1));
      expect(await beto.sync(auto: true), isTrue);
    });
  });

  group('cuota del servicio agotada', () {
    setUp(() async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
    });

    test('se avisa y no sale ni una petición hasta la renovación', () async {
      await together([beto]);
      await settle([ana, beto]);
      server.exhausted = true;
      clock.advance(const Duration(minutes: 5));
      expect(await ana.sync(), isFalse);
      expect(ana.service.error, GroupError.quota);
      // Son las 20:09 UTC del 10 de enero: la cuota vuelve a las 08:00 UTC del
      // 11, y se reintenta entre 5 y 25 minutos después.
      final until = ana.service.quotaUntil!.toUtc();
      expect(until.isAfter(DateTime.utc(2027, 1, 11, 8, 4)), isTrue);
      expect(until.isBefore(DateTime.utc(2027, 1, 11, 8, 26)), isTrue);
      final requests = server.requests;
      for (var i = 0; i < 20; i++) {
        clock.advance(const Duration(minutes: 15));
        expect(await ana.sync(auto: i.isEven), isFalse);
        expect(ana.service.error, GroupError.quota);
      }
      expect(server.requests, requests);
      expect(ana.service.hasGroup, isTrue);
      expect(ana.service.ended, isNull);
    });

    test('nada se pierde: lo visto y lo recomendado suben al renovarse',
        () async {
      await together([beto]);
      await settle([ana, beto]);
      server.exhausted = true;
      clock.advance(const Duration(minutes: 5));
      await ana.watch('a-17', 0.4);
      await ana.service.addToList(isShow: true, tmdb: 1399, title: 'Tronos');
      expect(await ana.sync(), isFalse);
      // Lo mío se ve aquí aunque no haya subido.
      expect(ana.service.list.single.title, 'Tronos');
      // Al día siguiente el servicio vuelve.
      server.exhausted = false;
      clock.now =
          ana.service.quotaUntil!.toUtc().add(const Duration(minutes: 1));
      expect(ana.service.quotaUntil, isNull);
      await settle([ana, beto]);
      expect(ana.service.error, isNull);
      expect(beto.service.list.single.title, 'Tronos');
      expect(beto.service.activityOf(beto.idOf(ana)).single.key, 'm:603');
    });

    test('si al renovarse sigue agotada, un solo intento y a esperar otro día',
        () async {
      await together([]);
      await settle([ana]);
      server.exhausted = true;
      clock.advance(const Duration(minutes: 5));
      expect(await ana.sync(), isFalse);
      final first = ana.service.quotaUntil!;
      clock.now = first.toUtc().add(const Duration(seconds: 1));
      final requests = server.requests;
      expect(await ana.sync(auto: true), isFalse);
      expect(server.requests, requests + 1);
      final second = ana.service.quotaUntil!;
      expect(second.difference(first).inHours, inInclusiveRange(23, 25));
      expect(await ana.sync(auto: true), isFalse);
      expect(server.requests, requests + 1);
    });

    test('se recuerda al cerrar y abrir la app', () async {
      await together([]);
      await settle([ana]);
      server.exhausted = true;
      clock.advance(const Duration(minutes: 5));
      expect(await ana.sync(), isFalse);
      final until = ana.service.quotaUntil;
      final again = ana.create();
      await again.load();
      expect(again.quotaUntil, until);
      final requests = server.requests;
      expect(await ana.sync(), isFalse);
      expect(server.requests, requests);
    });

    test('crear, invitar y unirse dicen lo mismo, sin gastar ni dejar nada a '
        'medias', () async {
      final code = await together([]);
      server.exhausted = true;
      await beto.use();
      await expectLater(beto.service.join(code: code, nick: 'Beto'),
          fails(GroupError.quota));
      expect(beto.service.hasGroup, isFalse);
      expect(beto.service.quotaUntil, isNotNull);
      final requests = server.requests;
      await expectLater(beto.service.join(code: code, nick: 'Beto'),
          fails(GroupError.quota));
      await expectLater(beto.service.create(name: 'Otro', nick: 'Beto'),
          fails(GroupError.quota));
      expect(server.requests, requests);
      await ana.use();
      await expectLater(ana.service.invite(), fails(GroupError.quota));
      // Al día siguiente, el mismo código sirve.
      server.exhausted = false;
      clock.advance(const Duration(hours: 13));
      await beto.use();
      await beto.service.join(code: code, nick: 'Beto');
      expect(beto.service.hasGroup, isTrue);
    });
  });

  group('compartir lo que veo', () {
    setUp(() async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await beto.movie('b-900', 'The Matrix (1999)', tmdb: 603);
      await ana.watch('a-17', 0.4);
      await beto.watch('b-900', 0.2);
    });

    test('quien crea o se une sin compartir no sube su actividad NUNCA, ni '
        'en la primera escritura', () async {
      // Todo lo que llega al servicio desde el principio.
      await ana.use();
      await ana.service.create(name: 'Casa', nick: 'Ana', share: false);
      final code = (await ana.service.invite()).code;
      await beto.use();
      await beto.service.join(code: code, nick: 'Beto', share: false);
      await settle([ana, beto]);
      await settle([beto, ana]);
      expect(ana.service.membership!.share, isFalse);
      expect(beto.service.membership!.share, isFalse);
      for (final d in [ana, beto]) {
        expect((await d.plain(GroupPart.head))!['member']['share'], isFalse);
        final progress = await d.plain(GroupPart.progress);
        // O no existe, o está vacío.
        expect(progress?['records'] ?? const {}, isEmpty, reason: d.name);
        for (final part in GroupPart.values) {
          expect(jsonEncode(await d.plain(part)).contains('603'), isFalse,
              reason: '${d.name} ${part.name}');
        }
      }
      expect(server.everWritten.where((p) => p == GroupPart.progress), isEmpty);
      expect(ana.service.activityOf(ana.idOf(beto)), isEmpty);
    });

    test('por defecto se comparte, y se puede pausar después', () async {
      await together([beto]);
      await settle([ana, beto]);
      expect(ana.service.activityOf(ana.idOf(beto)), hasLength(1));
    });
  });

  group('lo que sale del aparato', () {
    test('el servicio no puede leer nada: ni nombres, ni títulos, ni apodos',
        () async {
      await ana.movie('a-17', 'ES | Matrix (1999) 4K', tmdb: 603);
      await together([beto]);
      await ana.service.addToList(isShow: true, tmdb: 1399, title: 'Tronos');
      await ana.watch('a-17', 0.4);
      await settle([ana, beto]);
      final stored = StringBuffer();
      for (final g in server.groups.values) {
        stored.write(latin1.decode(g.meta));
      }
      for (final m in server.docs.values) {
        for (final d in m.values) {
          stored.write(latin1.decode(d.blob));
        }
      }
      for (final i in server.invites.values) {
        stored
          ..write(i.invite.id)
          ..write(latin1.decode(i.invite.wrappedKey));
      }
      final all = stored.toString();
      for (final secret in [
        'Casa', 'Ana', 'Beto', 'Matrix', 'Tronos', 'm:603', 'TV de', //
        ana.service.membership!.inviteCode,
      ]) {
        expect(all.contains(secret), isFalse, reason: secret);
      }
    });

    test('dentro del documento no va nada del proveedor', () async {
      await ana.movie('a-17', 'ES | Matrix (1999) 4K', tmdb: 603);
      await ana.series('sa', 'Tronos', tmdb: 1399);
      await together([]);
      await ana.watch('a-17', 0.4, title: 'ES | Matrix (1999) 4K');
      await ana.watch('sa-e1', 0.9, episode: true, title: 'Episodio 1');
      await settle([ana]);
      final plain = jsonEncode([
        for (final part in GroupPart.values) await ana.plain(part),
      ]);
      expect(plain, contains('m:603'));
      expect(plain, contains('e:1399:1:1'));
      for (final leak in [
        'a-17', 'sa-e1', 'lista-de-Ana', 'proveedor-de-Ana', 'usuario-Ana', //
        'clave-Ana', 'http', 'img', 'ES |', '4K',
      ]) {
        expect(plain.contains(leak), isFalse, reason: leak);
      }
    });

    test('el documento de otro puesto en el sitio de un tercero no se lee',
        () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto, caro]);
      final g = ana.service.membership!.groupId;
      final anaId = caro.deviceOf(ana), betoId = caro.deviceOf(beto);
      final betoPerson = caro.idOf(beto);
      // El servicio (o quien lo controle) pone lo de Ana en el sitio de Beto.
      for (final part in [GroupPart.head, GroupPart.progress]) {
        final stolen = server.docs[g]![MemoryGroupServer.keyOf(anaId, part)]!;
        server.docs[g]![MemoryGroupServer.keyOf(betoId, part)] = GroupDoc(
          memberId: betoId,
          part: part,
          blob: stolen.blob,
          at: server.stamp(),
          person: part == GroupPart.head ? betoPerson : '',
        );
      }
      expect(await caro.sync(), isTrue);
      final seen = caro.service.members.firstWhere((m) => m.id == betoPerson);
      expect(seen.state, GroupPeerState.damaged);
      expect(seen.name, 'Beto');
      expect(caro.service.activityOf(betoPerson), isEmpty);
      // Y no estropea a nadie más.
      expect(caro.service.activityOf(caro.idOf(ana)), hasLength(1));
    });

    test('un documento de una versión posterior se ignora sin borrar lo que '
        'ya se sabía', () async {
      await beto.movie('b-900', 'Matrix (1999)', tmdb: 603);
      await together([beto]);
      await beto.watch('b-900', 0.3);
      await settle([beto, ana]);
      for (final part in GroupPart.values) {
        await beto.plant(part, {'v': 99, 'cosas': 'nuevas'});
      }
      expect(await ana.sync(), isTrue);
      final seen = ana.service.members.last;
      expect(seen.state, GroupPeerState.newer);
      expect(seen.name, 'Beto');
      expect(ana.service.activityOf(seen.id), hasLength(1));
    });

    test('campos que esta versión no conoce no molestan', () async {
      await together([beto]);
      await settle([ana, beto]);
      final m = beto.service.membership!;
      await beto.plant(GroupPart.head, {
        'v': 1,
        'nuevo': [1, 2],
        'member': {'name': 'Beto', 'device': 'TV', 'share': true, 'x': 1},
      });
      await beto.plant(GroupPart.progress, {
        'v': 1,
        'otra': {},
        'records': {
          'm:603': {
            'a': 5,
            'd': {'n': 'Matrix', 'p': 1, 'd': 2, 'zz': true}
          },
          'cosa:rara': {
            'a': 5,
            'd': {'n': 'No'}
          },
          'm:1': 'roto',
        },
      });
      expect(await ana.sync(), isTrue);
      expect(ana.service.members.last.state, GroupPeerState.ok);
      expect(ana.service.activityOf(m.person).single.key, 'm:603');
    });

    test('un apodo ajeno desmesurado se recorta al enseñarlo', () async {
      await together([beto]);
      await settle([ana, beto]);
      await beto.plant(GroupPart.head, {
        'v': 1,
        'member': {'name': 'B' * 500, 'device': 'D' * 500, 'share': true},
      });
      expect(await ana.sync(), isTrue);
      expect(ana.service.members.last.name.length, 20);
      expect(ana.service.members.last.devices.single.length, 40);
    });
  });

  test('sin servicio configurado la función no existe', () async {
    final service = GroupService(
      backend: null,
      progress: ana.service.progress,
      deviceName: () async => 'TV',
      store: MemoryGroupStore(),
      secrets: MemoryGroupSecrets(),
    );
    expect(service.isConfigured, isFalse);
    expect(await service.sync(), isFalse);
    await expectLater(service.create(name: 'Casa', nick: 'Ana'),
        fails(GroupError.notConfigured));
  });
}
