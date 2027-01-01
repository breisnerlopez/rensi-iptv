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
import 'package:rensi_iptv/services/mpv_properties.dart';

import 'hole_punch.dart';
import 'live_shift.dart';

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
  })  : _punchOverride = punch,
        _now = clock ?? DateTime.now,
        _freeSpace = freeSpace ?? liveShiftFreeBytes,
        _puncher = punch == null ? HolePuncher() : null,
        trimmer = LiveShiftTrimmer(
            window: Duration(minutes: minutes), budgetBytes: budgetBytes);

  /// Sin archivo: lo poco que el motor ya guarda en memoria de lo visto.
  LiveShiftSession.memory({
    required this.engine,
    required this.minutes,
    DateTime Function()? clock,
    this.onNotice,
  })  : directory = null,
        _punchOverride = null,
        _puncher = null,
        _now = clock ?? DateTime.now,
        _freeSpace = liveShiftFreeBytes,
        trimmer = LiveShiftTrimmer(
            window: Duration(minutes: minutes), budgetBytes: 0);

  static const folder = 'live_shift';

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
  static Future<void> sweep() async {
    try {
      final root = await _root();
      if (!root.existsSync()) return;
      for (final f in root.listSync()) {
        if (_live.contains(f.path)) continue;
        try {
          f.deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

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
  }) async {
    await sweep();
    if (minutes <= 0) return;
    try {
      final root = await _root();
      root.createSync(recursive: true);
      final free = await (freeSpace ??
          freeSpaceOverride ??
          liveShiftFreeBytes)(root.path);
      liveShiftLimit.value =
          liveShiftBudget(minutes: minutes, freeBytes: free) == null
              ? LiveShiftLimit.noSpace
              : null;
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
  }) async {
    if (minutes <= 0) return null;
    LiveShiftSession memory(LiveShiftLimit why) {
      liveShiftLimit.value = why;
      if (why == LiveShiftLimit.noSpace) {
        onNotice?.call(LiveShiftNotice.noSpace);
      }
      return LiveShiftSession.memory(
          engine: engine, minutes: minutes, onNotice: onNotice);
    }

    try {
      await sweep();
      final root = await _root();
      root.createSync(recursive: true);
      final free = await (freeSpace ??
          freeSpaceOverride ??
          liveShiftFreeBytes)(root.path);
      final budget = liveShiftBudget(minutes: minutes, freeBytes: free);
      if (budget == null) return memory(LiveShiftLimit.noSpace);
      if (!await (canPunch ?? _probePunch)(root)) {
        return memory(LiveShiftLimit.noPunch);
      }
      // Un archivo de caché por sesión: dos reproductores no se pisan.
      final dir = Directory('${root.path}/s${pid}_${_serial++}');
      dir.createSync(recursive: true);
      _live.add(dir.path);
      liveShiftLimit.value = null;
      return LiveShiftSession(
        engine: engine,
        minutes: minutes,
        directory: dir,
        budgetBytes: budget,
        freeSpace: freeSpace,
        onNotice: onNotice,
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
    if (_disposed || _busy) return;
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
  Future<void> _exhaust() async {
    _exhausted = true;
    _exhaustedTicks = 0;
    state.value = null;
    liveShiftLimit.value = LiveShiftLimit.noSpace;
    onNotice?.call(LiveShiftNotice.noSpace);
    await _restoreOptions();
    if (_disposed) return;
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
        // La reapertura pudo descartarse (había otra en curso): se repite.
        if (onDisk == true && _exhaustedTicks % 5 == 0) engine.reopen();
      }
    }
    // Lo que quede en la carpeta ya no sirve. Borrar un archivo que mpv aún
    // tuviera abierto no lo rompe: deja de ocupar cuando lo cierra.
    if (_exhaustedTicks >= 3) {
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

  Future<void> _step() async {
    final cache = CacheState.parse(await engine.option('demuxer-cache-state'));
    final pos = double.tryParse(await engine.option('time-pos'));
    final paused = await engine.option('pause') == 'yes';
    if (_disposed || cache == null || pos == null) return;
    final now = _now();
    _ticks++;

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

    // En pausa no se reanuda sola (puede estar la app en segundo plano): al
    // llenarse lo guardado se deja de recibir, y se avisa una vez.
    if (!paused) {
      _limitTold = false;
      if (_readingStopped) {
        _readingStopped = false;
        await engine.setOption('cache-secs', '$_readAhead');
      }
    } else if (!_limitTold && behind >= window - const Duration(seconds: 2)) {
      _limitTold = true;
      onNotice?.call(LiveShiftNotice.pauseLimit);
    }
    await _watchSpace(now, paused);
    if (_ticks % 20 == 0) await _tuneIndex(cache);
  }

  Future<void> _watchSpace(DateTime now, bool paused) async {
    if (_ticks % 15 == 0) {
      final free = await _freeSpace(directory!.path);
      if (_disposed) return;
      if (free != null && free < kLiveShiftReserveBytes) {
        final budget = trimmer.liveBytes - (kLiveShiftReserveBytes - free);
        trimmer.budgetBytes = math.min(trimmer.budgetBytes, math.max(0, budget));
        if (trimmer.budgetBytes < kLiveShiftMinBudgetBytes) {
          // Ni acortando cabe: el canal sigue, sin retroceso.
          await _exhaust();
          return;
        }
      }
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
    final recent = _restartedAt != null &&
        now.difference(_restartedAt!) < const Duration(seconds: 30);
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
    state.value = null;
    _puncher?.close();
    // mpv borra su archivo al cerrar el canal; la carpeta, aquí. Si aún lo
    // tuviera abierto, deja de ocupar en cuanto lo suelte.
    if (directory case final dir?) {
      _live.remove(dir.path);
      _deleteDir(dir);
    }
  }
}
