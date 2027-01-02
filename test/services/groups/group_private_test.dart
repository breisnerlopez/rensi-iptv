import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/cast/cast_privacy.dart';
import 'package:rensi_iptv/services/groups/group_private.dart';
import 'package:rensi_iptv/services/groups/group_private_sync.dart';
import 'package:rensi_iptv/services/groups/group_scheduler.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import '../../fakes/trakt_harness.dart' show historyRow;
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
    FlutterSecureStorage.setMockInitialValues({});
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

  test('la marca no se olvida porque el catálogo falte un rato (lista '
      'recargándose, copia recién restaurada): al volver, sigue sin '
      'compartirse', () async {
    await ana.watch('a-17', 0.4);
    await settle([ana, beto]);
    expect(seenByBeto(), ['m:603']);
    await open('a-17', 'Matrix (1999)');
    clock.advance(const Duration(minutes: 10));
    await ana.watch('a-17', 0.5);
    await incognito(true);
    await close();

    // El catálogo desaparece: la fila del historial no se puede resolver.
    await ana.use();
    await ana.db.delete(ana.db.vodStreams).go();
    await settle([ana, beto]);
    await ana.use();
    expect(await GroupPrivateSessions.read(), isNotEmpty,
        reason: 'la fila sigue en el historial: la marca no sobra');
    expect(seenByBeto(), isEmpty);

    // Y vuelve.
    await ana.movie('a-17', 'Matrix (1999)', tmdb: 603);
    await ana.movie('a-18', 'Dune (2021)', tmdb: 438631);
    await settle([ana, beto]);
    await ana.use();
    expect(await GroupPrivateSessions.read(), isNotEmpty);
    expect(seenByBeto(), isEmpty);
    expect('${await ana.plain(GroupPart.progress)}', isNot(contains('603')));
  });

  test('tampoco se olvida si la fila del historial aún no está (llega '
      'después, con una copia)', () async {
    await ana.use();
    await GroupPrivateSessions.mark(ana.playlist, 'a-17', ana.now);
    await settle([ana, beto]);
    await ana.use();
    expect(await GroupPrivateSessions.read(), isNotEmpty);
    // La fila llega con la fecha de entonces.
    await WatchHistoryService().saveWatchHistory(historyRow(
        'a-17', 0.4, ana.now.subtract(const Duration(hours: 1)),
        playlist: ana.playlist, title: 'Matrix (1999)'));
    await settle([ana, beto]);
    expect(seenByBeto(), isEmpty);
  });

  test('cerrar la app (o apagar la TV) en plena sesión privada: al reabrir '
      'se retira lo que se había subido otro día', () async {
    watch.stop();
    await ana.watch('a-17', 0.4);
    await settle([ana, beto]);
    expect(seenByBeto(), ['m:603']);

    const timing = GroupTiming(
      start: Duration(hours: 1),
      attentive: Duration(hours: 1),
      idle: Duration(hours: 1),
      quiet: Duration(milliseconds: 20),
      quietPlaying: Duration(hours: 1),
    );
    await ana.use();
    final before = GroupScheduler(ana.service,
        timing: timing,
        isBusy: () => playing,
        playlist: () => ana.playlist,
        now: () => ana.now)
      ..start();
    await open('a-17', 'Matrix (1999)');
    clock.advance(const Duration(minutes: 10));
    await ana.watch('a-17', 0.5);
    PlayerState.incognito.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // Se apaga la TV con la película puesta: nada ha subido todavía.
    before.stop();
    PlayerState.incognito.value = false;
    playing = false;
    await ana.use();
    expect(
        (await SharedPreferences.getInstance())
            .getBool(GroupScheduler.prefWanted),
        isTrue);
    await beto.sync(full: true);
    expect(seenByBeto(), ['m:603'], reason: 'aún no se ha retirado');

    // Se vuelve a abrir la app: servicio y planificador nuevos.
    await ana.use();
    ana.create();
    await ana.service.load();
    clock.advance(const Duration(seconds: 61));
    final after = GroupScheduler(ana.service,
        timing: timing,
        isBusy: () => false,
        playlist: () => ana.playlist,
        now: () => ana.now)
      ..start();
    addTearDown(after.stop);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(ana.service.hasPending, isFalse);
    expect(
        (await SharedPreferences.getInstance())
            .getBool(GroupScheduler.prefWanted),
        isNull,
        reason: 'ya subió');
    clock.advance(const Duration(seconds: 61));
    await beto.sync(full: true);
    expect(seenByBeto(), isEmpty);
  });

  group('mis otros aparatos', () {
    late GroupDevice movil;

    setUp(() async {
      // El móvil de Ana, con su mismo proveedor.
      movil = GroupDevice('Ana', server, clock, deviceName: 'Móvil de Ana');
      devices.add(movil);
      await movil.setUp();
      await movil.movie('a-17', 'Matrix (1999)', tmdb: 603);
    });

    Future<SyncSources> sources() async =>
        SyncSources(await PlaylistService.getPlaylists());

    /// Lo que [from] publica de su historial y de sus marcas, aplicado en
    /// [to]: una pasada de la sincronización entre mis aparatos.
    Future<void> carry(GroupDevice from, GroupDevice to,
        {bool history = true}) async {
      await from.use();
      final rows = (await HistorySync().read(await sources())).items;
      final marks =
          (await HistoryMarksSync(HistorySync()).read(await sources())).items;
      await to.use();
      if (history) {
        await HistorySync().apply({
          for (final e in rows.entries)
            e.key: SyncRecord(at: e.value.at!, data: e.value.data),
        }, await sources());
      }
      await HistoryMarksSync(HistorySync()).apply({
        for (final e in marks.entries)
          e.key: SyncRecord(
              at: from.now.millisecondsSinceEpoch, data: e.value.data),
      }, await sources());
    }

    setUp(GroupPrivateSync.attach);
    tearDown(GroupPrivateSync.detach);

    test('la marca viaja con la fila a mi otro aparato, sin tocar su fecha: '
        'allí se puede seguir viendo y tampoco se comparte', () async {
      await open('a-17', 'Matrix (1999)');
      await ana.watch('a-17', 0.4);
      await incognito(true);
      await close();
      await ana.use();
      final row = (await HistorySync().read(await sources())).items;
      final before = row.values.single.at;
      expect(row.values.single.data.containsKey('g'), isFalse,
          reason: 'la fila del historial no cambia');
      final sent =
          (await HistoryMarksSync(HistorySync()).read(await sources())).items;
      expect(sent.values.single.data['m'], {'g': 1});
      expect(sent.values.single.data['a'], before,
          reason: 'la marca es de la fila tal como está');

      await carry(ana, movil);
      expect(await movil.fractionOf('a-17'), closeTo(0.4, 0.01));
      expect(await GroupPrivateSessions.read(), isNotEmpty);
      expect(await movil.service.progress.read(), isEmpty);
      // Lo que el móvil cuenta de vuelta es lo mismo: no se corrigen sin fin.
      final back =
          (await HistoryMarksSync(HistorySync()).read(await sources())).items;
      expect(
          HistoryMarksSync(HistorySync())
              .same(back.values.single.data, sent.values.single.data),
          isTrue);
      expect((await HistorySync().read(await sources())).items.values.single.at,
          before);
    });

    test('una marca nueva no pisa un avance posterior, a la vista, de mi '
        'otro aparato: allí sigue su avance y se comparte', () async {
      await open('a-17', 'Matrix (1999)');
      await ana.watch('a-17', 0.4);
      await incognito(true);
      await close();
      // El móvil la siguió viendo media hora después, a la vista, y aún no
      // ha recibido nada de la TV.
      clock.advance(const Duration(minutes: 30));
      await movil.watch('a-17', 0.55);
      clock.advance(const Duration(minutes: 30));
      await carry(ana, movil, history: false);
      expect(await movil.fractionOf('a-17'), closeTo(0.55, 0.01));
      expect(await GroupPrivateSessions.read(), isEmpty,
          reason: 'la marca era de una sesión anterior a lo que hay aquí');
      expect((await movil.service.progress.read()).keys, ['m:603']);
    });

    test('marcar avisa a la sincronización aunque la fila no cambie; lo que '
        'llega de otro aparato no rebota', () async {
      var changes = 0;
      final sub = EventBus()
          .on<dynamic>(HistoryMarksSync.changedEvent)
          .listen((_) => changes++);
      addTearDown(sub.cancel);
      await ana.watch('a-17', 0.4);
      await open('a-17', 'Matrix (1999)');
      await incognito(true);
      await Future<void>.delayed(Duration.zero);
      expect(changes, 1);
      await close();
      final sent = changes;
      await carry(ana, movil);
      await Future<void>.delayed(Duration.zero);
      expect(changes, sent);
    });

    test('sin marca no viaja nada de más y la fila se comparte como '
        'siempre', () async {
      await ana.watch('a-17', 0.4);
      await ana.use();
      expect(
          (await HistoryMarksSync(HistorySync()).read(await sources())).items,
          isEmpty);
      await carry(ana, movil);
      expect(await GroupPrivateSessions.read(), isEmpty);
      expect((await movil.service.progress.read()).keys, ['m:603']);
    });

    test('al otro extremo del casting no se le cuenta esa fila', () async {
      await ana.watch('a-17', 0.4);
      await ana.watch('a-18', 0.3);
      await ana.use();
      final rows = await WatchHistoryService().getAllWatchHistory();
      expect(await CastPrivacy.shareable(rows), hasLength(2));
      await GroupPrivateSessions.mark(ana.playlist, 'a-17', ana.now);
      expect([for (final h in await CastPrivacy.shareable(rows)) h.streamId],
          ['a-18']);
    });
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
