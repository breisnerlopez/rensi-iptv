import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_harness.dart';

/// Lo que el usuario emparejó a mano en una ficha («Corregir coincidencia»)
/// manda sobre lo que dice el proveedor: en lo que sube y en lo que encuentra.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late GroupClock clock;
  late MemoryGroupServer server;
  late GroupDevice ana, beto;
  final devices = <GroupDevice>[];

  Future<void> settle() async {
    for (var round = 0; round < 2; round++) {
      for (final d in [ana, beto]) {
        clock.advance(const Duration(seconds: 61));
        expect(await d.sync(), isTrue, reason: d.name);
      }
    }
  }

  List<String> seenBy(GroupDevice who, GroupDevice of) =>
      [for (final a in who.service.activityOf(who.idOf(of))) a.key];

  setUp(() async {
    clock = GroupClock();
    server = MemoryGroupServer(clock: () => clock.now);
    devices.clear();
    ana = GroupDevice('Ana', server, clock);
    beto = GroupDevice('Beto', server, clock);
    devices.addAll([ana, beto]);
    for (final d in devices) {
      await d.setUp();
    }
  });

  Future<void> together() async {
    await ana.use();
    await ana.service.create(name: 'Casa', nick: 'Ana');
    final code = (await ana.service.invite()).code;
    await beto.use();
    await beto.service.join(code: code, nick: 'Beto');
  }

  tearDown(() async {
    for (final d in devices) {
      await d.close();
    }
    await GetIt.instance.reset();
  });

  test('una serie sin identidad emparejada a mano: lo que veo de ella sale '
      'con esa identidad, y el otro puede seguirla', () async {
    await ana.series('a-s1', 'Juego de tronos');
    await beto.series('b-s9', 'Game of Thrones', tmdb: 1399);
    await together();
    await ana.watch('a-s1-e2', 0.5, episode: true);
    await settle();
    // Sin emparejar no hay con qué nombrarla: no sale.
    expect(seenBy(beto, ana), isEmpty);
    await ana.match('a-s1', 1399, isShow: true);
    clock.advance(const Duration(minutes: 5));
    await ana.watch('a-s1-e2', 0.6, episode: true);
    await settle();
    expect(seenBy(beto, ana), ['e:1399:1:2']);
    await beto.use();
    final f = await beto.service.follow(beto.idOf(ana), 'e:1399:1:2');
    expect(f, isNotNull);
    expect(f!.streamId, 'b-s9-e2');
  });

  test('«Seguir donde lo dejó» encuentra en MI catálogo lo que yo emparejé a '
      'mano', () async {
    await ana.series('a-s1', 'Game of Thrones', tmdb: 1399);
    await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
    await beto.series('b-s9', 'Tronos');
    await beto.movie('b-1', 'La matriz');
    await together();
    await ana.watch('a-s1-e3', 0.4, episode: true);
    await ana.watch('a-17', 0.3);
    await settle();
    await beto.use();
    expect(await beto.service.follow(beto.idOf(ana), 'e:1399:1:3'), isNull);
    expect(await beto.service.follow(beto.idOf(ana), 'm:603'), isNull);
    await beto.match('b-s9', 1399, isShow: true);
    await beto.match('b-1', 603);
    final episode = await beto.service.follow(beto.idOf(ana), 'e:1399:1:3');
    expect(episode?.streamId, 'b-s9-e3');
    final movie = await beto.service.follow(beto.idOf(ana), 'm:603');
    expect(movie?.streamId, 'b-1');
    expect(await beto.fractionOf('b-1'), closeTo(0.3, 0.01));
  });

  test('si el proveedor la identifica mal y yo la corrijo, vale lo mío: sube '
      'con la buena y deja de encontrarse por la mala', () async {
    await ana.movie('a-17', 'Matrix Reloaded (2003)', tmdb: 603);
    await beto.movie('b-1', 'Matrix (1999)', tmdb: 603);
    await beto.movie('b-2', 'Matrix Reloaded (2003)', tmdb: 604);
    await together();
    await ana.match('a-17', 604);
    await ana.watch('a-17', 0.5);
    await beto.watch('b-1', 0.2);
    await settle();
    expect(seenBy(beto, ana), ['m:604']);
    // Lo de Beto (la 603 de verdad) ya no se abre en la mal etiquetada.
    await ana.use();
    expect(await ana.service.follow(ana.idOf(beto), 'm:603'), isNull);
  });

  test('«ninguna coincidencia es correcta»: ese título no se comparte',
      () async {
    await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
    await together();
    await ana.match('a-17', 0);
    await ana.watch('a-17', 0.5);
    await settle();
    expect(seenBy(beto, ana), isEmpty);
    expect(server.docs.values.single.values.length, 2,
        reason: 'solo las dos cabeceras');
  });

  test('listas M3U: una película emparejada a mano sube con su identidad y '
      'se encuentra por ella', () async {
    await ana.m3uMovie('a-m1', 'Matrix');
    await beto.m3uMovie('b-m7', 'The Matrix HD');
    await together();
    await ana.match('a-m1', 603);
    await beto.match('b-m7', 603);
    await ana.watch('a-m1', 0.5);
    await settle();
    expect(seenBy(beto, ana), ['m:603']);
    await beto.use();
    final f = await beto.service.follow(beto.idOf(ana), 'm:603');
    expect(f?.streamId, 'b-m7');
    expect(await beto.fractionOf('b-m7'), closeTo(0.5, 0.01));
  });

  test('la lista del grupo sabe que tengo lo que emparejé a mano', () async {
    await beto.movie('b-1', 'La matriz');
    await together();
    await ana.use();
    await ana.service.addToList(isShow: false, tmdb: 603, title: 'Matrix');
    await settle();
    await beto.use();
    expect(await beto.service.openable(), isEmpty);
    await beto.match('b-1', 603);
    expect(await beto.service.openable(), {'movie|603'});
  });
}
