// Retroceso en directo de UN canal abierto: pone la caché de mpv en disco,
// vigila cuánto ocupa, libera lo viejo y mueve la imagen dentro de lo guardado.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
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
  /// No cabe: el canal se ve sin retroceso.
  noSpace,

  /// En pausa se llenó lo guardado: ya no se recibe más hasta seguir.
  pauseLimit,

  /// Hubo que empezar de cero lo guardado.
  restarted,
}

/// Espacio libre en [path], o null si no se sabe.
Future<int?> liveShiftFreeBytes(String path) async {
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
    required this.directory,
    required int budgetBytes,
    DateTime Function()? clock,
    Future<int?> Function(String path)? freeSpace,
    Future<bool> Function(String path, int offset, int length)? punch,
    this.onNotice,
  })  : _now = clock ?? DateTime.now,
        _freeSpace = freeSpace ?? liveShiftFreeBytes,
        _punch = punch ?? punchHole,
        trimmer = LiveShiftTrimmer(
            window: Duration(minutes: minutes), budgetBytes: budgetBytes);

  static const folder = 'live_shift';

  /// En pruebas, otra carpeta.
  @visibleForTesting
  static Future<Directory> Function()? directoryOverride;

  static Future<Directory> _directory() async {
    if (directoryOverride case final d?) return d();
    final cache = await getApplicationCacheDirectory();
    return Directory('${cache.path}/$folder');
  }

  /// Borra lo que quedara de otra sesión (un cierre brusco no limpia).
  static Future<void> sweep() async {
    try {
      final dir = await _directory();
      if (!dir.existsSync()) return;
      for (final f in dir.listSync()) {
        try {
          f.deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Prepara el retroceso de [minutes] minutos, o null si no hay sitio (y lo
  /// dice por [onNotice]).
  static Future<LiveShiftSession?> open({
    required LiveShiftEngine engine,
    required int minutes,
    void Function(LiveShiftNotice notice)? onNotice,
    Future<int?> Function(String path)? freeSpace,
  }) async {
    if (minutes <= 0) return null;
    try {
      await sweep();
      final dir = await _directory();
      dir.createSync(recursive: true);
      final free = await (freeSpace ?? liveShiftFreeBytes)(dir.path);
      final budget = liveShiftBudget(minutes: minutes, freeBytes: free);
      if (budget == null) {
        onNotice?.call(LiveShiftNotice.noSpace);
        return null;
      }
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

  final LiveShiftEngine engine;
  final int minutes;
  final Directory directory;
  final LiveShiftTrimmer trimmer;
  final DateTime Function() _now;
  final Future<int?> Function(String path) _freeSpace;
  final Future<bool> Function(String path, int offset, int length) _punch;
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

  /// El retroceso se apagó por falta de sitio: el canal sigue sin él.
  bool get exhausted => _exhausted;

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
    if (_exhausted) return _restoreOptions();
    try {
      if (_before.isEmpty) {
        for (final name in _optionNames) {
          _before[name] = await engine.option(name);
        }
      }
      final secs = minutes * 60;
      await Future.wait([
        engine.setOption('cache-on-disk', 'yes'),
        engine.setOption('demuxer-cache-dir', directory.path),
        // mpv borra su archivo al cerrar el canal; lo que quede de un cierre
        // brusco lo quita [sweep].
        engine.setOption('demuxer-cache-unlink-files', 'whendone'),
        // Con la caché en disco estos topes cuentan solo el índice en memoria
        // (~20 KB por segundo de vídeo); se afinan al medirlo.
        engine.setOption('demuxer-max-bytes', '${_indexCap(secs * 24 * 1024)}'),
        engine.setOption('demuxer-max-back-bytes', '${4 * 1024 * 1024}'),
        // En pausa se sigue recibiendo hasta llenar la ventana; ahí mpv deja
        // de leer solo.
        engine.setOption('cache-secs', '$_readAhead'),
        // Un directo no deja saltar en origen: se salta dentro de lo guardado.
        engine.setOption('demuxer-seekable-cache', 'yes'),
      ]);
    } catch (_) {}
    _resetTracking();
    _timer ??= Timer.periodic(_tick, (_) => unawaited(tick()));
  }

  Future<void> _restoreOptions() async {
    try {
      await Future.wait([
        for (final e in _before.entries)
          if (e.value.isNotEmpty) engine.setOption(e.key, e.value),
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
      for (final f in directory.listSync()) {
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
    if (_disposed || _exhausted || _busy) return;
    _busy = true;
    try {
      await _step();
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  Future<void> _step() async {
    final cache = CacheState.parse(await engine.option('demuxer-cache-state'));
    final pos = double.tryParse(await engine.option('time-pos'));
    final paused = await engine.option('pause') == 'yes';
    if (_disposed || cache == null || pos == null) return;
    final now = _now();
    _ticks++;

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
    final behind = Duration(milliseconds: (behindSecs * 1000).round());

    final cut = trimmer.mark(now, cache.fileBytes, behind: behind);
    if (cut != null) {
      final file = _cacheFile();
      final freed = file != null && await _punch(file.path, 0, cut);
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
    if (_ticks % 60 == 0) await _tuneIndex(cache);
  }

  Future<void> _watchSpace(DateTime now, bool paused) async {
    if (_ticks % 15 == 0) {
      final free = await _freeSpace(directory.path);
      if (_disposed) return;
      if (free != null && free < kLiveShiftReserveBytes) {
        final budget = trimmer.liveBytes - (kLiveShiftReserveBytes - free);
        trimmer.budgetBytes = math.min(trimmer.budgetBytes, math.max(0, budget));
        if (trimmer.budgetBytes < kLiveShiftMinBudgetBytes) {
          // Ni acortando cabe: el canal sigue, sin retroceso.
          _exhausted = true;
          state.value = null;
          onNotice?.call(LiveShiftNotice.noSpace);
          engine.reopen();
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
    final span = cache.cacheEnd - cache.rangeStart;
    if (span < 60 || cache.indexBytes <= 0) return;
    final perSecond = cache.indexBytes / span;
    final cap = _indexCap((perSecond * (minutes * 60 + 180) * 1.3).round());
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
        window: s.window, available: s.available, behind: target, liveAt: _now());
    await engine.seek(end - base - target.inMilliseconds / 1000);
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
  }
}
