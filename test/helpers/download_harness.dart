import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:get_it/get_it.dart';
import 'package:path/path.dart' as p;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/user_info.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/downloads/download_engine.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/downloads/download_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_database.dart';

const gb = 1024 * 1024 * 1024;

/// Motor de mentira: la prueba decide qué pasa con cada descarga.
class FakeEngine implements DownloadEngine {
  final _events = StreamController<DownloadEvent>.broadcast();
  final started = <DownloadJob>[];
  final paused = <int>[];
  final canceled = <int>[];
  final running = <int>{};

  /// Las que sobrevivieron a que se cerrara la app.
  Set<int> survivors = {};

  /// Falso = el servidor no sabe continuar una descarga.
  bool canResume = true;
  bool confirmStops = true;

  @override
  Stream<DownloadEvent> get events => _events.stream;

  @override
  Future<void> restore() async {}

  @override
  Future<Set<int>> alive() async => survivors;

  @override
  Future<bool> start(DownloadJob job) async {
    started.add(job);
    running.add(job.rowId);
    _events.add(DownloadRunning(job.rowId));
    return true;
  }

  @override
  Future<void> pause(int rowId) async {
    paused.add(rowId);
    if (!confirmStops) return;
    running.remove(rowId);
    _events.add(canResume
        ? DownloadPaused(rowId)
        : DownloadFailed(rowId, detail: 'sin Range'));
  }

  @override
  Future<void> cancel(int rowId) async {
    canceled.add(rowId);
    running.remove(rowId);
    _events.add(DownloadCanceled(rowId));
  }

  void progress(int id, double fraction, {int? total, int? received}) =>
      _events.add(DownloadProgressed(id,
          fraction: fraction, total: total, received: received));

  /// El sistema (o el aviso) la sigue sin que lo pida la app.
  void resumed(int id) {
    running.add(id);
    _events.add(DownloadRunning(id));
  }

  Future<File> finish(int id, {List<int> bytes = const [0, 0, 0, 24]}) async {
    final job = started.lastWhere((j) => j.rowId == id);
    final file = File(job.path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    running.remove(id);
    _events.add(DownloadFinished(id, path: file.path));
    return file;
  }

  void fail(int id, {int? http, bool noSpace = false, bool tooBig = false}) {
    running.remove(id);
    _events.add(DownloadFailed(id,
        httpCode: http, noSpace: noSpace, tooBig: tooBig));
  }
}

class FakeStorage extends DownloadStorage {
  FakeStorage(this.root, {this.free = 100 * gb});
  final Directory root;
  int? free;
  final units = <String, int?>{};

  @override
  Future<DownloadVolume> internal() async => DownloadVolume(
        id: DownloadVolume.internalId,
        directory: Directory(p.join(root.path, 'dentro')),
        freeBytes: free,
      );

  @override
  Future<List<DownloadVolume>> volumes() async =>
      [await internal(), for (final id in units.keys) (await byId(id))!];

  @override
  Future<DownloadVolume?> byId(String id) async =>
      id == DownloadVolume.internalId
          ? internal()
          : units.containsKey(id)
              ? DownloadVolume(
                  id: id,
                  directory: Directory(p.join(root.path, id)),
                  freeBytes: units[id])
              : null;

  @override
  Future<bool> isMounted(String path) async =>
      !path.contains('/desconectada/') || plugged;
  bool plugged = false;
}

/// Servicio con todo lo de alrededor falso y una base de datos en memoria.
class DownloadHarness {
  final db = createTestDatabase();
  final engine = FakeEngine();
  final direct = FakeEngine();
  final dir = Directory.systemTemp.createTempSync('rensi_descargas');
  late final storage = FakeStorage(dir);
  List<ActivePlayback> watching = [];
  DownloadNetwork net = DownloadNetwork.wifi;
  DateTime now = DateTime(2026, 1, 1, 12);
  bool tv = false;
  late DownloadService service = build();

  DownloadService build() => DownloadService(
        background: engine,
        direct: direct,
        storage: storage,
        playback: () => watching,
        network: () async => net,
        now: () => now,
        isTv: () => tv,
        autoTick: false,
      );

  void install({Map<String, Object> prefs = const {}}) {
    SharedPreferences.setMockInitialValues(prefs);
    if (GetIt.instance.isRegistered<AppDatabase>()) {
      GetIt.instance.unregister<AppDatabase>();
    }
    GetIt.instance.registerSingleton<AppDatabase>(db);
    AppState.currentPlaylist = null;
    DownloadService.providerRelease = Duration.zero;
    DownloadService.instance = service;
  }

  Future<void> close() async {
    await service.disposeForTesting();
    DownloadService.instance = DownloadService();
    AppState.currentPlaylist = null;
    await db.close();
    GetIt.instance.unregister<AppDatabase>();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// Cuenta Xtream con [connections] conexiones.
  Future<void> account(String id, int connections,
      {String host = 'panel', String user = 'u'}) async {
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          id: id,
          name: id,
          type: 'PlaylistType.xtream',
          url: Value('http://$host:80'),
          createdAt: DateTime(2026),
        ));
    await db.insertOrUpdateUserInfo(UserInfo(
      playlistId: id,
      username: user,
      password: 'p',
      message: '',
      auth: 1,
      status: 'Active',
      expDate: '',
      isTrial: '0',
      activeCons: '0',
      createdAt: '',
      maxConnections: '$connections',
      allowedOutputFormats: const [],
    ));
  }

  DownloadRequest movie(String id,
          {String playlist = 'p', String host = 'panel', String? url}) =>
      DownloadRequest(
        contentId: id,
        contentType: 'vod',
        title: 'Película $id',
        url: url ?? 'http://$host/movie/u/p/$id.mkv',
        playlistId: playlist,
        ext: url == null ? 'mkv' : null,
      );

  Future<int> insert({
    required String contentId,
    String status = 'complete',
    String playlist = 'p',
    int bytes = 0,
    int? total,
    bool watched = false,
    bool imported = false,
    String? path,
    String? error,
    String? taskId,
    String? url,
    String type = 'vod',
    String? title,
    int addedAt = 1,
  }) =>
      db.into(db.downloads).insert(DownloadsCompanion.insert(
            contentId: contentId,
            contentType: type,
            title: title ?? 'Fila $contentId',
            addedAt: addedAt,
            playlistId: playlist,
            status: Value(status),
            bytesDownloaded: Value(bytes),
            totalBytes: Value(total ?? (bytes > 0 ? bytes : null)),
            watched: Value(watched),
            imported: Value(imported),
            filePath: Value(path),
            error: Value(error),
            taskId: Value(taskId),
            url: Value(url ?? 'http://panel/movie/u/p/$contentId.mkv'),
          ));

  File file(String name, [int size = 10]) {
    final f = File(p.join(dir.path, 'dentro', name));
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(List.filled(size, 7));
    return f;
  }

  Future<Download> row(String contentId) async =>
      (await service.all()).singleWhere((d) => d.contentId == contentId);

  Future<Map<String, String>> statuses() async => {
        for (final d in await service.all())
          d.contentId: d.status == 'queued' && d.error != null
              ? d.error!
              : d.status,
      };

  /// Vuelta completa: lo que contó el motor, y la cola después. Los eventos de
  /// un `StreamController` llegan en la vuelta siguiente.
  Future<void> settle() async {
    for (var i = 0; i < 3; i++) {
      await Future<void>.delayed(Duration.zero);
      await service.settle();
    }
  }
}
