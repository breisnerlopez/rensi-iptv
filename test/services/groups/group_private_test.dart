import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_private.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import 'group_harness.dart';

/// Incógnito activado A MITAD de un título: el reproductor deja de guardar,
/// pero la fila de historial de antes sigue ahí. Desde ese momento ese título
/// no se comparte, y lo que ya se había subido de él se retira.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late GroupClock clock;
  late MemoryGroupServer server;
  late GroupDevice ana, beto;
  final devices = <GroupDevice>[];
  late GroupPrivateWatch watch;
  var playing = false;
  var marked = 0;

  Future<GroupDevice> device(String name) async {
    final d = GroupDevice(name, server, clock);
    devices.add(d);
    await d.setUp();
    return d;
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

  List<String> seenByBeto() =>
      [for (final a in beto.service.activityOf(beto.idOf(ana))) a.key];

  /// El reproductor de Ana abre [streamId].
  Future<void> open(String streamId, String title) async {
    await ana.use();
    playing = true;
    EventBus().emit(
        'player_content_item', ContentItem(streamId, title, '', ContentType.vod));
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> incognito(bool on) async {
    PlayerState.incognito.value = on;
    await watch.settled;
  }

  /// Cierra el reproductor: él mismo quita el incógnito al cerrarse.
  Future<void> close() async {
    playing = false;
    PlayerState.incognito.value = false;
    await watch.settled;
  }

  setUp(() async {
    clock = GroupClock();
    server = MemoryGroupServer(clock: () => clock.now);
    devices.clear();
    playing = false;
    marked = 0;
    PlayerState.incognito.value = false;
    ana = await device('Ana');
    beto = await device('Beto');
    await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
    await ana.movie('a-18', 'Dune (2021)', tmdb: 438631);
    await ana.use();
    await ana.service.create(name: 'Casa', nick: 'Ana');
    final code = (await ana.service.invite()).code;
    await beto.use();
    await beto.service.join(code: code, nick: 'Beto');
    await ana.use();
    watch = GroupPrivateWatch(
      playlist: () => ana.playlist,
      isPlaying: () => playing,
      now: () => ana.now,
      onMarked: () => marked++,
      tick: const Duration(milliseconds: 20),
    )..start();
  });

  tearDown(() async {
    watch.stop();
    PlayerState.incognito.value = false;
    for (final d in devices) {
      await d.close();
    }
    await GetIt.instance.reset();
  });

  test('lo ya subido de ese título se retira, y lo demás sigue', () async {
    await ana.watch('a-17', 0.4);
    await ana.watch('a-18', 0.3);
    await settle([ana, beto]);
    expect(seenByBeto(), unorderedEquals(['m:603', 'm:438631']));

    // Sigue viendo Matrix y, a mitad, pasa a incógnito.
    await open('a-17', 'Matrix (1999)');
    clock.advance(const Duration(minutes: 10));
    await ana.watch('a-17', 0.5);
    await incognito(true);
    expect(watch.isPrivate, isTrue);
    expect(marked, greaterThan(0), reason: 'hay que subir la retirada');
    await close();

    await settle([ana, beto]);
    expect(seenByBeto(), ['m:438631']);
    expect('${await ana.plain(GroupPart.progress)}', isNot(contains('603')));
    // En mi historial no cambia nada: sigo pudiendo continuar donde iba.
    expect(await ana.fractionOf('a-17'), closeTo(0.5, 0.01));
  });

  test('si nunca se había subido, no llega a salir del aparato', () async {
    await open('a-17', 'Matrix (1999)');
    await ana.watch('a-17', 0.2);
    await incognito(true);
    await close();
    await settle([ana, beto]);
    expect(seenByBeto(), isEmpty);
    expect('${await ana.plain(GroupPart.progress)}', isNot(contains('603')));
  });

  test('quitar el incógnito antes de cerrar no lo vuelve a compartir: el '
      'título entero de esa sesión queda fuera', () async {
    await open('a-17', 'Matrix (1999)');
    await ana.watch('a-17', 0.2);
    await incognito(true);
    await incognito(false);
    expect(watch.isPrivate, isTrue);
    // El reproductor vuelve a guardar, y avisa.
    clock.advance(const Duration(minutes: 20));
    await ana.watch('a-17', 0.6);
    EventBus().emit('history_changed', null);
    await Future<void>.delayed(Duration.zero);
    await watch.settled;
    // Y guarda una última vez al cerrarse.
    clock.advance(const Duration(minutes: 1));
    await ana.watch('a-17', 0.62);
    await close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await watch.settled;
    expect(watch.isPrivate, isFalse, reason: 'la sesión terminó');
    await settle([ana, beto]);
    expect(seenByBeto(), isEmpty);
  });

  test('otro día, a la vista, se comparte como cualquier otro, y la marca '
      'se olvida', () async {
    await open('a-17', 'Matrix (1999)');
    await ana.watch('a-17', 0.2);
    await incognito(true);
    await close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await watch.settled;
    await settle([ana, beto]);
    expect(seenByBeto(), isEmpty);
    await ana.use();
    expect(await GroupPrivateSessions.read(), isNotEmpty);

    clock.advance(const Duration(days: 1));
    await open('a-17', 'Matrix (1999)');
    await ana.watch('a-17', 0.7);
    await close();
    await settle([ana, beto]);
    expect(seenByBeto(), ['m:603']);
    await ana.use();
    expect(await GroupPrivateSessions.read(), isEmpty);
  });

  test('pasar al siguiente título cierra la sesión privada: el siguiente '
      'se comparte', () async {
    await open('a-17', 'Matrix (1999)');
    await ana.watch('a-17', 0.2);
    await incognito(true);
    await incognito(false);
    await open('a-18', 'Dune (2021)');
    await watch.settled;
    expect(watch.isPrivate, isFalse);
    clock.advance(const Duration(minutes: 5));
    await ana.watch('a-18', 0.3);
    EventBus().emit('history_changed', null);
    await close();
    await settle([ana, beto]);
    expect(seenByBeto(), ['m:438631']);
  });

  test('incógnito sin nada abierto no apunta nada', () async {
    await incognito(true);
    expect(watch.isPrivate, isFalse);
    expect(marked, 0);
    await ana.use();
    expect(await GroupPrivateSessions.read(), isEmpty);
  });

  test('solo se guarda qué fila y hasta cuándo; nunca el título', () async {
    await open('a-17', 'Matrix (1999)');
    await ana.watch('a-17', 0.2);
    await incognito(true);
    await ana.use();
    final raw = (await SharedPreferences.getInstance())
        .getString(GroupPrivateSessions.prefKey)!;
    expect(raw, contains('a-17'));
    expect(raw.toLowerCase(), isNot(contains('matrix')));
  });

  test('las marcas no crecen sin fin', () async {
    SharedPreferences.setMockInitialValues({});
    for (var i = 0; i < GroupPrivateSessions.max + 20; i++) {
      await GroupPrivateSessions.mark(
          'lista', 't$i', DateTime.fromMillisecondsSinceEpoch(1000 + i));
    }
    final marks = await GroupPrivateSessions.read();
    expect(marks, hasLength(GroupPrivateSessions.max));
    expect(marks.containsKey('lista|t0'), isFalse);
    expect(marks.containsKey('lista|t${GroupPrivateSessions.max + 19}'), isTrue);
  });
}
