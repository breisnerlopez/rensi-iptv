import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_person.dart';
import 'package:rensi_iptv/services/groups/group_progress.dart';
import 'package:rensi_iptv/services/groups/group_quota.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/groups/group_store.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/fake_grupos/memory_group_backend.dart';
import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';
import 'group_crypto_test.dart' show fastCrypto;

class MemoryGroupStore extends GroupStore {
  GroupMemory data = const GroupMemory();
  @override
  Future<GroupMemory> read() async => data;
  @override
  Future<void> write(GroupMemory m) async => data = m;
  @override
  Future<void> clear() async => data = const GroupMemory();
}

class MemoryGroupSecrets extends GroupSecrets {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> delete() async => value = null;
}

class MemoryGroupPersons extends GroupPersonStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

/// Reloj que comparten el servicio y los aparatos.
class GroupClock {
  DateTime now = DateTime.utc(2027, 1, 10, 20);
  void advance(Duration d) => now = now.add(d);
}

/// Una persona con su aparato, su proveedor y su catálogo. La app usa la base
/// de datos como global, así que solo hay uno «encendido» cada vez: [use].
class GroupDevice {
  GroupDevice(this.name, this.server, this.clock,
      {this.skew = Duration.zero, String? deviceName})
      : db = createTestDatabase(),
        deviceName = deviceName ?? 'TV de $name',
        playlist = 'lista-de-$name' {
    backend = MemoryGroupBackend(server);
    create();
  }

  /// Cómo se llama el aparato.
  final String deviceName;

  /// Los emparejamientos de Trakt de este aparato.
  final trakt = TraktStore(MemoryTraktStorage());

  /// Lo que corrigió a mano en una ficha («Corregir coincidencia»).
  Future<void> match(String id, int tmdb, {bool isShow = false}) async {
    await use();
    await UserPreferences.setTmdbMatch(
        '$playlist|${isShow ? 'tv' : 'movie'}|$id', tmdb);
  }

  /// Una película de una lista M3U: sin identidad, como vienen.
  Future<void> m3uMovie(String id, String title) =>
      db.into(db.m3uItems).insert(M3uItemsCompanion.insert(
            id: id,
            playlistId: playlist,
            url: 'http://proveedor-de-$name.example/$id.mkv',
            name: Value(title),
            contentType: ContentType.vod.index,
          ));

  /// Quién soy en los grupos: lo que viaja en la copia de seguridad.
  final persons = MemoryGroupPersons();

  final String name;
  final MemoryGroupServer server;
  final GroupClock clock;

  /// Cuánto va adelantado el reloj de este aparato. Se puede cambiar: el
  /// usuario (o la red) le pone otra hora.
  Duration skew;
  final AppDatabase db;
  final String playlist;
  /// Sus preferencias: entre otras, las categorías que tiene ocultas.
  Map<String, Object> prefs = {};
  final store = MemoryGroupStore();
  final secrets = MemoryGroupSecrets();
  late final MemoryGroupBackend backend;
  late GroupService service;

  DateTime get now => clock.now.add(skew);

  /// Otro servicio sobre los mismos datos: cerrar y abrir la app.
  GroupService create({GroupBudget budget = const GroupBudget()}) =>
      service = GroupService(
        budget: budget,
        random: Random(Object.hash(name, deviceName)),
        backend: backend,
        progress: GroupProgress(
          db,
          TraktLibrary(db, trakt),
          links: trakt,
          preferred: () => playlist,
        ),
        deviceName: () async => deviceName,
        crypto: fastCrypto(Object.hash(name, deviceName)),
        persons: persons,
        store: store,
        secrets: secrets,
        clock: () => now,
      );

  static GroupDevice? _on;

  Future<void> use() async {
    final last = _on;
    if (last != null && last != this) {
      final p = await SharedPreferences.getInstance();
      last.prefs = {for (final k in p.getKeys()) k: p.get(k)!};
    }
    if (last != this) SharedPreferences.setMockInitialValues(prefs);
    _on = this;
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<AppDatabase>(db);
  }

  Future<void> setUp() => db.insertPlaylist(Playlist(
        id: playlist,
        name: 'Proveedor de $name',
        type: PlaylistType.xtream,
        url: 'http://proveedor-de-$name.example',
        username: 'usuario-$name',
        password: 'clave-$name',
        createdAt: DateTime(2026),
      ));

  Future<void> movie(String id, String title, {int? tmdb}) =>
      seedMovie(db, id, title, tmdb: tmdb, playlist: playlist);

  Future<void> series(String id, String title,
          {int? tmdb, int episodes = 3}) =>
      seedSeries(db, id, title,
          tmdb: tmdb, playlist: playlist, episodes: episodes);

  /// Ve [fraction] de un título, ahora.
  Future<void> watch(String streamId, double fraction,
      {bool episode = false, String title = 'Título'}) async {
    await use();
    await WatchHistoryService().saveWatchHistory(historyRow(
        streamId, fraction, now,
        episode: episode, playlist: playlist, title: title));
  }

  Future<bool> sync(
      {bool full = false, bool auto = false, bool push = false}) async {
    await use();
    return service.sync(full: full, auto: auto, push: push);
  }

  String _context(GroupPart part) {
    final m = service.membership!;
    return part == GroupPart.head
        ? '${m.groupId}|${m.memberId}'
        : '${m.groupId}|${m.memberId}|${part.name}';
  }

  /// Lo que hay en el servicio de una de mis partes, descifrado.
  Future<Map<dynamic, dynamic>?> plain(GroupPart part) async {
    final m = service.membership!;
    final doc =
        server.docs[m.groupId]![MemoryGroupServer.keyOf(m.memberId, part)];
    if (doc == null) return null;
    return await fastCrypto().open(doc.blob, m.key, _context(part)) as Map?;
  }

  /// Pone en el servicio, en mi sitio, un documento hecho a mano: lo que
  /// escribiría otra versión de la app.
  Future<void> plant(GroupPart part, Map<String, dynamic> doc) async {
    final m = service.membership!;
    server.docs[m.groupId]![MemoryGroupServer.keyOf(m.memberId, part)] =
        GroupDoc(
      memberId: m.memberId,
      part: part,
      blob: await fastCrypto().seal(doc, m.key, _context(part)),
      at: server.stamp(),
      person: part == GroupPart.head ? m.person : '',
    );
  }

  Future<double?> fractionOf(String streamId) async {
    await use();
    final h = await WatchHistoryService().getWatchHistory(playlist, streamId);
    if (h == null) return null;
    return h.watchDuration!.inMilliseconds / h.totalDuration!.inMilliseconds;
  }

  Future<Duration?> positionOf(String streamId) async {
    await use();
    return (await WatchHistoryService().getWatchHistory(playlist, streamId))
        ?.watchDuration;
  }

  /// El id con el que este aparato conoce a [other]: el de la persona.
  String idOf(GroupDevice other) => other.service.membership!.person;

  /// El id de ese aparato en el servicio.
  String deviceOf(GroupDevice other) => other.service.membership!.memberId;

  Future<void> close() {
    if (_on == this) _on = null;
    return db.close();
  }
}
