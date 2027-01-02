// Retroceso en directo de UN canal abierto: pone la caché de mpv en disco,
// vigila cuánto ocupa, libera lo viejo y mueve la imagen dentro de lo guardado.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

import 'hole_punch.dart';
import 'live_shift.dart';
import 'live_store.dart';

/// Lo que la sesión necesita del motor; las pruebas ponen uno de mentira.
abstract class LiveShiftEngine {
  Future<String> option(String name);
  Future<void> setOption(String name, String value);
  Future<void> seek(double seconds);
  Future<void> play();

  /// Reabre el canal en el directo (archivo de caché nuevo).
  void reopen();
}

class MpvLiveShiftEngine implements LiveShiftEngine {
  MpvLiveShiftEngine(this.player, {required this.onReopen});
  final Player player;
  final VoidCallback onReopen;

  @override
  Future<String> option(String name) => MpvProperties.read(player, name);

  @override
  Future<void> setOption(String name, String value) =>
      MpvProperties.write(player, name, value);

  @override
  Future<void> seek(double seconds) async {
    final platform = player.platform;
    if (platform is! NativePlayer || platform.disposed) return;
    await platform.command(['seek', seconds.toStringAsFixed(3), 'absolute']);
  }

  @override
  Future<void> play() => player.play();

  @override
  void reopen() => onReopen();
}

/// Avisos que la pantalla enseña una vez.
enum LiveShiftNotice {
  /// No cabe en el almacenamiento: solo queda lo que el motor tiene en memoria.
  noSpace,

  /// En pausa se llenó lo guardado: ya no se recibe más hasta seguir.
  pauseLimit,

  /// Hubo que empezar de cero lo guardado.
  restarted,

  /// En un almacenamiento que no devuelve trozos (USB en FAT32 o exFAT) el
  /// archivo llegó a su tope: lo guardado empieza de nuevo.
  rotated,

  /// El volumen donde se guardaba se sacó o dejó de escribir: el canal sigue,
  /// con lo poco que el motor tiene en memoria.
  storageLost,

  /// El volumen escribe demasiado despacio para un canal: no se usa.
  storageSlow,

  /// Se pidió el USB y su primera medida salió lenta: se está volviendo a
  /// medir, y mientras tanto este canal solo tiene lo del motor en memoria.
  storageChecking,

  /// Se eligió «Almacenamiento USB» y no hay ninguno conectado: el retroceso
  /// se guarda, entero, en la memoria de la app.
  usbMissing,
}

/// Espacio libre en [path], o null si no se sabe.
Future<int?> liveShiftFreeBytes(String path) async {
  // La app de pruebas puede fingir poco sitio; en la real esto no existe.
  if (kRensiQa) {
    try {
      final mb = await qaFreeMb.read();
      if (mb >= 0) return mb * 1024 * 1024;
    } catch (_) {}
  }
  if (Platform.isAndroid) {
    try {
      final free = await SystemBridge.instance.freeBytes(path);
      if (free != null) return free;
    } catch (_) {}
  }
  try {
    final r = await Process.run('df', ['-Pk', path])
        .timeout(const Duration(seconds: 3));
    final m =
        RegExp(r'\s\d+\s+\d+\s+(\d+)\s+\d+%').firstMatch('${r.stdout}');
    return m == null ? null : int.parse(m[1]!) * 1024;
  } catch (_) {
    return null;
  }
}

class LiveShiftSession {
  LiveShiftSession({
    required this.engine,
    required this.minutes,
    required Directory this.directory,
    required int budgetBytes,
    DateTime Function()? clock,
    Future<int?> Function(String path)? freeSpace,
    Future<bool> Function(String path, int offset, int length)? punch,
    this.onNotice,
    this.volume,
    this.holes = true,
    this.reserveBytes = kLiveShiftReserveBytes,
  })  : _punchOverride = punch,
        _now = clock ?? DateTime.now,
        _freeSpace = freeSpace ?? liveShiftFreeBytes,
        _puncher = punch == null && holes ? HolePuncher() : null,
        trimmer = LiveShiftTrimmer(
            window: Duration(minutes: minutes),
            budgetBytes: budgetBytes,
            holes: holes) {
    // En una unidad extraíble, Android avisa antes de desmontarla.
    if (volume != null) LiveStore.watchEject(_ejected);
  }

  /// Sin archivo: lo poco que el motor ya guarda en memoria de lo visto.
  LiveShiftSession.memory({
    required this.engine,
    required this.minutes,
    DateTime Function()? clock,
    this.onNotice,
  })  : directory = null,
        volume = null,
        holes = true,
        reserveBytes = kLiveShiftReserveBytes,
        _punchOverride = null,
        _puncher = null,
        _now = clock ?? DateTime.now,
        _freeSpace = liveShiftFreeBytes,
        trimmer = LiveShiftTrimmer(
            window: Duration(minutes: minutes), budgetBytes: 0);

  static const folder = LiveStore.shiftFolder;

  /// En pruebas, otra carpeta.
  @visibleForTesting
  static Future<Directory> Function()? directoryOverride;

  /// En pruebas, lo libre que se finge (para el modo sin sitio).
  @visibleForTesting
  static Future<int?> Function(String path)? freeSpaceOverride;

  static Future<Directory> _root() async {
    if (directoryOverride case final d?) return d();
    final cache = await getApplicationCacheDirectory();
    return Directory('${cache.path}/$folder');
  }

  /// Carpetas de las sesiones abiertas en este proceso: no se barren.
  static final Set<String> _live = {};
  static int _serial = 0;

  /// Borra lo que quedara de sesiones que ya no existen (un cierre brusco no
  /// limpia). Las de reproductores abiertos ahora no se tocan.
  ///
  /// En TODOS los volúmenes montados: la memoria de la app y la carpeta de la
  /// app en cada USB (también uno que se enchufó después con restos de otra
  /// sesión).
  ///
  /// [usb] falso (al abrir un canal con «Memoria interna» elegida): solo la
  /// memoria de la app, sin preguntar siquiera qué hay enchufado.
  static Future<void> sweep({bool usb = true}) async {
    List<Directory> roots;
    try {
      roots = await LiveStore.shiftRoots(await _root(), usb: usb);
    } catch (_) {
      return;
    }
    // Sin llamadas que paren la pantalla: un USB puede tardar o atascarse.
    Future<void> clean(Directory root) async {
      try {
        if (!await root.exists()) return;
        await for (final f in root.list()) {
          if (_live.contains(f.path)) continue;
          // Una sonda de velocidad que se está escribiendo ahora mismo.
          if (LiveStore.probeInFlight(f.path)) continue;
          try {
            await f.delete(recursive: true);
          } catch (_) {}
        }
      } catch (_) {}
    }

    for (final root in roots) {
      await clean(root)
          .timeout(const Duration(seconds: 5), onTimeout: () {});
    }
  }

  static Future<StorePref> _pref() async {
    try {
      return StorePref.parse(await storePlace.read());
    } catch (_) {
      return StorePref.auto;
    }
  }

  static Future<StoreTarget> _resolve({
    required int minutes,
    StorePref? pref,
    Future<int?> Function(String path)? freeSpace,
    Future<bool> Function(Directory root)? canPunch,
  }) async =>
      LiveStore.resolve(
        pref: pref ?? await _pref(),
        minutes: minutes,
        internalRoot: await _root(),
        freeSpace: freeSpace ?? freeSpaceOverride ?? liveShiftFreeBytes,
        canPunch: canPunch ?? _probePunch,
      );

  /// Como arrancar la app de nuevo tras un cierre a la fuerza: nadie recuerda
  /// qué carpetas eran suyas.
  @visibleForTesting
  static void debugForgetLive() => _live.clear();

  /// ¿Sabe este almacenamiento devolver trozos de un archivo? Se prueba una
  /// vez por carpeta con un archivo pequeño: sin eso el archivo del retroceso
  /// solo crecería.
  static final Map<String, bool> _canPunch = {};
  static Future<bool> _probePunch(Directory root) async {
    if (_canPunch[root.path] case final known?) return known;
    final probe = File('${root.path}/.prueba');
    final puncher = HolePuncher();
    try {
      probe.writeAsBytesSync(List.filled(64 * 1024, 1), flush: true);
      return _canPunch[root.path] =
          await puncher.punch(probe.path, 0, 32 * 1024);
    } catch (_) {
      // También el fallo se recuerda: no se repite la prueba en cada canal.
      return _canPunch[root.path] = false;
    } finally {
      puncher.close();
      try {
        probe.deleteSync();
      } catch (_) {}
    }
  }

  /// Al arrancar la app: barre los restos y deja dicho en [liveShiftLimit] si
  /// con [minutes] encendido cabría, para que Ajustes lo cuente sin abrir un
  /// canal.
  static Future<void> startUp({
    required int minutes,
    Future<int?> Function(String path)? freeSpace,
    StorePref? pref,
  }) async {
    await sweep();
    if (minutes <= 0) return;
    try {
      // Elige volumen (y mide el USB una vez): Ajustes ya sabe dónde se
      // guardará y por qué.
      final target = await _resolve(
          minutes: minutes, pref: pref, freeSpace: freeSpace);
      liveShiftLimit.value = target.limit;
    } catch (_) {}
  }

  /// Desde Ajustes, al cambiar dónde guardar o cuánto: vuelve a mirar.
  static Future<void> refresh({required int minutes, StorePref? pref}) async {
    if (minutes <= 0) return;
    try {
      LiveStore.forget();
      final target = await _resolve(minutes: minutes, pref: pref);
      liveShiftLimit.value = target.limit;
    } catch (_) {}
  }

  /// Prepara el retroceso de [minutes] minutos. Si no hay sitio en el
  /// almacenamiento (o no sabe devolver trozos), el canal se ve igual y solo
  /// se puede retroceder lo que el motor tiene en memoria: se dice por
  /// [onNotice] y queda en [liveShiftLimit]. Null con el ajuste apagado.
  static Future<LiveShiftSession?> open({
    required LiveShiftEngine engine,
    required int minutes,
    void Function(LiveShiftNotice notice)? onNotice,
    Future<int?> Function(String path)? freeSpace,
    Future<bool> Function(Directory root)? canPunch,
    StorePref? pref,
  }) async {
    if (minutes <= 0) return null;
    try {
      final place = pref ?? await _pref();
      await sweep(usb: place != StorePref.internal);
      // En qué volumen: el USB o la memoria de la app, según el ajuste.
      final target = await _resolve(
          minutes: minutes,
          pref: place,
          freeSpace: freeSpace,
          canPunch: canPunch);
      liveShiftLimit.value = target.limit;
      // Con una sola sonda lenta aún no se dice nada: se está volviendo a
      // medir, y lo normal es que el canal siguiente ya use el USB.
      if (!target.provisional &&
          (target.why == StoreWhy.usbSlow || target.why == StoreWhy.slow)) {
        onNotice?.call(LiveShiftNotice.storageSlow);
      }
      if (place == StorePref.usb &&
          target.kind == StoreKind.internal &&
          target.why == StoreWhy.noUsb) {
        // No es donde se pidió: se dice (el retroceso está entero).
        onNotice?.call(LiveShiftNotice.usbMissing);
      }
      if (target.kind == StoreKind.memory) {
        // Se queda en un minuto: siempre se dice por qué (una vez).
        final notice = switch (target.why) {
          _ when target.limit == LiveShiftLimit.noSpace =>
            LiveShiftNotice.noSpace,
          // «Lento» todavía sin confirmar: que no se quede en un minuto sin
          // decir por qué.
          _ when target.provisional => LiveShiftNotice.storageChecking,
          // Se pidió el USB a propósito y no lo hay, falló o está lleno.
          StoreWhy.usbSmall when place == StorePref.usb =>
            LiveShiftNotice.noSpace,
          StoreWhy.noUsb || StoreWhy.usbFailed when place == StorePref.usb =>
            LiveShiftNotice.storageLost,
          _ => null,
        };
        if (notice != null) onNotice?.call(notice);
        return LiveShiftSession.memory(
            engine: engine, minutes: minutes, onNotice: onNotice);
      }
      // Un archivo de caché por sesión: dos reproductores no se pisan.
      final dir = Directory('${target.root!.path}/s${pid}_${_serial++}');
      _live.add(dir.path);
      try {
        await dir.create(recursive: true).timeout(const Duration(seconds: 3));
      } catch (_) {
        // El volumen se fue entre elegirlo y usarlo: este canal, en memoria.
        _live.remove(dir.path);
        LiveStore.markFailed(target.volumeId);
        return LiveShiftSession.memory(
            engine: engine, minutes: minutes, onNotice: onNotice);
      }
      return LiveShiftSession(
        engine: engine,
        minutes: minutes,
        directory: dir,
        budgetBytes: target.budget!,
        freeSpace: freeSpace ?? freeSpaceOverride,
        onNotice: onNotice,
        volume: target.volume,
        holes: target.holes,
        reserveBytes: target.reserve,
      );
    } catch (_) {
      return null;
    }
  }

  static void _deleteDir(Directory dir) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  final LiveShiftEngine engine;
  final int minutes;

  /// Carpeta del archivo de caché; null = se guarda en memoria.
  final Directory? directory;

  /// La unidad USB donde está [directory]; null = la memoria de la app.
  final StoreVolume? volume;

  /// El volumen devuelve trozos de un archivo. Si no (FAT32, exFAT), el
  /// archivo crece hasta el tope y entonces se empieza uno nuevo.
  final bool holes;

  /// Lo libre que nunca se toca en ese volumen.
  final int reserveBytes;

  String get _volumeId => volume?.id ?? StoreVolume.internalId;
  final LiveShiftTrimmer trimmer;
  final DateTime Function() _now;
  final Future<int?> Function(String path) _freeSpace;
  final HolePuncher? _puncher;
  final Future<bool> Function(String path, int offset, int length)? _punchOverride;
  Future<bool> _punch(String path, int offset, int length) =>
      (_punchOverride ?? _puncher!.punch)(path, offset, length);
  final void Function(LiveShiftNotice notice)? onNotice;

  /// Null mientras no hay nada guardado (o si se quedó sin sitio).
  final ValueNotifier<LiveShift?> state = ValueNotifier(null);

  Duration get window => Duration(minutes: minutes);

  static const _tick = Duration(seconds: 1);
  static const _optionNames = [
    'cache-on-disk',
    'demuxer-cache-dir',
    'demuxer-cache-unlink-files',
    'demuxer-max-bytes',
    'demuxer-max-back-bytes',
    'demuxer-donate-buffer',
    'cache-secs',
    'demuxer-seekable-cache',
  ];

  Timer? _timer;
  bool _disposed = false;
  bool _exhausted = false;
  bool _busy = false;
  final Map<String, String> _before = {};

  // Seguimiento del borde.
  bool _following = true;
  double? _baseLag;
  double? _cacheEnd;
  double? _rangeStart;
  int _ticks = 0;
  int _overFor = 0;
  DateTime? _restartedAt;
  DateTime? _holdUntil;

  /// Se quedó sin sitio con el canal abierto: sigue, guardando en memoria.
  bool get exhausted => _exhausted;

  /// No hay archivo: solo lo que el motor tiene en memoria.
  bool get inMemory => directory == null || _exhausted;

  /// Marca de tiempo de lo más antiguo que se puede ver (para grabar desde ahí).
  double? get oldestPts {
    final end = _cacheEnd;
    final s = state.value;
    if (end == null || s == null) return null;
    final oldest = end - (_baseLag ?? 0) - s.available.inMilliseconds / 1000;
    return math.max(_rangeStart ?? end, oldest);
  }

  /// Antes de abrir el canal (y en cada reapertura): la caché, a disco.
  Future<void> applyOptions() async {
    if (_disposed) return;
    if (inMemory) {
      await _restoreOptions();
      if (directory == null) _resetTracking();
      _timer ??= Timer.periodic(_tick, (_) => unawaited(tick()));
      return;
    }
    final dir = directory!;
    try {
      if (_before.isEmpty) {
        for (final name in _optionNames) {
          _before[name] = await engine.option(name);
        }
      }
      // Qué opciones son: lo decide [LiveBuffer], como todo el directo.
      final options = LiveBuffer.cacheOptions(
        seconds: LiveBuffer.current,
        rewind: LiveRewindCache(
          directory: dir.path,
          keepSeconds: _readAhead,
          indexBytes: _indexCap(minutes * 60 * 24 * 1024),
        ),
      );
      await Future.wait([
        for (final name in _optionNames)
          if (options[name] case final value?) engine.setOption(name, value),
      ]);
    } catch (_) {}
    _resetTracking();
    _timer ??= Timer.periodic(_tick, (_) => unawaited(tick()));
  }

  /// En memoria: se salta dentro de lo que el motor ya guarda de lo visto.
  /// Con 15 s de colchón eso es lo de siempre (32 MiB); con 30 o 60 s no se
  /// guardaba nada, y se pone la mitad.
  Map<String, String> get _memoryExtras => {
        'demuxer-seekable-cache': 'yes',
        if (LiveBuffer.paced(LiveBuffer.current)) ...{
          'demuxer-max-back-bytes': '16MiB',
          // Que siga recibiendo mientras se ve lo de hace un rato.
          'cache-secs':
              '${LiveBuffer.current + LiveBuffer.readaheadMargin + liveShiftMemoryWindow.inSeconds}',
        },
      };

  Future<void> _restoreOptions() async {
    try {
      // Nunca hubo archivo: la caché es la que ya puso el reproductor (con su
      // tope si el vídeo va por el plano) y no se toca.
      if (directory == null) {
        await Future.wait([
          for (final e in _memoryExtras.entries)
            engine.setOption(e.key, e.value),
        ]);
        return;
      }
      // Lo del directo sin retroceso, según [LiveBuffer]; lo que él no fija
      // (carpeta, `cache-secs`…), como estaba antes de tocarlo.
      final off = LiveBuffer.cacheOptions(seconds: LiveBuffer.current);
      final plane = LiveBuffer.forwardBytes(LiveBuffer.current, plane: true);
      final options = {
        for (final e in _before.entries)
          if (e.value.isNotEmpty) e.key: e.value,
        for (final name in _optionNames)
          if (off[name] case final value?) name: value,
        // No se sabe desde aquí si el vídeo va por el plano (TV de 32 bits):
        // el tope menor vale para los dos casos.
        'demuxer-max-bytes': '${plane ~/ (1024 * 1024)}MiB',
        ..._memoryExtras,
      };
      await Future.wait([
        for (final e in options.entries) engine.setOption(e.key, e.value),
      ]);
    } catch (_) {}
  }

  int get _readAhead => minutes * 60 + 60;
  bool _readingStopped = false;
  bool _limitTold = false;

  static int _indexCap(int bytes) =>
      bytes.clamp(16 * 1024 * 1024, 256 * 1024 * 1024);

  void _resetTracking({bool keepFile = false}) {
    if (!keepFile) trimmer.reset();
    _following = true;
    _baseLag = null;
    _cacheEnd = null;
    _rangeStart = null;
    _overFor = 0;
    _grownAt = null;
    _fileSeen = 0;
    state.value = null;
  }

  File? _cacheFile() {
    try {
      File? best;
      for (final f in directory!.listSync()) {
        if (f is! File || !f.path.endsWith('.dat')) continue;
        if (best == null ||
            f.lastModifiedSync().isAfter(best.lastModifiedSync())) {
          best = f;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  /// Un paso del vigilante. Público para las pruebas.
  Future<void> tick() async {
    if (_disposed) return;
    if (_busy) {
      // El motor lleva segundos sin contestar con la caché en un USB: lo más
      // probable es que esté parado ESCRIBIENDO (mpv escribe su caché en el
      // hilo que lee el canal). No se le puede interrumpir, pero sí dejar
      // dicho que, en cuanto vuelva, siga sin ese volumen.
      if (volume != null && !inMemory && ++_stuckTicks == stuckSeconds) {
        unawaited(_lost('atasco'));
      }
      return;
    }
    _stuckTicks = 0;
    _busy = true;
    try {
      if (directory == null) {
        await _memoryStep();
      } else if (_exhausted) {
        await _guardExhausted();
        // Hasta que el motor no suelte su archivo, lo que cuenta no vale.
        if (_cleanOpen && !_disposed) await _memoryStep();
      } else {
        await _step();
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  /// Sin sitio: la caché vuelve a memoria, se reabre el canal y se borra el
  /// archivo. El orden importa: mpv decide dónde guarda AL ABRIR.
  Future<void> _exhaust({bool lost = false}) async {
    _exhausted = true;
    _exhaustedTicks = 0;
    state.value = null;
    if (!lost) {
      liveShiftLimit.value = LiveShiftLimit.noSpace;
      storeLog({
        'sin_sitio': volume == null ? 'interna' : 'usb',
        'archivoMB': trimmer.fileLength ~/ (1024 * 1024),
        'topeMB': trimmer.budgetBytes ~/ (1024 * 1024),
      });
    }
    onNotice?.call(
        lost ? LiveShiftNotice.storageLost : LiveShiftNotice.noSpace);
    await _restoreOptions();
    if (_disposed) return;
    engine.reopen();
  }

  bool _lostStorage = false;
  int _stuckTicks = 0;

  /// Segundos sin respuesta del motor para dar el USB por atascado.
  static const stuckSeconds = 8;

  /// El volumen se sacó, se va a desmontar o dejó de escribir: el canal sigue
  /// viéndose, guardando en memoria, y ese volumen no se vuelve a usar hasta
  /// que se ponga de nuevo. Lo primero es que el motor suelte su archivo.
  Future<void> _lost(String cause) async {
    if (_disposed || _exhausted) return;
    _lostStorage = true;
    // Si se fue (expulsado, arrancado), vale en cuanto vuelva; si falló
    // estando puesto, no se insiste en un buen rato.
    final gone = cause == 'ausente' || cause.startsWith('expulsion');
    LiveStore.markFailed(_volumeId,
        hold: gone ? LiveStore.ejectHold : LiveStore.quarantine);
    storeLog({
      'perdido': cause,
      'sitio': volume == null ? 'interna' : 'usb',
      'archivoMB': trimmer.fileLength ~/ (1024 * 1024),
    });
    await _exhaust(lost: true);
    // mpv suelta su archivo al reabrir; si el volumen sigue ahí unos segundos
    // (Android avisa antes de desmontar), se borra. Sin esperar ni insistir:
    // lo que quede se barre cuando el volumen vuelva.
    for (final after in const [1, 3]) {
      Timer(Duration(seconds: after), _dropFiles);
    }
  }

  void _dropFiles() {
    final dir = directory;
    if (dir == null) return;
    unawaited(() async {
      try {
        await for (final f in dir.list()) {
          if (f is File) await f.delete();
        }
      } catch (_) {}
    }()
        .timeout(const Duration(seconds: 2), onTimeout: () {}));
  }

  void _ejected(String cause) => unawaited(_lost('expulsion-$cause'));

  /// Por debajo de esto, un archivo que deja de crecer no es un límite del
  /// sistema de archivos (4 GB en FAT32): es que el volumen falla.
  @visibleForTesting
  static int fileLimitFloor = 1024 * 1024 * 1024;

  /// Segundos de emisión recibidos sin que el archivo crezca para darlo por
  /// parado.
  static const stallSeconds = 8;

  int _fileSeen = 0;
  double? _grownAt;

  Future<bool> _canWrite() async {
    final probe = File('${directory!.path}/.viva');
    try {
      await probe
          .writeAsBytes(List.filled(4096, 1), flush: true)
          .timeout(const Duration(seconds: 2));
      unawaited(probe.delete().then<void>((_) {}).catchError((_) {}));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ¿Sigue ahí el volumen y sigue escribiendo? Verdadero si hubo que dejarlo
  /// (o empezar archivo nuevo) y este paso ya no debe seguir.
  Future<bool> _storageTrouble(CacheState cache, DateTime now) async {
    if (_ticks % 3 == 0) {
      var there = false;
      try {
        there = await directory!.exists().timeout(const Duration(seconds: 2));
        if (there && await LiveStore.gone(_volumeId)) there = false;
      } catch (_) {}
      if (_disposed) return true;
      if (!there) {
        await _lost('ausente');
        return true;
      }
    }
    // mpv, si no puede escribir un paquete, se lo queda en memoria y sigue:
    // la imagen no lo nota, pero el archivo deja de crecer.
    final grown = _grownAt;
    if (grown == null ||
        cache.fileBytes != _fileSeen ||
        cache.cacheEnd < grown) {
      _fileSeen = cache.fileBytes;
      _grownAt = cache.cacheEnd;
      return false;
    }
    if (_fileSeen <= 0 || _readingStopped) return false;
    if (cache.cacheEnd - grown < stallSeconds) return false;
    _grownAt = cache.cacheEnd;
    final writable = await _canWrite();
    if (_disposed) return true;
    if (writable && cache.fileBytes >= fileLimitFloor) {
      // El volumen escribe, pero ESTE archivo no crece más: es el tamaño
      // máximo de archivo de su sistema. Se recuerda; empezar otro lo decide
      // el vigilante del tope, que respeta la pausa y lo que se está viendo.
      LiveStore.learnFileLimit(_volumeId, cache.fileBytes);
      storeLog({
        'limite_aprendido_MB': cache.fileBytes ~/ (1024 * 1024),
        'volumen': LiveStore.shortId(_volumeId),
      });
      return false;
    }
    await _lost('escritura');
    return true;
  }

  /// Tamaño del archivo cuando se pidió empezar otro; null = no hay rotación
  /// pendiente. La reapertura puede descartarse (había otra en curso): hasta
  /// ver un archivo más pequeño se insiste, para que el tope sea de verdad.
  int? _rotatingFrom;
  int _rotatingTicks = 0;

  /// Verdadero mientras no se vea el archivo nuevo.
  bool _rotationPending(CacheState cache) {
    final from = _rotatingFrom;
    if (from == null) return false;
    // Ya es otro archivo; o no hay con qué comparar; o se insistió de sobra
    // (no se reabre un canal sin fin): sigue la vigilancia de siempre.
    if (from <= 0 || _rotatingTicks >= 40 || _newFile(cache, from)) {
      _rotatingFrom = null;
      return false;
    }
    if (++_rotatingTicks % 8 == 0) engine.reopen();
    return true;
  }

  /// ¿Escribe ya el motor en otro archivo? Cada apertura crea el suyo y
  /// borra el anterior: si el de antes ya no está, es otro. Sin nombres que
  /// mirar, por tamaño (el nuevo empieza de cero).
  bool _newFile(CacheState cache, int from) {
    final old = _rotatingFiles;
    if (old.isEmpty) return cache.fileBytes < from;
    try {
      return !old.any((path) => File(path).existsSync());
    } catch (_) {
      return true;
    }
  }

  List<String> _rotatingFiles = const [];

  void _rotate(DateTime now, String cause) {
    _restartedAt = now;
    _rotatingFrom = trimmer.fileLength;
    _rotatingTicks = 0;
    try {
      _rotatingFiles = [
        for (final f in directory!.listSync())
          if (f is File && !f.path.endsWith('.viva')) f.path,
      ];
    } catch (_) {
      _rotatingFiles = const [];
    }
    storeLog({
      'rotacion': cause,
      'archivoMB': trimmer.fileLength ~/ (1024 * 1024),
      'topeMB': trimmer.budgetBytes ~/ (1024 * 1024),
    });
    onNotice?.call(LiveShiftNotice.rotated);
    engine.reopen();
  }

  /// Apagado por falta de sitio, se sigue vigilando. Lo que manda es el
  /// MOTOR, no el archivo: mpv puede seguir escribiendo en uno ya borrado
  /// (ocupa hasta que lo cierra), así que no basta con que la carpeta esté
  /// vacía. El canal tiene que haberse abierto DESPUÉS de quitar la caché en
  /// disco; hasta verlo, se insiste en reabrir.
  Future<void> _guardExhausted() async {
    _exhaustedTicks++;
    if (await engine.option('cache-on-disk') == 'yes') {
      // Alguien la repuso: lo abierto desde entonces puede estar en disco.
      await _restoreOptions();
      _cleanOpen = false;
    }
    if (_disposed) return;
    if (!_cleanOpen) {
      // ¿Sigue el motor con un archivo de caché? Solo lo tiene lo que se
      // abrió con la caché en disco.
      final cache =
          CacheState.parse(await engine.option('demuxer-cache-state'));
      if (_disposed) return;
      final onDisk = cache == null ? null : cache.fileBytes > 0;
      if (onDisk == false) {
        _cleanSeen++;
        // Dos lecturas seguidas: justo al reabrir aún responde el de antes.
        if (_cleanSeen >= 2) _cleanOpen = true;
      } else {
        _cleanSeen = 0;
        // La reapertura pudo descartarse (había otra en curso): se repite. Si
        // el volumen se va, con prisa: Android da pocos segundos.
        if (onDisk == true && _exhaustedTicks % (_lostStorage ? 2 : 5) == 0) {
          engine.reopen();
        }
      }
    }
    // Lo que quede en la carpeta ya no sirve. Borrar un archivo que mpv aún
    // tuviera abierto no lo rompe: deja de ocupar cuando lo cierra. En un
    // volumen que se ha ido no se toca nada (se barre al volver a ponerlo).
    if (_exhaustedTicks >= 3 && !_lostStorage) {
      for (final f in _files()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  }

  bool _cleanOpen = false;
  int _cleanSeen = 0;
  int _exhaustedTicks = 0;

  List<File> _files() {
    try {
      return [
        for (final f in directory!.listSync())
          if (f is File) f,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Sigue el borde del directo: cuánto va la imagen por detrás y cuánto
  /// lleva el motor por delante cuando se ve el directo.
  ({Duration behind, double base}) _track(
      CacheState cache, double pos, bool paused, DateTime now) {
    // El canal se reabrió (corte, recarga): archivo y tiempos nuevos.
    final last = _cacheEnd;
    if (last != null && (cache.cacheEnd < last - 10 || cache.cacheEnd > last + 120)) {
      // Si la conexión se repuso por dentro, el archivo es el mismo y sigue
      // creciendo: el recortador (que va por reloj y por bytes) no se toca, o
      // lo anterior al salto se quedaría sin liberar.
      _resetTracking(keepFile: true);
    }
    _cacheEnd = cache.cacheEnd;
    _rangeStart = cache.rangeStart;

    final lag = math.max(0.0, cache.cacheEnd - pos);
    final settling = _holdUntil != null && now.isBefore(_holdUntil!);
    if (paused) _following = false;
    if (_following && !settling) {
      // El retraso normal del directo: lo que el motor lleva por delante.
      _baseLag = lag;
    }
    final base = _baseLag ?? lag;
    var behindSecs = _following ? 0.0 : math.max(0.0, lag - base);
    if (!_following && !paused && !settling && behindSecs < 1.5) {
      _following = true;
      behindSecs = 0;
    }
    return (
      behind: Duration(milliseconds: (behindSecs * 1000).round()),
      base: base,
    );
  }

  /// En memoria no hay archivo que vigilar: se puede retroceder lo que el
  /// motor diga tener, con un tope.
  Future<void> _memoryStep() async {
    final cache = CacheState.parse(await engine.option('demuxer-cache-state'));
    final pos = double.tryParse(await engine.option('time-pos'));
    final paused = await engine.option('pause') == 'yes';
    if (_disposed || cache == null || pos == null) return;
    final now = _now();
    final (:behind, :base) = _track(cache, pos, paused, now);
    var available = Duration(
        milliseconds:
            ((cache.cacheEnd - cache.rangeStart - base - 2) * 1000).round());
    if (available > liveShiftMemoryWindow) available = liveShiftMemoryWindow;
    if (available < Duration.zero) available = Duration.zero;
    state.value = LiveShift(
      window: liveShiftMemoryWindow,
      available: available,
      behind: behind > available && !paused ? available : behind,
      liveAt: now,
      inMemory: true,
    );
  }

  // --- Caudal de escritura (solo se apunta) ----------------------------------

  /// Cada cuánto se apunta lo que crece el archivo; al cerrar el canal, lo
  /// que lleve la ventana si pasa de [rateLogAtLeast].
  static const rateLogEvery = Duration(seconds: 60);
  static const rateLogAtLeast = Duration(seconds: 10);

  DateTime? _rateAt;
  int _rateBytes = 0;
  double _rateEnd = 0;
  CacheState? _rateLast;

  /// `RENSI_LIVE almacen caudal_mb_s=…`: lo que crece de verdad el archivo
  /// del retroceso por segundo de reloj, junto a los segundos de emisión
  /// recibidos en ese rato. Solo es un dato (para calibrar un vigilante de
  /// «escribe, pero más despacio que el canal»): aquí no decide nada.
  void _noteRate(CacheState cache, DateTime now, {bool closing = false}) {
    _rateLast = cache;
    final at = _rateAt;
    // Primera vez, o el archivo empezó de nuevo (rotación): ventana nueva.
    if (at == null || cache.fileBytes < _rateBytes || now.isBefore(at)) {
      _rateAt = now;
      _rateBytes = cache.fileBytes;
      _rateEnd = cache.cacheEnd;
      return;
    }
    final window = now.difference(at);
    if (window < (closing ? rateLogAtLeast : rateLogEvery)) return;
    final seconds = window.inMilliseconds / 1000;
    storeLog({
      'caudal_mb_s': ((cache.fileBytes - _rateBytes) / seconds / (1024 * 1024))
          .toStringAsFixed(2),
      'recibido_s': (cache.cacheEnd - _rateEnd).round(),
      'ventana_s': seconds.round(),
      'sitio': volume == null ? 'interna' : 'usb',
    });
    _rateAt = now;
    _rateBytes = cache.fileBytes;
    _rateEnd = cache.cacheEnd;
  }

  Future<void> _step() async {
    final cache = CacheState.parse(await engine.option('demuxer-cache-state'));
    final pos = double.tryParse(await engine.option('time-pos'));
    final paused = await engine.option('pause') == 'yes';
    if (_disposed || _exhausted || cache == null || pos == null) return;
    final now = _now();
    _ticks++;
    _noteRate(cache, now);

    final (:behind, :base) = _track(cache, pos, paused, now);

    // El margen del recorte sigue al colchón: el elegido o, si es mayor, el
    // que de verdad lleva el motor (la ráfaga del proveedor).
    trimmer.lead = Duration(
        milliseconds: (math.max(LiveBuffer.current.toDouble(), base)
                    .clamp(0.0, 180.0) *
                1000)
            .round());
    final from = trimmer.freedBytes;
    final cut = trimmer.mark(now, cache.fileBytes, behind: behind);
    if (cut != null) {
      // Solo el tramo nuevo: lo anterior ya se liberó.
      final start = cut > from ? from : 0;
      final file = _cacheFile();
      final freed =
          file != null && await _punch(file.path, start, cut - start);
      if (_disposed) return;
      if (!freed) trimmer.freeingFailed();
    }

    // Lo que hay de verdad: ni más que lo guardado ni más que lo que mpv ve.
    final inCache = Duration(
        milliseconds:
            ((cache.cacheEnd - cache.rangeStart - base - 2) * 1000).round());
    var available = trimmer.availableAt(now);
    if (inCache < available) available = inCache;
    if (available < Duration.zero) available = Duration.zero;
    state.value = LiveShift(
      window: window,
      available: available,
      behind: behind > available && !paused ? available : behind,
      liveAt: now,
    );

    if (await _storageTrouble(cache, now)) return;
    if (_rotationPending(cache)) return;

    // En pausa no se reanuda sola (puede estar la app en segundo plano): al
    // llenarse lo guardado se deja de recibir, y se avisa una vez.
    // Sin trozos que devolver y con el archivo en su tope, tampoco se vuelve
    // a recibir mientras se ve lo de antes: al alcanzar el final, se rota.
    final holding = _rotates &&
        behind >= liveShiftEdge &&
        _fileFull;
    if (!paused) {
      _limitTold = false;
      if (_readingStopped && !holding) {
        _readingStopped = false;
        await engine.setOption('cache-secs', '$_readAhead');
      }
    } else if (!_limitTold && behind >= window - const Duration(seconds: 2)) {
      _limitTold = true;
      onNotice?.call(LiveShiftNotice.pauseLimit);
    }
    await _watchSpace(now, paused, behind);
    if (_ticks % 20 == 0) await _tuneIndex(cache);
  }

  /// El tope calculado al abrir: el de ahora puede bajar si falta sitio.
  late final int _fullBudget = trimmer.budgetBytes;

  /// El archivo se acota empezando uno nuevo, no devolviendo trozos: el
  /// volumen no sabe (FAT32, exFAT) o el archivo tiene un tamaño máximo.
  bool get _rotates => !holes || _fileCeiling != null;

  /// Tamaño aparente que el archivo no debe pasar (4 GB en FAT32; lo
  /// aprendido si un archivo dejó de crecer).
  int? get _fileCeiling {
    final limit = LiveStore.fileLimit(volume);
    return limit == null ? null : liveShiftFileCeiling(limit);
  }

  bool get _fileFull =>
      (!holes && trimmer.rotationDue(atLive: false)) ||
      (_fileCeiling != null && trimmer.fileLength >= _fileCeiling!);

  Future<void> _watchSpace(DateTime now, bool paused, Duration behind) async {
    final fullBudget = _fullBudget; // se fija en la primera pasada
    if (_ticks % 15 == 0) {
      final free = await _freeSpace(directory!.path);
      if (_disposed) return;
      if (free != null && free >= reserveBytes) {
        // El bajón de lo libre pasó: el tope vuelve a lo que cabe ahora, sin
        // pasar del que se calculó al abrir.
        final room = trimmer.liveBytes + (free - reserveBytes);
        trimmer.budgetBytes = math.max(
            trimmer.budgetBytes, math.min(fullBudget, room));
      }
      if (free != null && free < reserveBytes) {
        final budget = trimmer.liveBytes - (reserveBytes - free);
        trimmer.budgetBytes = math.min(trimmer.budgetBytes, math.max(0, budget));
        if (trimmer.budgetBytes < kLiveShiftMinBudgetBytes) {
          // Ni acortando cabe: el canal sigue, sin retroceso.
          await _exhaust();
          return;
        }
      }
    }
    final recent = _restartedAt != null &&
        now.difference(_restartedAt!) < const Duration(seconds: 30);
    if (_rotates) {
      final atLive = !paused && behind < liveShiftEdge;
      final full = _fileFull;
      final near = full || (!holes && trimmer.rotationDue(atLive: true));
      if (atLive && near) {
        // Viendo el directo solo se pierde lo retrocedible: archivo nuevo.
        if (!recent) _rotate(now, holes ? 'limite-archivo' : 'tope');
        return;
      }
      if (full && !_readingStopped) {
        // Se está viendo (o en pausa) algo de antes: no se tira. Se deja de
        // recibir hasta que se alcance el final de lo guardado.
        _readingStopped = true;
        await engine.setOption('cache-secs', '1');
        if (paused && !_limitTold) {
          _limitTold = true;
          onNotice?.call(LiveShiftNotice.pauseLimit);
        }
      }
      if (!holes) return;
    }
    if (!trimmer.overBudget) {
      _overFor = 0;
      return;
    }
    _overFor++;
    if (paused) {
      if (!_readingStopped) {
        // No cabe más y no se puede soltar lo que aún no se ha visto: se deja
        // de recibir hasta que se siga viendo.
        _readingStopped = true;
        await engine.setOption('cache-secs', '1');
        if (!_limitTold) onNotice?.call(LiveShiftNotice.pauseLimit);
        _limitTold = true;
      }
      return;
    }
    // Sin poder liberar (o viendo algo demasiado antiguo): se empieza de nuevo
    // en el directo, con un archivo vacío.
    if ((!trimmer.canFree || _overFor > 20) && !recent) {
      _restartedAt = now;
      onNotice?.call(LiveShiftNotice.restarted);
      engine.reopen();
    }
  }

  Future<void> _tuneIndex(CacheState cache) async {
    // Se reescribe siempre: al enganchar el plano de vídeo, el reproductor
    // fija `demuxer-max-bytes` a 96 MiB pensando en la caché en memoria; aquí
    // ese número es el tope del ÍNDICE y debe seguir a la ventana.
    final span = cache.cacheEnd - cache.rangeStart;
    var cap = _indexCap(minutes * 60 * 24 * 1024);
    if (span >= 60 && cache.indexBytes > 0) {
      final perSecond = cache.indexBytes / span;
      cap = _indexCap((perSecond * (minutes * 60 + 180) * 1.3).round());
    }
    await engine.setOption('demuxer-max-bytes', '$cap');
  }

  /// Pone la imagen [behind] por detrás del directo (cero = directo).
  Future<void> seekBehind(Duration behind) async {
    final end = _cacheEnd;
    final s = state.value;
    if (_disposed || end == null || s == null) return;
    var target = behind < Duration.zero ? Duration.zero : behind;
    if (target > s.available) target = s.available;
    final live = target < liveShiftEdge;
    if (live) target = Duration.zero;
    final base = math.max(_baseLag ?? 1.0, 0.5);
    _following = live;
    // Mientras el motor llega, no se recalcula con una posición a medias.
    _holdUntil = _now().add(const Duration(seconds: 3));
    state.value = LiveShift(
        window: s.window,
        available: s.available,
        behind: target,
        liveAt: _now(),
        inMemory: s.inMemory);
    var pts = end - base - target.inMilliseconds / 1000;
    // Nunca antes de lo que el motor dice tener.
    final oldest = (_rangeStart ?? pts) + 1;
    if (pts < oldest) pts = math.min(oldest, end - base);
    await engine.seek(pts);
  }

  /// Vuelve al borde sin reabrir el canal, y sigue si estaba en pausa.
  Future<void> goLive() async {
    await seekBehind(Duration.zero);
    await engine.play();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    if (_rateLast case final last? when !_lostStorage && !_exhausted) {
      _noteRate(last, _now(), closing: true);
    }
    state.value = null;
    _puncher?.close();
    LiveStore.unwatchEject(_ejected);
    // mpv borra su archivo al cerrar el canal; la carpeta, aquí. Si aún lo
    // tuviera abierto, deja de ocupar en cuanto lo suelte.
    if (directory case final dir?) {
      _live.remove(dir.path);
      // En un volumen que se ha ido no se toca nada: se barre al volver. En
      // un USB, sin esperar: puede tardar.
      if (_lostStorage || volume != null) {
        unawaited(
            dir.delete(recursive: true).then<void>((_) {}).catchError((_) {}));
      } else {
        _deleteDir(dir);
      }
    }
  }
}
