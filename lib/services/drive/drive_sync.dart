import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/repositories/prefs/drive_prefs.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/backup/restore_hooks.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_backup.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_device.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/sync/history_origin.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/services/sync/sync_journal.dart';

/// Lo que este aparato recuerda de la última sincronización.
class DriveSyncMemory {
  const DriveSyncMemory({
    this.collections = const {},
    this.sources = const {},
    this.restoredAt = 0,
    this.uploaded = '',
    this.skewMs = 0,
    this.scopes = const {},
  });

  /// Con qué alcance se miró cada colección la última vez
  /// ([SyncCollection.scope]).
  final Map<String, String> scopes;

  static const version = 4;

  final Map<String, SyncMemory> collections;

  /// Fuente → lista que era.
  final Map<String, String> sources;

  /// La última restauración de una copia que ya se tuvo en cuenta.
  final int restoredAt;

  /// Lo último subido, para no repetir una subida sin cambios.
  final String uploaded;

  /// Cuánto va atrasado este reloj respecto al de Google.
  final int skewMs;

  DriveSyncMemory withUploaded(String value) => DriveSyncMemory(
        collections: collections,
        sources: sources,
        restoredAt: restoredAt,
        uploaded: value,
        skewMs: skewMs,
        scopes: scopes,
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
        'restore': restoredAt,
        'uploaded': uploaded,
        'skew': skewMs,
        'scopes': scopes,
      };

  static Map<String, dynamic> encode(SyncRecords records) =>
      records.map((k, v) => MapEntry(k, v.toJson()));

  /// Lo que no es un registro (mal tipado, fuera de límites) se descarta él
  /// solo y se cuenta en [rejected].
  static SyncRecords decode(Object? json,
      {int? latest, void Function()? rejected}) {
    final out = <String, SyncRecord>{};
    if (json is! Map) {
      if (json != null) rejected?.call();
      return out;
    }
    for (final e in json.entries) {
      final r =
          SyncRecord.validKey(e.key)
              ? SyncRecord.tryParse(e.value, latest: latest)
              : null;
      if (r == null) {
        rejected?.call();
      } else {
        out[e.key as String] = r;
      }
    }
    return out;
  }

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
      restoredAt: j['restore'] as int,
      uploaded: j['uploaded'] as String,
      skewMs: j['skew'] as int,
      scopes: {
        if (j['scopes'] case final Map<dynamic, dynamic> m)
          for (final e in m.entries) '${e.key}': '${e.value}',
      },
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

/// Cómo se pudo leer el archivo de un aparato.
enum SyncDeviceState {
  ok,

  /// Lo escribió una versión posterior de la app: no se toca ni se lee.
  newer,

  /// No se entiende. Se ignora solo ese aparato.
  damaged,
}

/// Un aparato que sincroniza con esta cuenta de Drive.
class SyncDevice {
  const SyncDevice({
    required this.id,
    required this.name,
    this.at,
    this.items = 0,
    this.isThis = false,
    this.state = SyncDeviceState.ok,
  });

  final String id;
  final String name;

  /// Su última sincronización, en la hora de este aparato.
  final DateTime? at;

  /// Cuántos títulos aporta: historial, favoritos y Mi lista.
  final int items;
  final bool isThis;
  final SyncDeviceState state;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (at != null) 'at': at!.millisecondsSinceEpoch,
        'items': items,
        if (isThis) 'this': true,
        'state': state.name,
      };

  static SyncDevice? tryParse(Object? j) {
    if (j is! Map || j['id'] is! String || j['name'] is! String) return null;
    final at = j['at'], items = j['items'];
    return SyncDevice(
      id: j['id'] as String,
      name: j['name'] as String,
      at: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
      items: items is int ? items : 0,
      isThis: j['this'] == true,
      state: SyncDeviceState.values.asNameMap()['${j['state']}'] ??
          SyncDeviceState.ok,
    );
  }
}

/// Cómo fue la última sincronización. Se guarda: al volver a abrir la app se
/// sigue viendo cuándo fue y qué falló.
class DriveSyncStatus {
  const DriveSyncStatus({
    this.lastAt,
    this.error,
    this.newer = false,
    this.devices = const [],
  });

  /// La última que terminó bien.
  final DateTime? lastAt;

  /// Por qué falló el último intento; null si fue bien.
  final DriveError? error;

  /// Algún aparato usa una versión posterior: hay que actualizar este.
  final bool newer;
  final List<SyncDevice> devices;

  String encode() => jsonEncode({
        if (lastAt != null) 'at': lastAt!.millisecondsSinceEpoch,
        if (error != null) 'error': error!.name,
        if (newer) 'newer': true,
        'devices': [for (final d in devices) d.toJson()],
      });

  static DriveSyncStatus decode(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return const DriveSyncStatus();
      final at = j['at'], devices = j['devices'];
      return DriveSyncStatus(
        lastAt: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null,
        error: DriveError.values.asNameMap()['${j['error']}'],
        newer: j['newer'] == true,
        devices: [
          if (devices is List)
            for (final d in devices)
              if (SyncDevice.tryParse(d) case final device?) device,
        ],
      );
    } catch (_) {
      return const DriveSyncStatus();
    }
  }
}

/// Cuándo sincroniza sola. Todo son esperas: nada de esto bloquea el arranque
/// ni la reproducción.
class DriveSyncTiming {
  const DriveSyncTiming({
    this.start = const Duration(seconds: 6),
    this.interval = const Duration(minutes: 5),
    this.poll = const Duration(seconds: 45),
    this.quiet = const Duration(seconds: 4),
    this.quietPaused = const Duration(seconds: 2),
    this.quietPlaying = const Duration(seconds: 30),
    this.quietLeaving = const Duration(seconds: 1),
    this.leavingEvery = const Duration(minutes: 2),
    this.retry = const Duration(seconds: 30),
    this.retryMax = const Duration(minutes: 15),
    this.heartbeat = const Duration(hours: 1),
    this.forgetWait = const Duration(seconds: 12),
    this.full = const Duration(minutes: 5),
    this.pauseWindow = const Duration(seconds: 10),
    this.retryAfterMax = const Duration(hours: 1),
  });

  /// Cada cuánto, como mucho, una pasada lo relee todo aunque nadie haya
  /// avisado de un cambio.
  final Duration full;

  /// Tras pausar, cuánto se sigue tratando un guardado como «el de la pausa».
  final Duration pauseWindow;

  /// Lo más que se obedece a un «vuelve a intentarlo dentro de…» de Drive.
  final Duration retryAfterMax;

  /// Cuánto espera «Olvidar este aparato» a la pasada en curso.
  final Duration forgetWait;

  /// Tras abrir la app.
  final Duration start;

  /// La ronda con la app en segundo plano.
  final Duration interval;

  /// La ronda con la app a la vista y sin reproducir: lo que se pausó en otra
  /// tele tiene que estar aquí en menos de un minuto. Sin cambios cuesta una
  /// consulta pequeña: 1.920 al día por aparato si pasara las 24 h abierto.
  final Duration poll;

  /// Tras pausar: el avance sube ya, sin la calma larga del reproductor.
  final Duration quietPaused;

  /// Calma tras un cambio (un favorito, salir de un título) antes de subirlo.
  final Duration quiet;

  /// Lo mismo con el reproductor abierto. Mientras se ve algo, el avance se
  /// guarda cada 20 s y esta espera vuelve a empezar: solo vence al pausar,
  /// al terminar o al salir.
  final Duration quietPlaying;

  /// Con la app ya en segundo plano (INICIO, apagar la TV): cuanto antes.
  final Duration quietLeaving;

  /// En segundo plano y reproduciendo, como mucho una subida cada tanto.
  final Duration leavingEvery;

  /// Primer reintento tras un fallo de red; después se va doblando.
  final Duration retry;
  final Duration retryMax;

  /// Cada cuánto deja constancia de que sigue vivo si no hay nada que subir.
  final Duration heartbeat;
}

/// Sincronización entre aparatos a través del Drive del usuario. Apagada de
/// fábrica: la enciende el usuario en cada aparato.
///
/// Cada aparato escribe UN archivo, el suyo, con lo que tiene y lo que quitó;
/// lee los de los demás y se queda con lo más reciente de cada elemento (ver
/// [SyncRecord]). Como nadie escribe en el archivo de otro no hay conflictos de
/// escritura aunque dos sincronicen a la vez, y una sincronización cortada a
/// medias se completa en la siguiente. Solo se borra en los demás lo que el
/// usuario borró a propósito ([SyncJournal]); que algo falte aquí, o que el
/// archivo de otro esté dañado o sea de una versión posterior, no borra nada
/// en ningún sitio.
///
/// Cuándo corre: poco después de abrir la app, al volver a ella, cada pocos
/// minutos y, sobre todo, poco después de cada cambio (pausar, terminar o
/// salir de un título, tocar un favorito). Si falla la red reintenta con
/// esperas cada vez más largas. El avance va también a Trakt si está
/// vinculado; son destinos distintos y lo que llega de aquí se anuncia como
/// ajeno (`HistoryReceived`) para que Trakt no lo reenvíe.
///
/// El archivo no va cifrado: nunca lleva fuentes, cuentas, PIN ni direcciones
/// (`SourcePrivacy`). Las fuentes se añaden en cada aparato y se reconocen por
/// la huella de su dirección. Tampoco sale lo que esté en una categoría oculta,
/// bloqueada o de adultos, ni nada mientras la app esté cerrada con PIN
/// ([HistorySync]). No exige contraseña de copia: no cifra nada, y pedirla
/// daba una seguridad que no existía.
class DriveSync extends ChangeNotifier with WidgetsBindingObserver {
  DriveSync({
    required this.auth,
    this.store = const DriveSyncStore(),
    List<SyncCollection>? collections,
    Future<DriveDevice> Function()? device,
    this.retryDelay = const Duration(seconds: 1),
    this.timing = const DriveSyncTiming(),
    bool Function()? isBusy,
  })  : collections = collections ?? defaultCollections(),
        _device = device ?? DriveDevice.current,
        _isBusy = isBusy ?? (() => PlayerState.isPlayerActive);

  /// Las marcas van después del historial: su fila ya está puesta.
  static List<SyncCollection> defaultCollections() {
    final history = HistorySync();
    return [
      history,
      HistoryMarksSync(history),
      FavoritesSync(),
      WishlistSync(),
      SettingsSync(),
    ];
  }

  final DriveAuth auth;
  final DriveSyncStore store;
  final List<SyncCollection> collections;
  final Future<DriveDevice> Function() _device;
  final Duration retryDelay;
  final DriveSyncTiming timing;
  final bool Function() _isBusy;

  static const kind = 'sync';

  /// Quien guarda algo más de un aparato (el pase de la red de casa) se
  /// apunta aquí: «Olvidar este aparato» es uno solo. Recibe su id.
  ///
  /// Hoy no se apunta nadie en la app, a propósito: es un enganche para quien
  /// llegue a guardar algo por aparato fuera de Drive. Los pases de la red de
  /// casa (`HubSessions`) se olvidan en su propia pantalla y no se borran
  /// desde aquí. Vacía, «Olvidar este aparato» hace solo lo de Drive
  /// (`test/services/drive/drive_sync_devices_test.dart` prueba el aviso y
  /// `test/screens/groups/group_sensitive_tv_only_test.dart`, que sigue vacía).
  static final List<Future<void> Function(String deviceId)> onForget = [];

  /// Marcas del archivo de cada aparato, además de las de las copias.
  static const syncedKey = 'rensi_synced';
  static const formatKey = 'rensi_sync_v';

  /// Lo que cambia cuando el usuario hace algo que los demás deben ver.
  /// Lo emite el reproductor al pausar, ya con el avance guardado.
  static const pausedEvent = 'playback_paused';

  static const _changeEvents = [
    'history_changed',
    HistoryMarksSync.changedEvent,
    'favorites_changed',
    'tmdb_wishlist_changed',
  ];

  /// Fallos que se arreglan solos: merece la pena reintentar pronto.
  static const _transient = {
    DriveError.offline,
    DriveError.rateLimited,
    DriveError.server,
    DriveError.invalidResponse,
  };

  static const _query =
      "properties has { key='${DriveBackupEntry.kindKey}' and value='$kind' } "
      'and trashed = false';

  /// Diferencias menores son lo que tarda la respuesta, no un reloj mal puesto.
  static const _skewTolerance = Duration(minutes: 2);

  Timer? _timer;
  Timer? _first;
  Timer? _push;
  Timer? _retry;
  final _events = <StreamSubscription<void>>[];
  Future<bool>? _running;
  DriveSyncStatus _status = const DriveSyncStatus();
  bool _loaded = false;
  bool _foreground = true;

  /// Hay un cambio de aquí que aún no ha subido.
  bool _wanted = false;

  /// Algo cambió aquí desde la última pasada entera (o aún no hubo ninguna).
  bool _dirty = true;
  DateTime? _lastFull;
  String _settingsSeen = '';
  DateTime? _pausedAt;

  /// Rondas que se quedaron en la consulta, sin releer nada.
  @visibleForTesting
  int idleRounds = 0;

  /// Hasta cuándo no se molesta a Drive tras un fallo, y por qué.
  DateTime? _backoffUntil;
  DriveError? _backoffFor;

  /// La pasada se dejó para después sin intentarlo.
  bool _deferred = false;

  /// Pidieron subir mientras otra pasada ya había leído: hace falta otra.
  bool _again = false;

  /// Mientras se aplica lo que llega, los avisos de cambio son propios.
  int _applying = 0;
  int _failures = 0;
  DateTime? _lastAttempt;

  /// Lo leído de cada archivo ajeno, para no bajarlo otra vez sin cambios.
  final _cache = <String,
      ({String tag, Map<String, SyncRecords> records, int rejected})>{};

  bool get isRunning => _running != null;
  DriveSyncStatus get status => _status;
  DriveError? get error => _status.error;
  DateTime? get lastAt => _status.lastAt;

  /// Algún aparato usa una versión posterior de la app.
  bool get newerSeen => _status.newer;

  /// Este aparato primero; los demás, del más reciente al más antiguo.
  List<SyncDevice> get devices => _status.devices;

  /// Cuántos reintentos seguidos lleva (0 = el último intento fue bien).
  @visibleForTesting
  int get failures => _failures;

  /// Lee lo que se supo la última vez. Vale llamarla varias veces.
  Future<void> load() async {
    if (_loaded) return;
    final raw = await driveSyncState.read();
    if (_loaded) return;
    _loaded = true;
    if (raw.isNotEmpty) _status = DriveSyncStatus.decode(raw);
    notifyListeners();
  }

  Future<void> _setStatus(DriveSyncStatus next) async {
    _loaded = true;
    _status = next;
    try {
      await driveSyncState.write(next.encode());
    } catch (_) {
      // Se verá hasta cerrar la app; no es motivo para fallar.
    }
  }

  /// Empieza a sincronizar sola. Nunca bloquea el arranque.
  void start() {
    if (_timer != null) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(load());
    unawaited(HistoryOrigin.load());
    _first = Timer(timing.start, () => unawaited(run()));
    _timer = Timer.periodic(timing.poll, (_) => _round());
    for (final name in _changeEvents) {
      _events.add(EventBus().on<dynamic>(name).listen((_) => _changed()));
    }
    _events.add(EventBus().on<dynamic>(pausedEvent).listen((_) => _paused()));
  }

  void stop() {
    if (_timer == null) return;
    WidgetsBinding.instance.removeObserver(this);
    for (final t in [_first, _timer, _push, _retry]) {
      t?.cancel();
    }
    _timer = _first = _push = _retry = null;
    for (final e in _events) {
      unawaited(e.cancel());
    }
    _events.clear();
    _wanted = _again = false;
    _failures = 0;
    _backoffUntil = null;
    _dirty = true;
  }

  bool _disposed = false;

  @override
  void dispose() {
    stop();
    _disposed = true;
    super.dispose();
  }

  /// Una pasada puede terminar cuando ya no queda nadie escuchando.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused) {
      // Lo que quede por subir no espera: puede que apaguen la TV.
      unawaited(run(force: _wanted));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(run());
    }
  }

  /// La ronda: a la vista, cada [DriveSyncTiming.poll]; en segundo plano,
  /// cada [DriveSyncTiming.interval]. Con el reproductor abierto no baja nada
  /// (lo pendiente de subir tiene su propio temporizador).
  void _round() {
    final last = _lastAttempt;
    if (!_foreground &&
        last != null &&
        DateTime.now().difference(last) < timing.interval) {
      return;
    }
    unawaited(run());
  }

  /// Se pausó: lo que esté esperando la calma larga sube ya.
  void _paused() {
    if (_timer == null) return;
    _pausedAt = DateTime.now();
    if (_wanted) _schedule(timing.quietPaused);
  }

  /// Si esta pasada puede quedarse en la consulta: la app escucha los cambios
  /// (si no, no sabría que los hubo), no ha habido ninguno, lo de los demás
  /// es lo que ya se leyó, el archivo propio está subido y hace poco de la
  /// última pasada entera (lo que no avisa —bloquear una categoría, una lista
  /// nueva— se recoge en la siguiente entera).
  Future<bool> _idle(DriveSyncMemory memory, DriveFile? mine, bool mineIsNewer,
      bool news, int now, DriveDevice device) async {
    final last = _lastFull;
    if (_timer == null ||
        _dirty ||
        news ||
        mine == null ||
        mineIsNewer ||
        memory.uploaded.isEmpty ||
        last == null ||
        DateTime.now().difference(last) >= timing.full ||
        !_status.devices.any((d) => d.isThis)) {
      return false;
    }
    // Los ajustes no avisan al cambiar, pero leerlos no cuesta: están en
    // memoria.
    final settings = jsonEncode([
      for (final c in collections)
        if (c is SettingsSync) (await c.read(SyncSources(const []))).items
            .map((k, v) => MapEntry(k, v.data)),
    ]);
    final same = settings == _settingsSeen;
    _settingsSeen = settings;
    if (!same) return false;
    if ((await SyncJournal.read()).isNotEmpty) return false;
    final restoredAt =
        (await RestoreHooks.epoch())?.millisecondsSinceEpoch ?? 0;
    if (restoredAt != memory.restoredAt) return false;
    // Sigue vivo y con su nombre: lo mismo que haría la pasada entera.
    final seen = int.tryParse(mine.properties[syncedKey] ?? '') ?? 0;
    return mine.properties[DriveBackupEntry.deviceNameKey] == device.name &&
        now - seen < timing.heartbeat.inMilliseconds;
  }

  /// Algo cambió en este aparato: se sube cuando pase la calma.
  void _changed() {
    if (_applying > 0 || _timer == null) return;
    _dirty = true;
    _wanted = true;
    final paused = _pausedAt;
    // El guardado de la pausa puede llegar después de su aviso.
    if (paused != null &&
        DateTime.now().difference(paused) < timing.pauseWindow) {
      _schedule(timing.quietPaused);
      return;
    }
    final last = _lastAttempt;
    final leaving = !_foreground &&
        (last == null || DateTime.now().difference(last) >= timing.leavingEvery);
    _schedule(leaving
        ? timing.quietLeaving
        : _isBusy()
            ? timing.quietPlaying
            : timing.quiet);
  }

  void _schedule(Duration delay) {
    _push?.cancel();
    _push = Timer(delay, () => unawaited(run(force: true)));
  }

  /// Al desvincular la cuenta.
  Future<void> forgetLocal() async {
    await _running?.catchError((_) => false);
    _cache.clear();
    await store.clear();
    await driveSyncJournal.remove();
    await driveSyncState.remove();
    await HistoryOrigin.clear();
    await driveSyncSettingsSeen.remove();
    _status = const DriveSyncStatus();
  }

  /// Sincroniza ahora. Devuelve si terminó bien; el motivo queda en [error].
  /// Con [force] no espera a que se cierre el reproductor: es lo que se usa
  /// al pausar o salir, cuando lo que importa es que el avance suba ya.
  Future<bool> run({bool force = false}) {
    final running = _running;
    if (running != null) {
      if (force) _again = true;
      return running;
    }
    // Con el reproductor abierto una ronda no hace nada: tampoco puede
    // llevarse por delante la subida o el reintento que estaban esperando.
    if (!force && _isBusy()) return Future.value(false);
    if (_backingOff(force)) {
      if (force) _wanted = true;
      return Future.value(false);
    }
    final pending = (_push?.isActive ?? false) || (_retry?.isActive ?? false);
    _push?.cancel();
    _retry?.cancel();
    _deferred = false;
    return _running = _guarded(force).then((done) {
      // No llegó a intentarlo (empezó un vídeo, app cerrada con PIN): lo que
      // esperaba subir sigue esperando.
      if (_deferred &&
          _timer != null &&
          (pending || _wanted) &&
          !(_retry?.isActive ?? false) &&
          !(_push?.isActive ?? false)) {
        _schedule(_isBusy() ? timing.quietPlaying : timing.retry);
      }
      return done;
    }).whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        if (_timer != null) _schedule(Duration.zero);
      }
      notifyListeners();
    });
  }

  Future<bool> _guarded(bool force) async {
    if (!await driveSyncEnabled.read()) {
      _wanted = false;
      return false;
    }
    // Con la app cerrada con PIN no sale ni entra nada.
    if (await AppLock.blocksPlayback()) {
      _deferred = true;
      return false;
    }
    final grant = await auth.backupGrant();
    if (grant == null) return false;
    await load();
    _lastAttempt = DateTime.now();
    DriveError error;
    Duration? retryAfter;
    try {
      // Ante «demasiadas peticiones» no se insiste en ráfaga: se espera aquí,
      // con el retroceso de toda la pasada.
      final client = DriveClient(
          auth: auth, grant: grant, retryDelay: retryDelay, patient: false);
      final done = await _sync(client, force);
      if (done == null) {
        _dirty = true;
        _deferred = true;
        return false;
      }
      _failures = 0;
      _backoffUntil = null;
      _wanted = false;
      await _setStatus(DriveSyncStatus(
        lastAt: auth.now(),
        newer: done.newer,
        devices: done.devices,
      ));
      return true;
    } on DriveException catch (e) {
      error = e.error;
      retryAfter = e.retryAfter;
      _dirty = true;
    } catch (e) {
      _dirty = true;
      debugPrint('Drive: sincronización (${e.runtimeType})');
      error = DriveError.invalidResponse;
    }
    await _setStatus(DriveSyncStatus(
      lastAt: _status.lastAt,
      error: error,
      newer: _status.newer,
      devices: _status.devices,
    ));
    _retryLater(error, force, retryAfter);
    return false;
  }

  /// Tras un fallo de red: 30 s, 1 min, 2 min… hasta un cuarto de hora. Lo que
  /// necesita al usuario (volver a conectar, Drive lleno) no se reintenta
  /// deprisa: ya lo dirá la ronda periódica si se arregla.
  void _retryLater(DriveError error, bool force, [Duration? retryAfter]) {
    if (_timer == null || !_transient.contains(error)) return;
    _failures++;
    var delay = timing.retry * (1 << (_failures - 1).clamp(0, 10));
    if (delay > timing.retryMax) delay = timing.retryMax;
    // Si Drive dice cuánto esperar, no se vuelve antes.
    if (retryAfter != null && retryAfter > delay) {
      delay = retryAfter > timing.retryAfterMax
          ? timing.retryAfterMax
          : retryAfter;
    }
    _backoffUntil = DateTime.now().add(delay);
    _backoffFor = error;
    _retry?.cancel();
    _retry = Timer(delay, () {
      _backoffUntil = null;
      unawaited(run(force: force || _wanted));
    });
  }

  /// Hay una espera en curso tras un fallo. La ronda y la vuelta a la app no
  /// la acortan; lo que pide el usuario (pausar, «Actualizar ahora») sí,
  /// salvo que Drive haya dicho que se le está pidiendo demasiado.
  bool _backingOff(bool force) {
    final until = _backoffUntil;
    if (until == null || !DateTime.now().isBefore(until)) return false;
    return !force || _backoffFor == DriveError.rateLimited;
  }

  /// Quita de Drive el archivo de otro aparato (uno que ya no se usa). Lo que
  /// aportó ya está en los demás. Si ese aparato vuelve a sincronizar,
  /// reaparece. Devuelve el motivo si no se pudo.
  Future<DriveError?> removeDevice(String deviceId) async {
    // La pasada en curso puede estar reintentando sin red: no se espera más
    // que un rato. Borrar un archivo ajeno no choca con ella.
    await _running
        ?.catchError((_) => false)
        .timeout(timing.forgetWait, onTimeout: () => false);
    try {
      if ((await _device()).id == deviceId) return DriveError.forbidden;
      final grant = await auth.backupGrant();
      if (grant == null) return DriveError.notConnected;
      final client =
          DriveClient(auth: auth, grant: grant, retryDelay: retryDelay);
      for (final f in await client.listAll(_query, limit: 100)) {
        if (f.properties[DriveBackupEntry.deviceIdKey] != deviceId) continue;
        try {
          await client.delete(f.id);
        } on DriveException catch (e) {
          if (e.error != DriveError.notFound) rethrow;
        }
        _cache.remove(f.id);
      }
      for (final forget in onForget) {
        try {
          await forget(deviceId);
        } catch (_) {
          // Lo de otros no impide olvidarlo aquí.
        }
      }
      await load();
      await _setStatus(DriveSyncStatus(
        lastAt: _status.lastAt,
        error: _status.error,
        newer: _status.devices.any((d) =>
            d.id != deviceId && d.state == SyncDeviceState.newer),
        devices: [
          for (final d in _status.devices)
            if (d.id != deviceId) d,
        ],
      ));
      notifyListeners();
      return null;
    } on DriveException catch (e) {
      return e.error;
    } catch (_) {
      return DriveError.invalidResponse;
    }
  }

  /// Null si se dejó para después: empezó un vídeo mientras se descargaba.
  Future<({bool newer, List<SyncDevice> devices})?> _sync(
      DriveClient client, bool force) async {
    final memory = await store.read();
    final device = await _device();
    final files = await client.listAll(_query, limit: 100);

    // Todas las fechas van en la hora de Google, que es la misma para todos.
    final skew = _skew(client.clockSkew.inMilliseconds, memory.skewMs);
    // Nadie puede haber hecho algo mañana: una fecha así ganaría siempre.
    final latest = auth.now().millisecondsSinceEpoch +
        skew +
        const Duration(days: 1).inMilliseconds;
    DateTime? local(int shared) => shared <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(shared - skew);

    // Pasada forzada con el reproductor abierto (pausar, salir de un título):
    // solo sube. No descarga ni aplica lo ajeno hasta que se cierre; cuenta
    // con lo que ya tenía leído de los demás.
    final uploadOnly = force && _isBusy();
    // Algo de los demás cambió desde la última pasada.
    var news = false;
    final others = <Map<String, SyncRecords>>[];
    final otherNames = <String>[];
    final otherIds = <String>[];
    final seenDevices = <String, SyncDevice>{};
    final mines = <DriveFile>[];
    final alive = <String>{};
    var newer = false;
    for (final f in files) {
      final owner = f.properties[DriveBackupEntry.deviceIdKey] ?? '';
      if (owner == device.id) {
        mines.add(f);
        continue;
      }
      alive.add(f.id);
      var state = SyncDeviceState.ok;
      var items = 0;
      if (_formatOf(f) > _format) {
        state = SyncDeviceState.newer;
      } else {
        try {
          final tag = '${f.md5}|${f.size}|'
              '${f.modified?.microsecondsSinceEpoch}';
          var cached = _cache[f.id];
          if (!uploadOnly && (cached == null || cached.tag != tag)) {
            news = true;
            // Ningún archivo legítimo se acerca a este tamaño.
            if (f.size > _maxFileBytes) {
              throw const FormatException('sync: demasiado grande');
            }
            var rejected = 0;
            final records = _parse(await client.download(f.id),
                latest: latest, rejected: () => rejected++);
            cached = (tag: tag, records: records, rejected: rejected);
            _cache[f.id] = cached;
          }
          // Registros sueltos que no se entienden: se saltan, lo demás vale
          // y el aparato queda señalado.
          if (cached != null) {
            if (cached.rejected > 0) state = SyncDeviceState.damaged;
            others.add(cached.records);
            otherNames
                .add(f.properties[DriveBackupEntry.deviceNameKey] ?? '');
            otherIds.add(owner);
            items = _count(cached.records);
          }
        } on _NewerFormat {
          state = SyncDeviceState.newer;
        } on FormatException {
          // Dañado: se ignora solo ese aparato.
          state = SyncDeviceState.damaged;
        } on DriveException catch (e) {
          // Lo quitaron mientras se leía la lista.
          if (e.error != DriveError.notFound) rethrow;
          continue;
        }
      }
      if (state == SyncDeviceState.newer) newer = true;
      final at = local(int.tryParse(f.properties[syncedKey] ?? '') ?? 0) ??
          f.modified;
      final known = seenDevices[owner];
      // Dos archivos del mismo aparato: cuenta el más reciente.
      if (known != null &&
          (known.at ?? DateTime(0)).isAfter(at ?? DateTime(0))) {
        continue;
      }
      seenDevices[owner] = SyncDevice(
        id: owner,
        name: f.properties[DriveBackupEntry.deviceNameKey] ?? '',
        at: at,
        items: items,
        state: state,
      );
    }
    final before = _cache.length;
    _cache.removeWhere((id, _) => !alive.contains(id));
    if (_cache.length != before) news = true;

    // Un solo archivo por aparato: si una subida repetida dejó dos, queda el
    // último y el otro se retira.
    mines.sort((a, b) => (b.modified ?? DateTime(0))
        .compareTo(a.modified ?? DateTime(0)));
    final mine = mines.isEmpty ? null : mines.first;
    for (final extra in mines.skip(1)) {
      try {
        await client.delete(extra.id);
      } on DriveException {
        // Se intentará la próxima vez.
      }
    }
    // Lo escribió aquí una versión posterior (se volvió a una anterior): no
    // se pisa con un formato que los demás ya no esperan.
    final mineIsNewer = mine != null && _formatOf(mine) > _format;
    if (mineIsNewer) newer = true;

    if (!force && _isBusy()) return null;

    final now = auth.now().millisecondsSinceEpoch + skew;
    // Ronda en reposo: nada cambió aquí ni en los demás. No se relee el
    // historial ni los favoritos ni se recalcula nada; basta la consulta.
    if (await _idle(memory, mine, mineIsNewer, news, now, device)) {
      idleRounds++;
      return (
        newer: newer,
        devices: [
          for (final d in _status.devices)
            if (d.isThis)
              SyncDevice(
                id: d.id,
                name: d.name,
                at: auth.now(),
                items: d.items,
                isThis: true,
                state: d.state,
              ),
          ...seenDevices.values.toList()
            ..sort((a, b) =>
                (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0))),
        ],
      );
    }
    // Con el reproductor abierto no se aplica lo ajeno: queda por hacer.
    _dirty = uploadOnly;
    _lastFull = DateTime.now();
    final removals = await SyncJournal.read();
    // Queda anotada en el aparato aunque la app muriera al restaurar.
    final restoredAt =
        (await RestoreHooks.epoch())?.millisecondsSinceEpoch ?? 0;
    final restored = restoredAt != memory.restoredAt;

    final sources = await SyncSources.load(skewMs: skew, now: now);
    // Lo recordado con la huella antigua de una fuente vale para la de ahora.
    final knownSources = {
      for (final e in memory.sources.entries) sources.current(e.key): e.value,
    };
    final after = {...memory.collections};
    for (final c in collections) {
      final previous =
          _canonicalMemory(c, memory.collections[c.name], sources);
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
        // Solo al sumarse (o al ampliarse lo que la colección abarca) lo que
        // se ve por primera vez es «lo que ya había». Después, una clave
        // nueva es un cambio del usuario y lleva su fecha.
        firstSeenAt: memory.collections.containsKey(c.name) &&
                memory.scopes[c.name] == c.scope
            ? null
            : c.firstSeenAt,
        same: c.same,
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
                  (sources.ids[source] != knownSources[source]));
        },
      );
      final theirs = [
        for (final o in others) _canonical(c, o[c.name] ?? const {}, sources),
      ];
      final merged = withoutOldTombstones(
          mergeRecords([seen.records, ...theirs]), theirs, now);
      final kept = <String>{};
      final changes = changesToApply(
        merged: merged,
        local: seen,
        current: contents.items,
        returns: c.returns,
        same: c.same,
        firstSeenAt: c.firstSeenAt,
        kept: kept,
      );
      var applied = const <String>{};
      if (changes.isNotEmpty && !uploadOnly) {
        // Lo que se pone aquí no es un cambio de este aparato: no debe
        // provocar otra subida.
        _applying++;
        c.origins = {
          for (final MapEntry(:key, value: r) in changes.entries)
            if (r.isAlive)
              for (var i = 0; i < theirs.length; i++)
                if (theirs[i][key] case final t?
                    when t.data != null && t.at == r.at)
                  key: otherNames[i],
        };
        c.rejected.clear();
        try {
          applied =
              await SyncJournal.silenced(() => c.apply(changes, sources));
          if (applied.isNotEmpty) c.announce();
          // Un registro que no se entiende se salta, él solo, y se apunta a
          // su aparato: lo demás de ese archivo y de los otros sigue su curso.
          for (final key in c.rejected) {
            for (var i = 0; i < theirs.length; i++) {
              if (!theirs[i].containsKey(key)) continue;
              final d = seenDevices[otherIds[i]];
              if (d == null || d.state != SyncDeviceState.ok) continue;
              debugPrint('Drive: un registro de ${c.name} de otro aparato '
                  'no se entiende y se salta');
              seenDevices[d.id] = SyncDevice(
                id: d.id,
                name: d.name,
                at: d.at,
                items: d.items,
                state: SyncDeviceState.damaged,
              );
            }
          }
        } finally {
          c.origins = const {};
          // Los avisos se reparten después de este turno.
          Timer.run(() => _applying--);
        }
      }
      after[c.name] = memoryAfter(
        merged: merged,
        local: seen,
        // Lo que no se aplica (empate de primera vez, reproductor abierto)
        // consta como no puesto: aquí sigue mandando lo de aquí.
        changes: {
          ...changes,
          for (final k in kept) k: merged[k]!,
        },
        applied: applied,
      );
    }

    // Se guarda antes de subir: si la subida falla, lo aplicado no debe
    // parecer mañana un cambio hecho aquí.
    final next = DriveSyncMemory(
      collections: after,
      sources: {...knownSources, ...sources.ids},
      restoredAt: restoredAt,
      uploaded: mine == null ? '' : memory.uploaded,
      skewMs: skew,
      scopes: {for (final c in collections) c.name: c.scope},
    );
    await store.write(next);
    for (final c in collections) {
      await c.committed();
    }
    await SyncJournal.forget(removals);

    final published = {
      for (final c in collections)
        c.name: _published(
          c,
          after[c.name]!.records,
          sources,
          // Sin haber aplicado nada (reproductor abierto) no se sabe qué de
          // lo pendiente está retenido por privacidad: la lista de retenidos
          // se rehace al aplicar y no sobrevive a un reinicio. No se publica
          // nada de lo que este aparato no tiene puesto.
          skip: uploadOnly ? after[c.name]!.pending : const {},
        ),
    };
    final result = (
      newer: newer,
      devices: [
        SyncDevice(
          id: device.id,
          name: device.name,
          at: auth.now(),
          items: _count(published),
          isThis: true,
          state: mineIsNewer ? SyncDeviceState.newer : SyncDeviceState.ok,
        ),
        ...seenDevices.values.toList()
          ..sort((a, b) =>
              (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0))),
      ],
    );
    if (mineIsNewer) return result;

    final records = jsonEncode({
      for (final e in published.entries)
        e.key: DriveSyncMemory.encode(e.value),
    });
    final hash = md5.convert(utf8.encode(records)).toString();
    final marks = {
      DriveBackupEntry.deviceNameKey: device.name,
      formatKey: '$_format',
      syncedKey: '$now',
    };
    if (mine != null && hash == memory.uploaded) {
      // Nada que subir. De vez en cuando, y si cambió el nombre, deja
      // constancia en las marcas: así los demás ven que este sigue vivo.
      final last = int.tryParse(mine.properties[syncedKey] ?? '') ?? 0;
      if (mine.properties[DriveBackupEntry.deviceNameKey] != device.name ||
          now - last >= timing.heartbeat.inMilliseconds) {
        await client.setProperties(mine.id, marks);
      }
      return result;
    }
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
          ...marks,
        },
      );
    } else {
      await client.replace(mine.id, bytes, 'application/json',
          properties: marks);
    }
    await store.write(next.withUploaded(hash));
    return result;
  }

  /// Pasa a la huella de ahora lo escrito con la antigua. Si un elemento
  /// está con las dos, se funden: es el mismo.
  static SyncRecords _canonical(
      SyncCollection c, SyncRecords records, SyncSources sources) {
    final out = <String, SyncRecord>{};
    records.forEach((key, r) {
      final k = c.canonical(key, sources);
      final had = out[k];
      out[k] = had == null ? r : mergeRecord(had, r);
    });
    return out;
  }

  static SyncMemory _canonicalMemory(
      SyncCollection c, SyncMemory? memory, SyncSources sources) {
    if (memory == null) return const SyncMemory();
    final ignored = <String, int>{};
    memory.ignored.forEach((key, at) {
      final k = c.canonical(key, sources);
      ignored[k] = max(at, ignored[k] ?? 0);
    });
    return SyncMemory(
      records: _canonical(c, memory.records, sources),
      ignored: ignored,
      pending: {for (final k in memory.pending) c.canonical(k, sources)},
    );
  }

  static int _formatOf(DriveFile f) =>
      int.tryParse(f.properties[formatKey] ?? '') ?? _format;

  /// Títulos vivos: ni los ajustes ni las marcas de una fila cuentan.
  static int _count(Map<String, SyncRecords> all) {
    var n = 0;
    all.forEach((name, records) {
      if (name == 'settings' ||
          name == HistoryMarksSync.collection) {
        return;
      }
      for (final r in records.values) {
        if (r.isAlive) n++;
      }
    });
    return n;
  }

  /// Lo que se sube, siempre en el mismo orden: el mismo contenido en otro
  /// orden no es un cambio.
  static SyncRecords _published(
      SyncCollection c, SyncRecords records, SyncSources sources,
      {Set<String> skip = const {}}) {
    var keys = [
      for (final k in records.keys)
        if (c.belongs(k, sources) &&
            !c.withheld.contains(k) &&
            !skip.contains(k))
          k,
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

  static const _format = 4;

  static const _maxFileBytes = 16 * 1024 * 1024;

  static Map<String, SyncRecords> _parse(Uint8List bytes,
      {int? latest, void Function()? rejected}) {
    if (bytes.length > _maxFileBytes) {
      throw const FormatException('sync: demasiado grande');
    }
    final Object? j;
    try {
      j = jsonDecode(utf8.decode(bytes));
    } on Error {
      // Anidado hasta agotar la pila: no es un archivo nuestro.
      throw const FormatException('sync');
    }
    if (j is! Map) throw const FormatException('sync');
    final v = j['v'];
    if (v is int && v > _format) throw const _NewerFormat();
    if (v != _format || j['records'] is! Map) {
      throw const FormatException('sync');
    }
    return {
      for (final e in (j['records'] as Map).entries)
        '${e.key}': DriveSyncMemory.decode(e.value,
            latest: latest, rejected: rejected),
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

/// El archivo es de una versión posterior de la app.
class _NewerFormat extends FormatException {
  const _NewerFormat() : super('sync: formato posterior');
}
