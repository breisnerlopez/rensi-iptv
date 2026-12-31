import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';

/// Lo que este aparato recuerda de la última sincronización.
class DriveSyncMemory {
  DriveSyncMemory({
    this.records = const {},
    this.ignored = const {},
    this.fileId = '',
    this.uploaded = '',
    this.skewMs = 0,
    this.lastAt = 0,
  });

  final Map<String, SyncRecords> records;
  final Map<String, Map<String, int>> ignored;
  final String fileId;

  /// Lo último subido, para no repetir una subida sin cambios.
  final String uploaded;

  /// Cuánto va atrasado este reloj respecto al de Google.
  final int skewMs;
  final int lastAt;

  Map<String, dynamic> toJson() => {
        'v': 1,
        'records': encode(records),
        'ignored': ignored,
        'file': fileId,
        'uploaded': uploaded,
        'skew': skewMs,
        'at': lastAt,
      };

  static Map<String, dynamic> encode(Map<String, SyncRecords> records) =>
      records.map(
        (name, r) => MapEntry(name, r.map((k, v) => MapEntry(k, v.toJson()))),
      );

  static Map<String, SyncRecords> decode(Object? json) => {
        if (json is Map)
          for (final MapEntry(:key, :value) in json.entries)
            if (value is Map)
              '$key': {
                for (final e in value.entries)
                  if (SyncRecord.tryParse(e.value) case final r?) '${e.key}': r,
              },
      };

  factory DriveSyncMemory.fromJson(Map<String, dynamic> j) => DriveSyncMemory(
        records: decode(j['records']),
        ignored: {
          for (final e in (j['ignored'] as Map? ?? const {}).entries)
            '${e.key}': {
              for (final x in (e.value as Map).entries)
                '${x.key}': x.value as int,
            },
        },
        fileId: '${j['file'] ?? ''}',
        uploaded: '${j['uploaded'] ?? ''}',
        skewMs: j['skew'] as int? ?? 0,
        lastAt: j['at'] as int? ?? 0,
      );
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
      if (!f.existsSync()) return DriveSyncMemory();
      return DriveSyncMemory.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>);
    } catch (_) {
      return DriveSyncMemory();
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
/// lee los de los demás y se queda con lo más reciente de cada elemento. Como
/// nadie escribe en el archivo de otro no hay conflictos de escritura, y una
/// sincronización cortada a medias se completa en la siguiente.
class DriveSync extends ChangeNotifier with WidgetsBindingObserver {
  DriveSync({
    required this.auth,
    this.store = const DriveSyncStore(),
    List<SyncCollection>? collections,
    Future<DriveDevice> Function()? device,
    Future<SyncSources> Function()? sources,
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
        _sources = sources ?? SyncSources.load,
        _isBusy = isBusy ?? (() => PlayerState.isPlayerActive);

  final DriveAuth auth;
  final DriveSyncStore store;
  final List<SyncCollection> collections;
  final Future<DriveDevice> Function() _device;
  final Future<SyncSources> Function() _sources;
  final Duration retryDelay;
  final bool Function() _isBusy;

  static const kind = 'sync';
  static const _interval = Duration(minutes: 15);
  static const _startDelay = Duration(seconds: 15);

  /// Diferencias menores son lo que tarda en subir el archivo, no un reloj mal
  /// puesto.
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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.resumed) {
      unawaited(run());
    }
  }

  /// Tras restaurar una copia: lo que falte ya no significa que se quitó.
  Future<void> forgetLocal() async {
    await _running?.catchError((_) => false);
    await store.clear();
  }

  /// Sincroniza ahora. Devuelve si terminó bien; el motivo queda en [error].
  Future<bool> run() => _running ??= _guarded().whenComplete(() {
        _running = null;
        notifyListeners();
      });

  Future<bool> _guarded() async {
    if (_isBusy() || !await UserPreferences.getDriveSyncEnabled()) return false;
    final grant = await auth.backupGrant();
    if (grant == null) return false;
    try {
      await _sync(DriveClient(auth: auth, grant: grant, retryDelay: retryDelay));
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

  Future<void> _sync(DriveClient client) async {
    final memory = await store.read();
    final device = await _device();
    final now = auth.now().millisecondsSinceEpoch;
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
        others.add(_parse(await client.download(f.id), f, memory.skewMs));
      } on FormatException {
        // De una versión posterior o dañado: se ignora solo ese aparato.
      }
    }

    var sources = await _sources();
    final records = {...memory.records};
    final ignored = {...memory.ignored};
    for (final c in active) {
      final seen = observeLocal(
        previous: {
          for (final MapEntry(:key, :value)
              in (memory.records[c.name] ?? const <String, SyncRecord>{})
                  .entries)
            if (c.belongs(key, sources)) key: value,
        },
        ignored: memory.ignored[c.name] ?? const {},
        current: await c.read(sources),
        now: now,
        deletionsTravel: c.deletionsTravel,
        firstSeenAt: memory.records.containsKey(c.name) ? null : c.firstSeenAt,
      );
      final merged = mergeRecords([
        seen.records,
        for (final o in others) o[c.name] ?? const {},
      ]);
      final changes = changesToApply(merged: merged, local: seen);
      final next = {...seen.records};
      if (changes.isNotEmpty) {
        final done = await c.apply(changes, sources);
        for (final k in done) {
          next[k] = changes[k]!;
        }
        if (done.isNotEmpty) c.announce();
        if (c is PlaylistsSync) sources = await _sources();
      }
      records[c.name] = next;
      ignored[c.name] = {
        for (final MapEntry(:key, :value) in seen.ignored.entries)
          if (!next.containsKey(key)) key: value,
      };
    }

    // Se guarda antes de subir: si la subida falla, lo aplicado no debe
    // parecer mañana un cambio hecho aquí.
    var next = DriveSyncMemory(
      records: records,
      ignored: ignored,
      fileId: mine?.id ?? '',
      uploaded: mine == null ? '' : memory.uploaded,
      skewMs: memory.skewMs,
      lastAt: now,
    );
    await store.write(next);

    // Ordenado: el mismo contenido en otro orden no es un cambio que subir.
    final body = {
      for (final c in active)
        c.name: Map.fromEntries(
          (records[c.name] ?? const <String, SyncRecord>{}).entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)),
        ),
    };
    final signature = '${secret ? 1 : 0}${jsonEncode(DriveSyncMemory.encode(body))}';
    final hash = '${signature.length}:${_fnv(signature)}';
    if (mine != null && hash == memory.uploaded) return;
    final written = auth.now().millisecondsSinceEpoch;
    final bytes = utf8.encode(jsonEncode({
      'v': 1,
      'written': written,
      'records': DriveSyncMemory.encode(body),
    }));
    final file = mine == null
        ? await client.upload(
            name: 'rensi-sync-${device.id}.json',
            bytes: bytes,
            mimeType: 'application/json',
            parentId: await DriveBackup.folderIn(client),
            properties: {
              DriveBackupEntry.kindKey: kind,
              DriveBackupEntry.deviceIdKey: device.id,
            },
          )
        : await client.replace(mine.id, bytes, 'application/json');
    next = DriveSyncMemory(
      records: records,
      ignored: ignored,
      fileId: file.id,
      uploaded: hash,
      skewMs: _skew(file.modified, written),
      lastAt: now,
    );
    await store.write(next);
  }

  /// Lee el archivo de otro aparato con sus fechas pasadas a nuestro reloj.
  static Map<String, SyncRecords> _parse(
    Uint8List bytes,
    DriveFile file,
    int ownSkew,
  ) {
    final Object? j = jsonDecode(utf8.decode(bytes));
    if (j is! Map || j['v'] != 1 || j['written'] is! int) {
      throw const FormatException('sync');
    }
    final shift = _skew(file.modified, j['written'] as int) - ownSkew;
    return DriveSyncMemory.decode(j['records'])
        .map((k, r) => MapEntry(k, shiftClock(r, shift)));
  }

  static int _skew(DateTime? modified, int written) {
    if (modified == null) return 0;
    final ms = modified.millisecondsSinceEpoch - written;
    return ms.abs() < _skewTolerance.inMilliseconds ? 0 : ms;
  }

  static int _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h;
  }
}
