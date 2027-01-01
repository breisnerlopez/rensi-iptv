import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_person.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/groups/group_watch.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_crypto_test.dart' show fastCrypto;
import 'group_harness.dart';

/// Cifra un JSON ya escrito, tal cual (sin pasar por `jsonEncode`): lo que
/// haría un cliente modificado.
Future<Uint8List> sealRaw(String json, Uint8List key, String context) =>
    fastCrypto().sealBytes(utf8.encode(json), key, context);

Matcher fails(GroupError error) =>
    throwsA(isA<GroupException>().having((e) => e.error, 'error', error));

/// Lo que puede hacer un miembro con un cliente modificado, y lo que pasa
/// cuando la red o el reloj fallan a mitad de algo.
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
      }
    }
  }

  List<String> titles(GroupDevice d) =>
      [for (final i in d.service.list) i.title]..sort();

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

  const forever = 9223372036854775807;
  int shared() => clock.now.millisecondsSinceEpoch;
  Map<String, dynamic> item(String title, int at) => {
        'a': at,
        'd': {'n': title, 'by': 'Beto'},
      };

  group('un miembro con un cliente modificado', () {
    test('fechas imposibles: ni un título imborrable ni un borrado que impida '
        'volver a añadirlo', () async {
      await together([beto, caro]);
      await ana.use();
      await ana.service
          .addToList(isShow: false, tmdb: 604, title: 'Matrix Reloaded');
      await settle([ana, beto, caro]);
      await beto.plant(GroupPart.list, {
        'v': 1,
        'records': {
          // Imborrable: su fecha gana siempre…
          'movie|603': item('Matrix', forever),
          // …y un borrado del fin de los tiempos sobre lo que puso Ana.
          'movie|604': {'x': forever},
          // Del futuro, pero poco: tampoco.
          'movie|605': item('Revolutions', shared() + 3 * 24 * 3600 * 1000),
          // Normal.
          'movie|606': item('Dune', shared()),
        },
        'marks': {
          'movie|606': {'a': forever, 'd': {'m': 's'}},
        },
        'dates': {
          'm:603': {
            'a': forever,
            'd': {'n': 'Matrix', 't': shared() + 3600000, 'by': 'Beto'},
          },
        },
      });
      await settle([ana, caro]);
      expect(titles(ana), ['Dune', 'Matrix Reloaded']);
      expect(ana.service.dates, isEmpty);
      expect(ana.service.list.firstWhere((i) => i.title == 'Dune').seenBy,
          isEmpty);
      // Todo lo de la lista se sigue pudiendo quitar y volver a poner.
      await ana.use();
      for (final i in ana.service.list.toList()) {
        await ana.service.removeFromList(i.key);
      }
      await settle([ana, caro]);
      expect(titles(caro), isEmpty);
      await ana.use();
      await ana.service
          .addToList(isShow: false, tmdb: 604, title: 'Matrix Reloaded');
      await settle([ana, caro]);
      expect(titles(caro), ['Matrix Reloaded']);
    });

    test('el límite exacto: un día por delante de la hora del servicio '
        'vale; un milisegundo más, no (en cualquiera de las tres fechas)',
        () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      final g = ana.service.membership!.groupId;
      final key =
          MemoryGroupServer.keyOf(beto.deviceOf(beto), GroupPart.list);
      // La hora que el servicio pondrá al documento: la siguiente a la última.
      await beto.plant(GroupPart.list, {'v': 1, 'records': {}, 'marks': {}});
      final written = server.docs[g]![key]!.at + 1;
      const day = 24 * 3600 * 1000;
      Map<String, dynamic> alive(String title, int at, {int rev = 0}) => {
            'a': at,
            'd': {'n': title, 'by': 'Beto'},
            if (rev > 0) 'r': rev,
          };
      await beto.plant(GroupPart.list, {
        'v': 1,
        'records': {
          'movie|1': alive('Justo', written + day),
          'movie|2': alive('Pasada', written + day + 1),
          'movie|3': alive('Reaparecida justo', written, rev: written + day),
          'movie|4':
              alive('Reaparecida pasada', written, rev: written + day + 1),
          'movie|5': {'x': written + day},
          'movie|6': {'x': written + day + 1},
        },
        'marks': <String, dynamic>{},
      });
      expect(server.docs[g]![key]!.at, written);
      await settle([ana]);
      expect(titles(ana), ['Justo', 'Reaparecida justo']);
      final kept = (await ana.store.read()).peers[beto.deviceOf(beto)]!.list;
      expect(kept.keys.toSet(), {'movie|1', 'movie|3', 'movie|5'});
    });

    test('nada de lo que sube otro llega a la fusión sin pasar el filtro: '
        'avances, lista, marcas y citas', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      Map<String, dynamic> bad(Map<String, dynamic> data) => {
            'a': forever,
            'd': data,
            'x': forever - 1,
            'r': forever,
          };
      await beto.plant(GroupPart.progress, {
        'v': 1,
        'records': {
          'm:603': bad({'n': 'Matrix', 'p': 1, 'd': 2}),
        },
      });
      await beto.plant(GroupPart.list, {
        'v': 1,
        'records': {
          'movie|603': bad({'n': 'Matrix', 'by': 'Beto'}),
        },
        'marks': {
          'movie|603': bad({'m': 's'}),
        },
        'dates': {
          'm:603': bad({'n': 'Matrix', 't': shared() + 3600000, 'by': 'Beto'}),
        },
      });
      await settle([ana, caro]);
      final limit = shared() + 2 * 24 * 3600 * 1000;
      bool clean(Map<String, dynamic> records) => records.values.every((r) =>
          r.at <= limit && r.del <= limit && r.rev <= limit);
      for (final d in [ana, caro]) {
        final memory = await d.store.read();
        expect(clean(memory.list), isTrue, reason: d.name);
        expect(clean(memory.dates), isTrue, reason: d.name);
        for (final p in memory.peers.values) {
          for (final family in [p.progress, p.list, p.marks, p.dates]) {
            expect(clean(family), isTrue, reason: '${d.name}: ${p.id}');
          }
        }
        expect(d.service.activityOf(d.idOf(beto)), isEmpty);
        expect(d.service.list, isEmpty);
        expect(d.service.dates, isEmpty);
        // Ni lo que este aparato vuelve a subir lo lleva.
        expect('${await d.plain(GroupPart.list)}', isNot(contains('$forever')));
      }
    });

    test('en el código, lo ajeno solo se descifra y se interpreta en un '
        'sitio: el que filtra', () {
      final source =
          File('lib/services/groups/group_service.dart').readAsStringSync();
      expect('decodeRecords('.allMatches(source), hasLength(1));
      expect('SyncRecord.tryParse'.allMatches(source), isEmpty);
      final at = source.indexOf('decodeRecords(');
      final filter = source.substring(at, at + 200);
      expect(filter, contains('_sane(kind, e.key, e.value, written)'));
      // Y lo que se abre de otros (`crypto.open` con su contexto) es el
      // nombre del grupo, su documento en `_read`, y el canal de ver a la vez.
      expect('crypto.open('.allMatches(source), hasLength(3));
    });

    test('contenido anidado miles de niveles, en cada parte y en «ver a la '
        'vez»: ese documento se descarta y los demás siguen sincronizando; '
        'y a su autor se le puede quitar', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto, caro]);
      // 200 000 niveles en unos cientos de bytes comprimidos. Escrito a
      // mano: codificarlo con jsonEncode agotaría la pila aquí mismo.
      final nested = '${'{"d":' * 200000}1${'}' * 200000}';
      final g = ana.service.membership!.groupId;
      final b = beto.deviceOf(beto);
      final key = beto.service.membership!.key;
      Future<void> put(GroupPart part, String json) async {
        final context =
            part == GroupPart.head ? '$g|$b' : '$g|$b|${part.name}';
        server.docs[g]![MemoryGroupServer.keyOf(b, part)] = GroupDoc(
          memberId: b,
          part: part,
          blob: await sealRaw(json, key, context),
          at: server.stamp(),
          person: part == GroupPart.head ? beto.idOf(beto) : '',
        );
      }

      await put(GroupPart.progress,
          '{"v":1,"records":{"m:603":{"a":1,"d":$nested}}}');
      await put(GroupPart.list,
          '{"v":1,"records":{"movie|603":{"a":1,"d":$nested}},'
          '"marks":{"movie|603":{"a":1,"d":$nested}},'
          '"dates":{"m:603":{"a":1,"d":$nested}}}');
      await put(GroupPart.head,
          '{"v":1,"member":{"name":$nested,"device":$nested},"box":$nested}');
      server.watch[g] = {
        b: GroupDoc(
            memberId: b,
            part: GroupPart.head,
            blob: await sealRaw(
                '{"v":1,"k":"m:603","p":$nested,"t":$nested,"s":1}',
                key,
                '$g|$b|watch'),
            at: server.stamp()),
      };
      for (final d in [ana, caro]) {
        clock.advance(const Duration(minutes: 5));
        expect(await d.sync(full: true), isTrue, reason: d.name);
        expect(d.service.list, isEmpty);
        expect(d.service.dates, isEmpty);
        expect(d.service.activityOf(d.idOf(beto)), isEmpty);
        expect([for (final m in d.service.members) m.id],
            contains(beto.idOf(beto)));
        await d.use();
        expect(await GroupWatch(d.service, clock: () => d.now).watchers(),
            isEmpty);
        // Y no se repite: la siguiente consulta no lo vuelve a traer.
        clock.advance(const Duration(minutes: 20));
        final reads = server.reads;
        expect(await d.sync(auto: true), isTrue, reason: d.name);
        expect(server.reads - reads, 2, reason: d.name);
      }
      expect(caro.service.activityOf(caro.idOf(ana)).single.key, 'm:603');
      // Quien lleva el grupo le quita sin tener que leer nada suyo.
      await ana.use();
      await ana.service.expel(beto.idOf(beto));
      expect(server.membersOf(g), hasLength(2));
      await settle([ana, caro]);
      expect(caro.service.membership!.epoch, 1);
    });

    test('valores extremos en cada campo de cada tipo de registro: ninguno '
        'pasa, y lo que pasa se puede enseñar sin que nada falle', () async {
      const written = 1800000000000; // hora del servicio del documento
      const day = 24 * 3600 * 1000;
      final extremes = <Object?>[
        forever,
        -forever - 1,
        -1,
        9007199254740993,
        written * 1000,
        1e300,
        double.nan,
        double.infinity,
        'x' * 5000,
        true,
        [1, 2, 3],
        {'d': {'d': 1}},
        <String, dynamic>{},
      ];
      final good = <String, ({String key, Map<String, dynamic> data})>{
        'progress': (
          key: 'm:603',
          data: {'n': 'Matrix', 'y': 1999, 'p': 1000, 'd': 2000, 'w': 1},
        ),
        'list': (
          key: 'movie|603',
          data: {'n': 'Matrix', 'y': 1999, 'i': '/p.jpg', 'by': 'Beto'},
        ),
        'mark': (key: 'movie|603', data: {'m': 's'}),
        'date': (
          key: 'm:603',
          data: {'n': 'Matrix', 'y': 1999, 't': written + day, 'by': 'Beto'},
        ),
      };
      for (final MapEntry(key: kind, value: g) in good.entries) {
        SyncRecord record(Map<String, dynamic> data,
                {int at = written, int del = 0, int rev = 0}) =>
            SyncRecord(at: at, data: data, del: del, rev: rev);
        bool ok(SyncRecord r, [String? key]) =>
            GroupService.saneRecord(kind, key ?? g.key, r, written);
        expect(ok(record(g.data)), isTrue, reason: kind);
        // Cada campo, con cada valor imposible.
        for (final field in g.data.keys) {
          for (final bad in extremes) {
            // En un texto, otro texto corto sería válido: aquí no hay.
            expect(ok(record({...g.data, field: bad})), isFalse,
                reason: '$kind.$field = ${'$bad'.length > 40 ? bad.runtimeType : bad}');
          }
        }
        // Un campo que esta versión no conoce vale si es simple; si no, no.
        expect(ok(record({...g.data, 'zz': 1})), isTrue, reason: kind);
        for (final bad in <Object?>[
          forever,
          -forever - 1,
          1e300,
          double.nan,
          'x' * 5000,
          [1, 2, 3],
          {'d': {'d': 1}},
          <String, dynamic>{},
        ]) {
          expect(ok(record({...g.data, 'zz': bad})), isFalse,
              reason: '$kind.zz = ${bad.runtimeType}');
        }
        expect(ok(record({...g.data, 'z' * 40: 1})), isFalse, reason: kind);
        expect(
            ok(record({
              ...g.data,
              for (var i = 0; i < 20; i++) 'z$i': 1,
            })),
            isFalse,
            reason: kind);
        for (final time in [forever, written + day + 1, -1]) {
          expect(ok(record(g.data, at: time)), isFalse, reason: '$kind a');
          expect(ok(record(g.data, del: time)), isFalse, reason: '$kind x');
          expect(ok(record(g.data, rev: time)), isFalse, reason: '$kind r');
        }
        expect(ok(record(g.data), 'k' * 300), isFalse);
        expect(ok(record(g.data), 'otra cosa'), isFalse);
      }
      // La hora de una cita: ni antes ni después de lo que puede ser.
      Map<String, dynamic> date(int t) =>
          {'n': 'Matrix', 't': t, 'by': 'Beto'};
      for (final t in [0, -forever, forever, written + 366 * day]) {
        expect(
            GroupService.saneRecord(
                'date', 'm:603', SyncRecord(at: written, data: date(t)), written),
            isFalse,
            reason: 't = $t');
      }
      // Y «ver a la vez», campo a campo.
      final state = {'v': 1, 'k': 'm:603', 'p': 1000, 't': written, 's': 1};
      expect(GroupWatch.debugAccepts(state, written), isTrue);
      for (final field in ['k', 'p', 't', 's', 'r', 'v']) {
        for (final bad in extremes) {
          expect(GroupWatch.debugAccepts({...state, field: bad}, written),
              isFalse,
              reason: 'watch.$field = ${'$bad'.length > 40 ? bad.runtimeType : bad}');
        }
      }
      // En pausa desde hace siglos: tampoco.
      expect(
          GroupWatch.debugAccepts({...state, 's': 0, 't': -forever}, written),
          isFalse);
      expect(GroupWatch.debugAccepts({...state, 's': 0, 't': 0}, written),
          isFalse);
    });

    test('una cita con una hora imposible no rompe la pantalla ni vuelve a '
        'subir desde los aparatos honrados', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      for (final t in [forever, -forever, 0]) {
        await beto.plant(GroupPart.list, {
          'v': 1,
          'records': <String, dynamic>{},
          'marks': <String, dynamic>{},
          'dates': {
            'm:603': {
              'a': shared(),
              'd': {'n': 'Matrix', 't': t, 'by': 'Beto'},
            },
          },
        });
        await settle([ana, caro]);
        for (final d in [ana, caro]) {
          expect(d.service.dates, isEmpty, reason: '${d.name} t=$t');
          expect('${await d.plain(GroupPart.list)}', isNot(contains('Matrix')));
          expect((await d.store.read()).dates, isEmpty);
        }
      }
    });

    test('quien entra con el identificador de una invitación (sin conocer el '
        'código) no recibe la clave', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      final g = ana.service.membership!.groupId;
      // El identificador lo ve cualquier miembro en las cabeceras.
      final invite = server.invites.values.single.invite;
      final puppet = MemoryGroupBackend(server);
      final person = GroupPerson(Uint8List.fromList(List.filled(32, 7)));
      await puppet.join(invite, Uint8List.fromList(List.filled(64, 1)),
          GroupSeat(person: person.id, lock: person.lock(0)));
      expect(server.membersOf(g), hasLength(4));
      // Hay cambio de clave: se reparte a los de verdad, no al títere.
      await ana.use();
      await ana.service.expel(ana.idOf(caro));
      await settle([ana, beto]);
      final keys = server
          .docs[g]![MemoryGroupServer.keyOf(ana.deviceOf(ana), GroupPart.keys)]!;
      final given = (jsonDecode(utf8.decode(keys.blob))['w'] as Map).keys;
      expect(given, [beto.deviceOf(beto)]);
      expect(beto.service.membership!.epoch, 1);
      // Y quien lleva el grupo lo ve y lo quita.
      await ana.use();
      final ghost = ana.service.members.firstWhere((m) => m.id == person.id);
      await ana.service.expel(ghost.id);
      expect(server.membersOf(g), hasLength(2));
    });

    test('quien lleva el grupo reparte una clave con un número desmesurado '
        'y lo traspasa: nadie la toma, y quien lo recibe puede cambiarla',
        () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      final g = ana.service.membership!.groupId;
      final a = ana.deviceOf(ana);
      Future<void> deal(int epoch) async {
        server.docs[g]![MemoryGroupServer.keyOf(a, GroupPart.keys)] = GroupDoc(
          memberId: a,
          part: GroupPart.keys,
          blob: Uint8List.fromList(utf8.encode(jsonEncode({
            'v': 1,
            'e': epoch,
            'w': {
              for (final d in [beto, caro])
                d.deviceOf(d): base64Encode(await fastCrypto(7).box(
                    Uint8List(32),
                    await fastCrypto().boxPublic(d.service.membership!.box),
                    'clave|$g|${d.deviceOf(d)}|$epoch')),
            },
          }))),
          at: server.stamp(),
        );
      }

      for (final epoch in [
        forever,
        GroupService.maxKeyJump + 1,
        0,
        -1,
      ]) {
        await deal(epoch);
        await settle([beto, caro]);
        expect(beto.service.membership!.epoch, 0, reason: '$epoch');
        expect(caro.service.membership!.epoch, 0, reason: '$epoch');
      }
      // Ana lo traspasa a Beto; Beto quita a Ana y cambia la clave de verdad.
      await ana.use();
      await ana.service.transferOwnership(ana.idOf(beto));
      await settle([beto, caro]);
      await beto.use();
      await beto.service.expel(beto.idOf(ana));
      await settle([beto, caro]);
      expect(beto.service.membership!.epoch, 1);
      expect(caro.service.membership!.epoch, 1);
      expect(server.membersOf(g), hasLength(2));
    });

    test('miles de registros y contenidos enormes no desplazan lo de los '
        'demás ni engordan lo que se guarda', () async {
      await together([beto, caro]);
      await ana.use();
      await ana.service.addToList(isShow: false, tmdb: 1, title: 'La de Ana');
      await settle([ana, beto, caro]);
      await beto.plant(GroupPart.list, {
        'v': 1,
        'records': {
          for (var i = 1000; i < 6000; i++) 'movie|$i': item('Relleno', shared()),
          'movie|7': item('x' * 5000, shared()),
          'movie|${'9' * 300}': item('Clave sin fin', shared()),
        },
        'marks': <String, dynamic>{},
      });
      await settle([ana, caro]);
      expect(ana.service.list.length, lessThanOrEqualTo(GroupService.maxList + 1));
      expect(titles(ana), contains('La de Ana'));
      expect(titles(ana), isNot(contains('Clave sin fin')));
      expect(ana.service.list.every((i) => i.title.length < 200), isTrue);
      // Y así llega a Caro: lo de Ana no se perdió por el camino.
      expect(titles(caro), contains('La de Ana'));
      expect((await ana.store.read()).list.length,
          lessThanOrEqualTo(GroupService.maxList * 4));
    });

    test('un documento que se infla hasta cientos de megas se descarta sin '
        'tumbar la app ni repetirse en cada consulta', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await ana.watch('a-17', 0.4);
      await settle([ana, beto, caro]);
      // 12 MB de ceros ocupan unos pocos kB comprimidos.
      await beto.plant(GroupPart.progress,
          {'v': 1, 'records': <String, dynamic>{}, 'pad': '0' * 12000000});
      final doc = server.docs.values.single[MemoryGroupServer.keyOf(
          beto.deviceOf(beto), GroupPart.progress)]!;
      expect(doc.blob.length, lessThan(100000));
      clock.advance(const Duration(minutes: 5));
      expect(await caro.sync(), isTrue);
      expect([for (final m in caro.service.members) m.name],
          ['Caro', 'Ana', 'Beto']);
      expect(caro.service.activityOf(caro.idOf(ana)).single.key, 'm:603');
      // Ya está leído: la siguiente consulta no lo vuelve a traer.
      clock.advance(const Duration(minutes: 20));
      final reads = server.reads;
      expect(await caro.sync(auto: true), isTrue);
      expect(server.reads - reads, 2);
    });
  });

  group('a medias', () {
    test('quitar a alguien y que se vaya la red: ni se queda dentro ni '
        'recibe la clave nueva; se termina solo al volver', () async {
      await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
      await together([beto, caro]);
      await beto.use();
      final code = (await beto.service.inviteDevice()).code;
      final tv = await device('Beto', deviceName: 'Chromecast');
      await tv.use();
      await tv.service.join(code: code, nick: 'Beto');
      await settle([ana, beto, caro, tv]);
      await ana.use();
      final betoId = ana.idOf(beto);
      // Sale un aparato de Beto y se corta.
      server.removesBeforeCut = 1;
      await expectLater(
          ana.service.expel(betoId), fails(GroupError.offline));
      server.removesBeforeCut = null;
      final g = ana.service.membership!.groupId;
      expect(server.devicesOf(g, betoId), hasLength(1));
      // La invitación ya no vale: no hay por dónde volver mientras tanto.
      expect(ana.service.liveInvite, isNull);
      expect(server.invites, isEmpty);
      // La clave ya cambió, y al que sigue dentro no se le da.
      await ana.watch('a-17', 0.4);
      clock.advance(const Duration(seconds: 61));
      server.removesBeforeCut = 0;
      expect(await ana.sync(), isFalse, reason: 'sigue sin poder quitarlo');
      expect(ana.service.membership!.epoch, 1);
      for (final d in [beto, tv]) {
        clock.advance(const Duration(seconds: 61));
        await d.sync(full: true);
        expect(d.service.membership?.epoch ?? 0, 0, reason: d.deviceName);
        if (d.service.hasGroup) {
          expect(d.service.activityOf(d.idOf(ana)), isEmpty,
              reason: 'lo nuevo de Ana va con la clave que no tiene');
        }
      }
      // Vuelve la red: se termina sin que nadie lo pida.
      server.removesBeforeCut = null;
      clock.advance(const Duration(seconds: 61));
      expect(await ana.sync(), isTrue);
      expect(server.devicesOf(g, betoId), isEmpty);
      expect((await ana.store.read()).expelling, isEmpty);
      for (final d in [beto, tv]) {
        await d.sync();
        expect(d.service.hasGroup, isFalse, reason: d.deviceName);
      }
      // Caro sí recibe la clave y sigue leyendo.
      await settle([ana, caro]);
      expect(caro.service.membership!.epoch, 1);
      expect(caro.service.activityOf(caro.idOf(ana)).single.key, 'm:603');
    });

    test('quien metió otro aparato suyo justo antes de que le quitaran '
        'tampoco se queda dentro con él', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      // Ana aún no ha visto la TV de Beto.
      await beto.use();
      final code = (await beto.service.inviteDevice()).code;
      final tv = await device('Beto', deviceName: 'Chromecast');
      await tv.use();
      await tv.service.join(code: code, nick: 'Beto');
      await ana.use();
      await ana.service.expel(ana.idOf(beto));
      final g = ana.service.membership!.groupId;
      expect(server.devicesOf(g, ana.idOf(beto)), isEmpty);
      expect(server.membersOf(g), hasLength(2));
    });

    test('tras cambiar la clave, quien entra después sigue viendo el nombre '
        'del grupo', () async {
      await together([beto, caro]);
      await settle([ana, beto, caro]);
      await ana.use();
      await ana.service.expel(ana.idOf(caro));
      await settle([ana, beto]);
      await ana.use();
      final code = (await ana.service.invite()).code;
      final dani = await device('Dani');
      await dani.use();
      await dani.service.join(code: code, nick: 'Dani');
      expect(dani.service.membership!.name, 'Casa');
      expect(beto.service.membership!.name, 'Casa');
      // Y no se vuelve a subir en cada pasada.
      final writes = server.writes;
      await settle([ana]);
      await settle([ana]);
      expect(server.writes - writes, lessThanOrEqualTo(3));
    });
  });

  group('el reloj del aparato', () {
    test('si va hacia atrás, lo pendiente sube igual', () async {
      await together([beto]);
      await settle([ana, beto]);
      await ana.use();
      await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
      await settle([ana, beto]);
      // Alguien le cambia la fecha a la TV: dos días atrás.
      ana.skew = const Duration(days: -2);
      await ana.use();
      await ana.service.addToList(isShow: false, tmdb: 604, title: 'Reloaded');
      clock.advance(const Duration(minutes: 2));
      expect(await ana.sync(push: true), isTrue);
      expect(ana.service.hasPending, isFalse);
      await settle([beto]);
      expect(titles(beto), ['Matrix', 'Reloaded']);
      // Y sigue comprobando quién está, sin esperar dos días.
      clock.advance(const Duration(hours: 7));
      final requests = server.requests;
      expect(await ana.sync(auto: true), isTrue);
      expect(server.requests - requests, greaterThanOrEqualTo(2));
    });

    test('una espera de cuota que quedó en el futuro lejano (el reloj iba '
        'adelantado) no bloquea para siempre', () async {
      await together([beto]);
      await settle([ana, beto]);
      ana.skew = const Duration(days: 30);
      server.exhausted = true;
      expect(await ana.sync(), isFalse);
      expect(ana.service.quotaUntil, isNotNull);
      server.exhausted = false;
      ana.skew = Duration.zero;
      expect(ana.service.quotaUntil, isNull);
      clock.advance(const Duration(minutes: 2));
      expect(await ana.sync(), isTrue);
    });
  });

  test('lo escrito en los mismos segundos que una consulta no se da por '
      'leído: si otra escritura de entonces asoma después, llega', () async {
    await together([beto, caro]);
    await settle([ana, beto, caro]);
    await beto.use();
    await beto.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
    clock.advance(const Duration(seconds: 61));
    expect(await beto.sync(push: true), isTrue);
    // Ana consulta dos segundos después y ve lo de Beto.
    clock.advance(const Duration(seconds: 2));
    expect(await ana.sync(), isTrue);
    expect(titles(ana), ['Matrix']);
    // Una escritura de Caro, con hora anterior a la de Beto, aparece ahora.
    final g = ana.service.membership!.groupId;
    final betos = server.docs[g]![
        MemoryGroupServer.keyOf(beto.deviceOf(beto), GroupPart.list)]!;
    await caro.plant(GroupPart.list, {
      'v': 1,
      'records': {'movie|604': item('Reloaded', shared() - 5000)},
      'marks': <String, dynamic>{},
    });
    final key = MemoryGroupServer.keyOf(caro.deviceOf(caro), GroupPart.list);
    final late = server.docs[g]![key]!;
    server.docs[g]![key] = GroupDoc(
        memberId: late.memberId,
        part: late.part,
        blob: late.blob,
        at: betos.at - 1);
    clock.advance(const Duration(minutes: 5));
    expect(await ana.sync(), isTrue);
    expect(titles(ana), ['Matrix', 'Reloaded']);
  });
}
