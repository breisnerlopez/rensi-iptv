import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Un sitio de este aparato donde caben descargas.
class DownloadVolume {
  const DownloadVolume({
    required this.id,
    required this.directory,
    this.freeBytes,
  });

  static const internalId = 'internal';

  /// [internalId] o el nombre con que Android monta la unidad (`1A2B-3C4D`).
  final String id;
  final Directory directory;

  /// Null si no se pudo saber.
  final int? freeBytes;

  bool get isInternal => id == internalId;
}

/// Dónde se guardan las descargas: la memoria interna y la carpeta de la app en
/// cada tarjeta SD o unidad USB que Android exponga. No pide permisos.
class DownloadStorage {
  DownloadStorage({
    Future<List<Directory>> Function()? externalDirectories,
    Future<int?> Function(String path)? freeSpace,
  })  : _external = externalDirectories ?? _androidDirectories,
        _freeSpace = freeSpace ?? _df;

  static const _folder = 'downloads';

  final Future<List<Directory>> Function() _external;
  final Future<int?> Function(String path) _freeSpace;

  static Future<List<Directory>> _androidDirectories() async {
    if (!Platform.isAndroid) return const [];
    return await getExternalStorageDirectories() ?? const [];
  }

  // Dart no expone el espacio libre; `df` está en todos los Android.
  static Future<int?> _df(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await Process.run('/system/bin/df', ['-k', path])
          .timeout(const Duration(seconds: 3));
      return parseDf('${result.stdout}');
    } catch (_) {
      return null;
    }
  }

  static int? parseDf(String output) {
    // Una columna por espacios; el nombre del dispositivo puede ocupar su
    // propia línea, así que se cuenta desde el «Use%».
    final fields = output.trim().split(RegExp(r'\s+'));
    final use = fields.lastIndexWhere((f) => RegExp(r'^\d+%$').hasMatch(f));
    if (use < 1) return null;
    final kb = int.tryParse(fields[use - 1]);
    return kb == null ? null : kb * 1024;
  }

  /// `/storage/1A2B-3C4D/Android/data/…` → `1A2B-3C4D`; null si es la interna.
  static String? volumeIdOf(String path) {
    final parts = p.split(path);
    if (parts.length < 3 || parts[1] != 'storage') return null;
    const own = {'emulated', 'self'};
    return own.contains(parts[2]) ? null : parts[2];
  }

  Future<DownloadVolume> internal() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, _folder));
    return DownloadVolume(
      id: DownloadVolume.internalId,
      directory: dir,
      freeBytes: await _freeSpace(support.path),
    );
  }

  /// La interna primero; después, las unidades conectadas en las que se puede
  /// escribir ahora mismo.
  Future<List<DownloadVolume>> volumes() async => [
        await internal(),
        for (final dir in await _externals()) ?await _open(dir),
      ];

  /// Null si esa unidad no está conectada.
  Future<DownloadVolume?> byId(String id) async {
    if (id == DownloadVolume.internalId) return internal();
    for (final dir in await _externals()) {
      if (volumeIdOf(dir.path) == id) return _open(dir);
    }
    return null;
  }

  /// ¿Está puesta la unidad en la que vive [path]? Un archivo de una unidad
  /// desconectada no se ha perdido.
  Future<bool> isMounted(String path) async {
    final id = volumeIdOf(path);
    if (id == null) return true;
    return (await _externals()).any((d) => volumeIdOf(d.path) == id);
  }

  Future<List<Directory>> _externals() async {
    try {
      return [
        for (final d in await _external())
          if (volumeIdOf(d.path) != null) d,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<DownloadVolume?> _open(Directory root) async {
    final dir = Directory(p.join(root.path, _folder));
    try {
      await dir.create(recursive: true);
      // Que la carpeta exista no significa que Android deje escribir en ella.
      final probe = File(p.join(dir.path, '.rensi-probe'));
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
    } on FileSystemException {
      return null;
    }
    return DownloadVolume(
      id: volumeIdOf(root.path)!,
      directory: dir,
      freeBytes: await _freeSpace(dir.path),
    );
  }
}
