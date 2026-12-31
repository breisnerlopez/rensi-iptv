import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/services/sync/sync_journal.dart';

/// Lo que este aparato recuerda de la última sincronización.
class DriveSyncMemory {
  const DriveSyncMemory({
    this.collections = const {},
    this.sources = const {},
    this.restorePoint = 0,
    this.uploaded = '',
    this.skewMs = 0,
  });

  static const version = 2;

  final Map<String, SyncMemory> collections;

  /// Fuente → lista que era.
  final Map<String, String> sources;

  /// La última restauración de una copia que ya se tuvo en cuenta.
  final int restorePoint;

  /// Lo último subido, para no repetir una subida sin cambios.
  final String uploaded;

  /// Cuánto va atrasado este reloj respecto al de Google.
  final int skewMs;

  DriveSyncMemory withUploaded(String value) => DriveSyncMemory(
        collections: collections,
        sources: sources,
        restorePoint: restorePoint,
        uploaded: value,
        skewMs: skewMs,
      );

  Map<String, dynamic> toJson() => {
        'v': version,
        for (final MapEntry(key: name, value: m) in collections.entries)
          'c:$name': {
            'records': encode(m.records),
            'ignored': m.ignored,
            'pending': m.pending.toList(),
          },
        'sources': sources,
        'restore': restorePoint,
        'uploaded': uploaded,
        'skew': skewMs,
      };

  static Map<String, dynamic> encode(SyncRecords records) =>
      records.map((k, v) => MapEntry(k, v.toJson()));

  static SyncRecords decode(Object? json) => {
        if (json is Map)
          for (final e in json.entries)
            if (SyncRecord.tryParse(e.value) case final r?) '${e.key}': r,
      };

  factory DriveSyncMemory.fromJson(Map<String, dynamic> j) {
    if (j['v'] != version) return const DriveSyncMemory();
    return DriveSyncMemory(
      collections: {
        for (final MapEntry(:key, :value) in j.entries)
          if (key.startsWith('c:') && value is Map)
            key.substring(2): SyncMemory(
              records: decode(value['records']),
              ignored: (value['ignored'] as Map).cast<String, int>(),
              pending: (value['pending'] as List).cast<String>().toSet(),
            ),
      },
      sources: (j['sources'] as Map).cast<String, String>(),
      restorePoint: j['restore'] as int,
      uploaded: j['uploaded'] as String,
      skewMs: j['skew'] as int,
    );
  }
}

class DriveSyncStore {
  const DriveSyncStore({this.directory});
  final Directory? directory;

  Future<File> _file() async => File(
      '${(directory ?? await getApplicationSupportDirectory()).path}'
      '/drive_sync.json');

  Future<DriveSyncMemory> read() async {
    try {
      final f = await _file();
      if (!f.existsSync()) return const DriveSyncMemory();
      return DriveSyncMemory.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>);
    } catch (_) {
      return const DriveSyncMemory();
    }
  }

  Future<void> write(DriveSyncMemory m) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(m.toJson()));
    await tmp.rename(f.path);
  }

  Future<void> clear() async {
    try {
      final f = await _file();
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }
}

/// Sincronización entre aparatos a través del Drive del usuario (vista previa,
/// apagada por defecto).
///
/// Cada aparato escribe UN archivo, el suyo, con lo que tiene y lo que quitó;
/// lee los de los demás y se queda con lo más reciente de cada elemento (ver
/// [SyncRecord]). Como nadie escribe en el archivo de otro no hay conflictos de
/// escritura, y una sincronización cortada a medias se completa en la
/// siguiente. Solo se borra en los demás lo que el usuario borró a propósito
/// ([SyncJournal]); que algo falte aquí no borra nada en ningún sitio.
class DriveSync extends ChangeNotifier with WidgetsBindingObserver {
  DriveSync({
    required this.auth,
    this.store = const DriveSyncStore(),
    List<SyncCollection>? collections,
    Future<DriveDevice> Function()? device,
    Future<DateTime?> Function()? restorePoint,
    this.retryDelay = const Duration(seconds: 1),
    bool Function()? isBusy,
  })  : collections = collections ??
            [
              // Primero las fuentes: lo demás cuelga de ellas.
              PlaylistsSync(),
              HistorySync(),
              FavoritesSync(),
              WishlistSync(),
              SettingsSync(),
            ],
        _device = device ?? DriveDevice.current,
        _restorePoint = restorePoint ?? BackupService.undoPoint,
        _isBusy = isBusy ?? (() => PlayerState.isPlayerActive) {
    // La fecha del punto de restauración cubre que la app muera antes de esto;
    // esto cubre «deshacer», que no deja punto nuevo.
    _restored = EventBus()
        .on<dynamic>('backup_restored')
        .listen((_) => unawaited(driveSyncRestored.write(true)));
  }

  late final StreamSubscription<void> _restored;

  final DriveAuth auth;
  final DriveSyncStore store;
  final List<SyncCollection> collections;
  final Future<DriveDevice> Function() _device;
  final Future<DateTime?> Function() _restorePoint;
  final Duration retryDelay;
  final bool Function() _isBusy;

  static const kind = 'sync';
  static const _interval = Duration(minutes: 15);
  static const _startDelay = Duration(seconds: 15);

  /// Diferencias menores son lo que tarda la respuesta, no un reloj mal puesto.
  static const _skewTolerance = Duration(minutes: 2);

  Timer? _timer;
  Timer? _first;
  Future<bool>? _running;
  DriveError? _error;
  DateTime? _lastAt;

  bool get isRunning => _running != null;
  DriveError? get error => _error;
  DateTime? get lastAt => _lastAt;

  /// Empieza a sincronizar sola: poco después de abrir, cada cuarto de hora y
  /// al dejar la app. Nunca bloquea el arranque.
  void start() {
    if (_timer != null) return;
    WidgetsBinding.instance.addObserver(this);
    _first = Timer(_startDelay, () => unawaited(run()));
    _timer = Timer.periodic(_interval, (_) => unawaited(run()));
  }

  void stop() {
    if (_timer == null) return;
    WidgetsBinding.instance.removeObserver(this);
    _first?.cancel();
    _timer?.cancel();
    _timer = _first = null;
  }

  @override
  void dispose() {
    stop();
    unawaited(_restored.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      unawaited(run());
    }
  }

  /// Al desvincular la cuenta.
  Future<void> forgetLocal() async {
    await _running?.catchError((_) => false);
    await store.clear();
    await driveSyncJournal.remove();
    await driveSyncRestored.remove();
  }

  /// Sincroniza ahora. Devuelve si terminó bien; el motivo queda en [error].
  Future<bool> run() => _running ??= _guarded().whenComplete(() {
        _running = null;
        notifyListeners();
      });

  Future<bool> _guarded() async {
    if (_isBusy() || !await driveSyncEnabled.read()) return false;
    final grant = await auth.backupGrant();
    if (grant == null) return false;
    try {
      final client =
          DriveClient(auth: auth, grant: grant, retryDelay: retryDelay);
      if (!await _sync(client)) return false;
      _error = null;
      _lastAt = auth.now();
      return true;
    } on DriveException catch (e) {
      _error = e.error;
    } catch (e) {
      debugPrint('Drive: sincronización (${e.runtimeType})');
      _error = DriveError.invalidResponse;
    }
    return false;
  }

  /// Falso si se dejó para después: empezó un vídeo mientras se descargaba.
  Future<bool> _sync(DriveClient client) async {
    final memory = await store.read();
    final device = await _device();
    // Con contraseña en las copias, las credenciales de las fuentes tampoco
    // van en claro aquí.
    final secret = await auth.store.readPassphrase() != null;
    final active = [
      for (final c in collections)
        if (!secret || c is! PlaylistsSync) c,
    ];

    final files = await client.listAll(
      "properties has { key='${DriveBackupEntry.kindKey}' and value='$kind' } "
      'and trashed = false',
      limit: 100,
    );
    final others = <Map<String, SyncRecords>>[];
    DriveFile? mine;
    for (final f in files) {
      if (f.properties[DriveBackupEntry.deviceIdKey] == device.id) {
        mine = f;
        continue;
      }
      try {
        others.add(_parse(await client.download(f.id)));
      } on FormatException {
        // De una versión posterior o dañado: se ignora solo ese aparato.
      }
    }

    if (_isBusy()) return false;

    // Todas las fechas van en la hora de Google, que es la misma para todos.
    final skew = _skew(client.clockSkew.inMilliseconds, memory.skewMs);
    final now = auth.now().millisecondsSinceEpoch + skew;
    final removals = await SyncJournal.read();
    final restorePoint =
        (await _restorePoint())?.millisecondsSinceEpoch ?? 0;
    final restored = await driveSyncRestored.read() ||
        (restorePoint != 0 && restorePoint != memory.restorePoint);

    Future<SyncSources> load() =>
        SyncSources.load(skewMs: skew, withM3u: !secret);
    var sources = await load();
    final after = {...memory.collections};
    for (final c in active) {
      final previous = memory.collections[c.name] ?? const SyncMemory();
      final contents = await c.read(sources);
      final mineOf = [
        for (final r in removals)
          if (r.collection == c.name) r,
      ];
      final seen = observeLocal(
        previous: previous,
        current: contents.items,
        now: now,
        restored: restored,
        firstSeenAt: c.firstSeenAt,
        removed: (key) {
          int? at;
          for (final r in mineOf) {
            final when = r.at + skew;
            final hit = r.key == key ||
                // «Se vació todo» no alcanza a lo que aquí no se veía.
                (r.key == null &&
                    !previous.pending.contains(key) &&
                    c.belongs(key, sources));
            if (hit && (at == null || when > at)) at = when;
          }
          return at;
        },
        unavailable: (key) {
          final source = c.sourceOf(key);
          return source != null &&
              (!c.belongs(key, sources) ||
                  contents.incomplete.contains(source) ||
                  // La lista se quitó y se volvió a añadir: vino vacía.
                  (sources.ids[source] != memory.sources[source]));
        },
      );
      final merged = mergeRecords([
        seen.records,
        for (final o in others) o[c.name] ?? const {},
      ]);
      final changes = changesToApply(
        merged: merged,
        local: seen,
        current: contents.items,
        returns: c.returns,
      );
      var applied = const <String>{};
      if (changes.isNotEmpty) {
        applied = await SyncJournal.silenced(() => c.apply(changes, sources));
        if (applied.isNotEmpty) c.announce();
        if (c is PlaylistsSync) sources = await load();
      }
      after[c.name] = memoryAfter(
        merged: merged,
        local: seen,
        changes: changes,
        applied: applied,
      );
    }

    // Se guarda antes de subir: si la subida falla, lo aplicado no debe
    // parecer mañana un cambio hecho aquí.
    final next = DriveSyncMemory(
      collections: after,
      sources: {...memory.sources, ...sources.ids},
      restorePoint: restorePoint,
      uploaded: mine == null ? '' : memory.uploaded,
      skewMs: skew,
    );
    await store.write(next);
    await SyncJournal.forget(removals);
    if (restored) await driveSyncRestored.write(false);

    final records = jsonEncode({
      for (final c in active)
        c.name: DriveSyncMemory.encode(
            _published(c, after[c.name]!.records, sources)),
    });
    final hash = md5.convert(utf8.encode(records)).toString();
    if (mine != null && hash == memory.uploaded) return true;
    final bytes = utf8.encode('{"v":$_format,"records":$records}');
    if (mine == null) {
      await client.upload(
        name: 'rensi-sync-${device.id}.json',
        bytes: bytes,
        mimeType: 'application/json',
        parentId: await DriveBackup.folderIn(client),
        properties: {
          DriveBackupEntry.kindKey: kind,
          DriveBackupEntry.deviceIdKey: device.id,
        },
      );
    } else {
      await client.replace(mine.id, bytes, 'application/json');
    }
    await store.write(next.withUploaded(hash));
    return true;
  }

  /// Lo que se sube, siempre en el mismo orden: el mismo contenido en otro
  /// orden no es un cambio.
  static SyncRecords _published(
      SyncCollection c, SyncRecords records, SyncSources sources) {
    var keys = [
      for (final k in records.keys)
        if (c.belongs(k, sources)) k,
    ];
    final limit = c.publishLimit;
    if (limit != null && keys.length > limit) {
      keys.sort((a, b) {
        final x = records[a]!, y = records[b]!;
        final d = max(y.stamp, y.del).compareTo(max(x.stamp, x.del));
        return d != 0 ? d : a.compareTo(b);
      });
      keys = keys.sublist(0, limit);
    }
    return {for (final k in keys..sort()) k: records[k]!};
  }

  static const _format = 2;

  static Map<String, SyncRecords> _parse(Uint8List bytes) {
    final Object? j = jsonDecode(utf8.decode(bytes));
    if (j is! Map || j['v'] != _format || j['records'] is! Map) {
      throw const FormatException('sync');
    }
    return {
      for (final e in (j['records'] as Map).entries)
        '${e.key}': DriveSyncMemory.decode(e.value),
    };
  }

  /// Se conserva el desfase conocido mientras el medido no se aparte: si
  /// bailara unos segundos en cada pasada, todo parecería haber cambiado.
  static int _skew(int measured, int known) {
    final tolerance = _skewTolerance.inMilliseconds;
    if ((measured - known).abs() < tolerance) return known;
    return measured.abs() < tolerance ? 0 : measured;
  }
}
