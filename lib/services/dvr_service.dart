import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

/// Una grabación guardada en este aparato.
@immutable
class Recording {
  const Recording({
    required this.path,
    required this.title,
    required this.startedAt,
    required this.bytes,
  });

  final String path;
  final String title;
  final DateTime startedAt;
  final int bytes;

  /// `Canal_1-1767229200000.ts` → («Canal 1», su fecha). Null si no es nuestro.
  static Recording? fromFile(File file) {
    final name = file.uri.pathSegments.last;
    final m = RegExp(r'^(.*)-(\d{12,14})\.ts$').firstMatch(name);
    if (m == null) return null;
    try {
      return Recording(
        path: file.path,
        title: m[1]!.replaceAll('_', ' '),
        startedAt: DateTime.fromMillisecondsSinceEpoch(int.parse(m[2]!)),
        bytes: file.lengthSync(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Por qué no empezó (o se paró) una grabación.
enum DvrProblem { noSpace, failed }

/// Lo libre que hay que dejar en el destino: la memoria interna es del sistema
/// entero; en una unidad externa basta con no llenarla.
int dvrReserveFor({required bool internal}) =>
    internal ? kLiveShiftReserveBytes : 200 * 1024 * 1024;

/// Grabar el canal que se está viendo.
///
/// Sin retroceso, mpv vuelca lo que va llegando (`stream-record`). Con
/// retroceso, se vuelca la caché desde lo más antiguo guardado y se sigue
/// (`dump-cache`): la grabación incluye lo ya visto.
///
/// No es grabación programada: solo se graba lo que está abierto.
class DvrService {
  DvrService._();
  static final DvrService instance = DvrService._();

  /// Folder (under application support) where recordings are written.
  static const String recordingsSubdir = 'recordings';

  /// En pruebas, lo que se quiera que conteste [engineCanRecord].
  @visibleForTesting
  static bool? canMuxOverride;
  static bool? _canMux;

  /// El motor sabe escribir un archivo. El libmpv de algunas compilaciones
  /// (la de Android de media_kit, hoy) viene sin ningún muxer de FFmpeg: ahí
  /// ni `stream-record` ni `dump-cache` pueden grabar, y no se ofrece.
  bool get engineCanRecord => canMuxOverride ?? (_canMux ??= _probeMuxer());

  static bool _probeMuxer() {
    for (final open in <DynamicLibrary Function()>[
      () => DynamicLibrary.open(NativeLibrary.path),
      DynamicLibrary.process,
    ]) {
      try {
        final guess = open().lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>),
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Void>,
                Pointer<Void>)>('av_guess_format');
        final name = 'mpegts'.toNativeUtf8();
        final found = guess(name, nullptr, nullptr) != nullptr;
        calloc.free(name);
        return found;
      } catch (_) {
        // Otra biblioteca, o sin el símbolo: se prueba la siguiente.
      }
    }
    return false;
  }

  /// En pruebas: carpeta interna y espacio libre de mentira.
  @visibleForTesting
  Future<Directory> Function()? internalDirectory;
  @visibleForTesting
  Future<int?> Function(String path) freeSpace = liveShiftFreeBytes;
  @visibleForTesting
  Duration watchEvery = const Duration(seconds: 5);

  String? _activePath;
  bool _dumping = false;
  bool _internal = true;
  Timer? _watch;
  Player? _player;

  /// Desde cuándo se graba; null si no se graba. La interfaz pinta la duración.
  final ValueNotifier<DateTime?> since = ValueNotifier(null);

  /// La grabación se paró sola (sin sitio): la pantalla lo cuenta.
  void Function(DvrProblem problem, String? savedPath)? onStopped;

  Future<Directory> _internalDir() async {
    if (internalDirectory case final d?) return d();
    final dir = await getApplicationSupportDirectory();
    return Directory('${dir.path}/$recordingsSubdir');
  }

  /// Dónde se graba: la carpeta elegida, o la de la app si no hay o no está.
  Future<(Directory, bool internal)> target() async {
    if (await _storeFolder() case final usb?) return (usb.directory, false);
    final own = await _internalDir();
    final chosen = await recordingsLocation.read();
    if (chosen.isNotEmpty && chosen != own.path) {
      final dir = Directory(chosen);
      try {
        dir.createSync(recursive: true);
        return (dir, false);
      } catch (_) {
        // Unidad desconectada: se graba en la de la app.
      }
    }
    own.createSync(recursive: true);
    return (own, true);
  }

  /// Sin carpeta elegida a mano, las grabaciones van al volumen del ajuste
  /// «Dónde guardar el retroceso y las grabaciones» ([LiveStore]): la
  /// carpeta de la app en el USB, o null si toca la memoria de la app. En
  /// `maxFileBytes` viene el tamaño máximo de archivo de ese volumen (4 GB en
  /// FAT32), para partir una grabación larga.
  Future<StoreFolder?> _storeFolder() async {
    if (internalDirectory != null) return null; // en pruebas, la suya
    try {
      if ((await recordingsLocation.read()).isNotEmpty) return null;
      return await LiveStore.recordingsFolder(
          StorePref.parse(await storePlace.read()));
    } catch (_) {
      return null;
    }
  }

  /// Todas las grabaciones, la más reciente primero.
  Future<List<Recording>> list() async {
    final dirs = <String>{
      (await _internalDir()).path,
      if (await _storeFolder() case final usb?) usb.directory.path,
    };
    final chosen = await recordingsLocation.read();
    if (chosen.isNotEmpty) dirs.add(chosen);
    final out = <Recording>[];
    for (final path in dirs) {
      try {
        final dir = Directory(path);
        if (!dir.existsSync()) continue;
        for (final f in dir.listSync()) {
          if (f is! File || f.path == _activePath) continue;
          if (Recording.fromFile(f) case final r?) out.add(r);
        }
      } catch (_) {}
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  Future<bool> delete(Recording recording) async {
    try {
      final f = File(recording.path);
      if (f.existsSync()) f.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Empieza a grabar. [fromPts] y [kept]: con retroceso, desde dónde volcar y
  /// cuánto hay ya guardado. Devuelve el problema, o null si está grabando.
  Future<DvrProblem?> record(
    Player player, {
    required String channelName,
    double? fromPts,
    Duration kept = Duration.zero,
  }) async {
    if (_activePath != null) return DvrProblem.failed;
    final platform = player.platform;
    if (platform is! NativePlayer || !engineCanRecord) return DvrProblem.failed;
    final Directory dir;
    try {
      final (where, internal) = await target();
      dir = where;
      _internal = internal;
    } catch (_) {
      return DvrProblem.failed;
    }
    final free = await freeSpace(dir.path);
    final reserve = dvrReserveFor(internal: _internal);
    // Lo ya guardado se copia de golpe: tiene que caber además del margen.
    final backlog = kept.inSeconds * kLiveShiftTypicalBytesPerMinute ~/ 60;
    if (free == null || free - backlog < reserve) return DvrProblem.noSpace;

    final begun = DateTime.now().subtract(kept);
    final path =
        '${dir.path}/${_sanitize(channelName)}-${begun.millisecondsSinceEpoch}.ts';
    try {
      if (fromPts != null) {
        // La orden no termina hasta que se para el volcado: no se espera.
        unawaited(platform.command(
            ['dump-cache', fromPts.toStringAsFixed(3), 'no', path]));
        _dumping = true;
      } else {
        await MpvProperties.write(player, 'stream-record', path);
        _dumping = false;
      }
    } catch (_) {
      return DvrProblem.failed;
    }
    _activePath = path;
    _player = player;
    since.value = begun;
    _watch?.cancel();
    _watch = Timer.periodic(watchEvery, (_) => unawaited(_checkSpace()));
    return null;
  }

  Future<void> _checkSpace() async {
    final path = _activePath;
    final player = _player;
    if (path == null || player == null) return;
    final free = await freeSpace(File(path).parent.path);
    if (_activePath != path) return;
    if (free != null && free >= dvrReserveFor(internal: _internal)) return;
    final saved = await stop(player);
    onStopped?.call(DvrProblem.noSpace, saved);
  }

  /// Path of the recording in progress, or null when idle.
  String? get activePath => _activePath;
  bool get isRecording => _activePath != null;

  /// Stop the active recording. Returns the finished file's path when it exists
  /// and holds data, else null (and cleans up an empty stub). Clearing
  /// `stream-record` (empty string) tells libmpv to finalize the file.
  Future<String?> stop(Player player) async {
    final path = _activePath;
    _activePath = null;
    _watch?.cancel();
    _watch = null;
    _player = null;
    since.value = null;
    if (path == null) return null;
    final platform = player.platform;
    if (platform is NativePlayer && !platform.disposed) {
      try {
        if (_dumping) {
          // Un nombre vacío para el volcado en curso y cierra el archivo.
          await platform
              .command(['dump-cache', '0', '0', ''])
              .timeout(const Duration(seconds: 3), onTimeout: () {});
        } else {
          await MpvProperties.write(player, 'stream-record', '');
        }
      } catch (_) {
        // Even if the property clear fails, fall through to inspect the file.
      }
    }
    final f = File(path);
    if (f.existsSync() && f.lengthSync() > 0) return path;
    // Nothing was captured — remove the empty stub so it doesn't litter.
    if (f.existsSync()) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
    return null;
  }

  static String _sanitize(String name) {
    final cleaned =
        name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    final collapsed = cleaned.replaceAll(RegExp(r'\s+'), '_');
    final capped = collapsed.isEmpty ? 'recording' : collapsed;
    return capped.length > 40 ? capped.substring(0, 40) : capped;
  }
}
