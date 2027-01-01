import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_watch.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_harness.dart';

/// «Ver a la vez»: la cita con su cuenta atrás común, y «Ponerme donde va
/// Ana» a petición.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late GroupClock clock;
  late MemoryGroupServer server;
  late GroupDevice ana, beto, caro;
  late GroupWatch anaWatch, betoWatch, caroWatch;
  final devices = <GroupDevice>[];

  Future<GroupDevice> device(String name,
      {Duration skew = Duration.zero, String? deviceName}) async {
    final d =
        GroupDevice(name, server, clock, skew: skew, deviceName: deviceName);
    devices.add(d);
    await d.setUp();
    return d;
  }

  GroupWatch watchOf(GroupDevice d) => GroupWatch(d.service,
      clock: () => d.now, wait: (time) async => clock.advance(time));

  Future<void> together() async {
    await ana.use();
    await ana.service.create(name: 'Casa', nick: 'Ana');
    final code = (await ana.service.invite()).code;
    for (final d in [beto, caro]) {
      await d.use();
      await d.service.join(code: code, nick: d.name);
    }
  }

  Future<void> settle([List<GroupDevice>? all]) async {
    for (var round = 0; round < 2; round++) {
      for (final d in all ?? [ana, beto, caro]) {
        clock.advance(const Duration(seconds: 61));
        expect(await d.sync(), isTrue, reason: d.name);
      }
    }
  }

  setUp(() async {
    clock = GroupClock();
    server = MemoryGroupServer(clock: () => clock.now);
    devices.clear();
    ana = await device('Ana');
    // El reloj de la TV de Beto va siete minutos adelantado.
    beto = await device('Beto', skew: const Duration(minutes: 7));
    caro = await device('Caro');
    anaWatch = watchOf(ana);
    betoWatch = watchOf(beto);
    caroWatch = watchOf(caro);
  });

  tearDown(() async {
    for (final d in devices) {
      await d.close();
    }
    await GetIt.instance.reset();
  });

  const minute = Duration(minutes: 1);

  group('la cita', () {
    test('llega a todos con la lista, sin lecturas de más, y la cuenta atrás '
        'termina a la vez aunque un reloj vaya mal', () async {
      await together();
      await settle();
      final start = ana.now.add(const Duration(hours: 3));
      await ana.use();
      await ana.service.proposeDate(
          key: 'm:603', title: 'Matrix', year: 1999, at: start);
      expect(ana.service.hasPending, isTrue);
      expect(await ana.sync(push: true), isTrue);
      clock.advance(const Duration(minutes: 15));
      final reads = server.reads;
      expect(await beto.sync(auto: true), isTrue);
      // La consulta de siempre: lo que cambió desde la última, y nada más.
      expect(server.reads - reads, lessThanOrEqualTo(3));
      final date = beto.service.dates.single;
      expect([date.key, date.title, date.year, date.by],
          ['m:603', 'Matrix', 1999, 'Ana']);
      // Para cada uno, en SU reloj, falta lo mismo.
      final left = ana.service.dates.single.at.difference(ana.now);
      expect(date.at.difference(beto.now).inSeconds,
          closeTo(left.inSeconds, 2));
      expect(left.inMinutes, closeTo(164, 2));
    });

    test('cambiar la hora la sustituye; cancelarla la quita para todos',
        () async {
      await together();
      await settle();
      await ana.use();
      final first = ana.now.add(const Duration(hours: 3));
      await ana.service
          .proposeDate(key: 'e:1399:1:3', title: 'Tronos', at: first);
      await settle();
      await beto.use();
      await beto.service.proposeDate(
          key: 'e:1399:1:3',
          title: 'Tronos',
          at: beto.now.add(const Duration(hours: 5)));
      await settle();
      final seen = caro.service.dates.single;
      expect(seen.by, 'Beto');
      expect(seen.at.difference(caro.now).inMinutes, closeTo(5 * 60 - 4, 6));
      await caro.use();
      await caro.service.cancelDate('e:1399:1:3');
      await settle();
      expect(ana.service.dates, isEmpty);
      expect(beto.service.dates, isEmpty);
    });

    test('una cita pasada deja de enseñarse y de viajar', () async {
      await together();
      await ana.use();
      await ana.service.proposeDate(
          key: 'm:603', title: 'Matrix', at: ana.now.add(minute * 30));
      await settle();
      expect(beto.service.dates, hasLength(1));
      clock.advance(const Duration(hours: 5));
      expect(beto.service.dates, hasLength(1), reason: 'aún puede seguir');
      clock.advance(const Duration(hours: 2));
      expect(beto.service.dates, isEmpty);
      await settle();
      expect('${await ana.plain(GroupPart.list)}', isNot(contains('603')));
    });

    test('lo que no es un título con identidad no se propone', () async {
      await together();
      await ana.use();
      await ana.service
          .proposeDate(key: 'http://x', title: 'No', at: ana.now);
      expect(ana.service.dates, isEmpty);
    });
  });

  group('ponerme donde va Ana', () {
    test('digo por dónde voy solo cuando cambia algo; los demás calculan el '
        'resto', () async {
      await together();
      await settle();
      final writes = server.writes, reads = server.reads;
      await ana.use();
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 10, playing: true),
          isTrue);
      // Veinte minutos de reproducción normal, avisando cada segundo.
      for (var s = 0; s < 20 * 60; s += 30) {
        clock.advance(const Duration(seconds: 30));
        expect(
            await anaWatch.report(
                key: 'm:603',
                position: minute * 10 + Duration(seconds: s + 30),
                playing: true),
            isFalse);
      }
      expect(server.writes - writes, 1);
      // Beto lo pide: una consulta.
      await beto.use();
      final before = server.reads;
      final who = await betoWatch.watchers(key: 'm:603');
      expect(server.reads - before, 2);
      expect(who.single.name, 'Ana');
      expect(who.single.memberId, beto.idOf(ana));
      expect(who.single.isPlaying, isTrue);
      expect(who.single.positionAt(beto.now).inSeconds,
          closeTo(30 * 60, 3));
      // Y le sigue el paso sin volver a preguntar.
      clock.advance(minute * 2);
      expect(who.single.positionAt(beto.now).inSeconds,
          closeTo(32 * 60, 3));
      // En total: la comprobación de miembro al decirlo y la consulta.
      expect(server.reads - reads, 3);
    });

    test('pausar, reanudar y saltar se dicen; y no más de una vez cada pocos '
        'segundos', () async {
      await together();
      await settle();
      await ana.use();
      await anaWatch.report(key: 'm:603', position: minute * 10, playing: true);
      clock.advance(minute);
      final writes = server.writes;
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 11, playing: false),
          isTrue);
      await beto.use();
      var ana_ = (await betoWatch.watchers()).single;
      expect(ana_.isPlaying, isFalse);
      clock.advance(minute * 5);
      expect(ana_.positionAt(beto.now), minute * 11);
      // Salta hacia atrás nada más reanudar: lo segundo espera su turno.
      await ana.use();
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 11, playing: true),
          isTrue);
      clock.advance(const Duration(seconds: 2));
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 3, playing: true),
          isFalse);
      expect(anaWatch.hasPending, isTrue);
      clock.advance(const Duration(seconds: 4));
      expect(
          await anaWatch.report(
              key: 'm:603',
              position: minute * 3 + const Duration(seconds: 4),
              playing: true),
          isTrue);
      expect(anaWatch.hasPending, isFalse);
      expect(server.writes - writes, 3);
      await beto.use();
      ana_ = (await betoWatch.watchers()).single;
      expect(ana_.positionAt(beto.now).inSeconds, closeTo(3 * 60 + 4, 2));
    });

    test('a otra velocidad, los demás calculan con esa velocidad', () async {
      await together();
      await settle();
      await ana.use();
      await anaWatch.report(
          key: 'm:603', position: minute * 10, playing: true, rate: 1.5);
      // Diez minutos de reloj son quince de película: no es un salto.
      clock.advance(minute * 10);
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 25, playing: true, rate: 1.5),
          isFalse);
      await beto.use();
      final w = (await betoWatch.watchers()).single;
      expect(w.rate, 1.5);
      expect(w.positionAt(beto.now).inSeconds, closeTo(25 * 60, 3));
      // Volver a velocidad normal se dice.
      await ana.use();
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 25, playing: true),
          isTrue);
    });

    test('por mucho que salte, este aparato no pasa de su tope por hora',
        () async {
      await together();
      await settle();
      await ana.use();
      final writes = server.writes;
      // Un reproductor que salta sin parar durante una hora.
      for (var i = 0; i < 300; i++) {
        clock.advance(const Duration(seconds: 10));
        await anaWatch.report(
            key: 'm:603', position: minute * (i % 90), playing: true);
      }
      expect(server.writes - writes, GroupWatch.maxWritesPerHour);
      expect(anaWatch.hasPending, isTrue);
      // A la hora siguiente vuelve a poder.
      clock.advance(const Duration(hours: 1));
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute * 7, playing: true),
          isTrue);
    });

    test('salir nada más empezar también retira el estado: espera lo que el '
        'servicio pide y lo borra', () async {
      await together();
      await settle();
      await ana.use();
      await anaWatch.report(key: 'm:603', position: minute, playing: true);
      final before = clock.now;
      await anaWatch.stop();
      expect(clock.now.difference(before), server.watchGapOf);
      expect(server.watch.values.single, isEmpty);
    });

    test('al dejar de ver se retira; quien no dijo nada no gasta', () async {
      await together();
      await settle();
      final writes = server.writes;
      await caro.use();
      await caroWatch.stop();
      expect(server.writes, writes);
      await ana.use();
      await anaWatch.report(key: 'm:603', position: minute, playing: true);
      await anaWatch.stop();
      await beto.use();
      expect(await betoWatch.watchers(), isEmpty);
      expect(server.watch.values.single, isEmpty);
    });

    test('quien no comparte lo que ve, o marcó «no compartir este título», '
        'no dice por dónde va', () async {
      await together();
      await settle();
      await ana.use();
      await ana.service.setHidden('m:603', true);
      expect(
          await anaWatch.report(
              key: 'm:603', position: minute, playing: true),
          isFalse);
      await caro.use();
      await caro.service.setShare(false);
      expect(
          await caroWatch.report(
              key: 'm:604', position: minute, playing: true),
          isFalse);
      await beto.use();
      expect(await betoWatch.watchers(), isEmpty);
      expect(server.watch.values.every((m) => m.isEmpty), isTrue);
      // Y si lo oculta a mitad, lo dicho se retira.
      await ana.use();
      await anaWatch.report(key: 'm:604', position: minute, playing: true);
      await ana.service.setHidden('m:604', true);
      clock.advance(minute);
      await anaWatch.report(key: 'm:604', position: minute * 2, playing: true);
      await beto.use();
      expect(await betoWatch.watchers(), isEmpty);
    });

    test('solo el título que pido, una vez por persona, y sin estados viejos',
        () async {
      await together();
      final tv = await device('Ana', deviceName: 'Chromecast');
      await ana.use();
      final code = (await ana.service.inviteDevice()).code;
      await tv.use();
      await tv.service.join(code: code, nick: 'Ana');
      await settle([ana, beto, caro, tv]);
      await ana.use();
      await anaWatch.report(key: 'm:603', position: minute * 5, playing: true);
      clock.advance(minute);
      await tv.use();
      await watchOf(tv)
          .report(key: 'm:603', position: minute * 40, playing: true);
      await caro.use();
      await caroWatch.report(
          key: 'e:1399:1:3', position: minute * 2, playing: true);
      await beto.use();
      final all = await betoWatch.watchers();
      expect([for (final w in all) w.name], ['Ana', 'Caro']);
      // De Ana, lo último: la TV.
      expect(all.first.positionAt(beto.now).inMinutes, 40);
      expect((await betoWatch.watchers(key: 'e:1399:1:3')).single.name, 'Caro');
      // Ana, en su móvil, ve por dónde va ella misma en la TV.
      await ana.use();
      final mine = (await anaWatch.watchers(key: 'm:603')).single;
      expect(mine.isMe, isTrue);
      // Alguien que se fue sin avisar: a las horas ya no cuenta.
      clock.advance(const Duration(hours: 7));
      await beto.use();
      expect(await betoWatch.watchers(), isEmpty);
    });

    test('lo que no se entiende o viene de quien no conozco se ignora',
        () async {
      await together();
      await settle();
      final g = ana.service.membership!.groupId;
      await ana.use();
      await anaWatch.report(key: 'm:603', position: minute, playing: true);
      final good = server.watch[g]![ana.deviceOf(ana)]!;
      // El estado de Ana copiado al sitio de Caro, basura, y un desconocido.
      server.watch[g]![caro.deviceOf(caro)] = GroupDoc(
          memberId: caro.deviceOf(caro),
          part: GroupPart.head,
          blob: good.blob,
          at: server.stamp());
      server.watch[g]!['nadie'] = GroupDoc(
          memberId: 'nadie',
          part: GroupPart.head,
          blob: good.blob,
          at: server.stamp());
      await beto.use();
      expect([for (final w in await betoWatch.watchers()) w.name], ['Ana']);
    });

    test('una sesión entera cabe en unas veinte lecturas', () async {
      await together();
      await settle();
      final reads = server.reads;
      await ana.use();
      await anaWatch.report(key: 'm:603', position: Duration.zero, playing: true);
      await caro.use();
      await caroWatch.report(
          key: 'm:603', position: Duration.zero, playing: true);
      // Beto se engancha al empezar y se recoloca cinco veces en dos horas.
      await beto.use();
      for (var i = 0; i < 6; i++) {
        expect(await betoWatch.watchers(key: 'm:603'), hasLength(2));
        clock.advance(minute * 20);
      }
      expect(server.reads - reads, lessThanOrEqualTo(20));
    });

    test('con la cuota agotada no sale ninguna petición', () async {
      await together();
      await settle();
      server.exhausted = true;
      expect(await beto.sync(), isFalse);
      final requests = server.requests;
      await beto.use();
      await expectLater(betoWatch.watchers(), throwsA(isA<GroupException>()));
      await expectLater(
          betoWatch.report(key: 'm:603', position: minute, playing: true),
          throwsA(isA<GroupException>()));
      expect(server.requests, requests);
    });

    test('al salir un aparato del grupo no queda su estado', () async {
      await together();
      await settle();
      await beto.use();
      await betoWatch.report(key: 'm:603', position: minute, playing: true);
      await beto.service.leave();
      expect(server.watch.values.single, isEmpty);
    });
  });
}
