import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lo que ocupa la app en disco.
class StorageReport {
  const StorageReport({
    required this.images,
    required this.database,
    required this.downloads,
    required this.updates,
    required this.logs,
    required this.tmdbEntries,
    this.free,
    this.total,
  });

  final int images, database, downloads, updates, logs, tmdbEntries;
  final int? free, total;
}

class StorageInspector {
  const StorageInspector();

  static const _tmdbPrefixes = [
    'tmdb.search.', 'tmdb.details.', 'tmdb.discover.', 'tmdb.genres.', //
  ];

  Future<StorageReport> read({int? free, int? total}) async {
    final support = await getApplicationSupportDirectory();
    final temp = await getTemporaryDirectory();
    var database = 0;
    await for (final e in _list(support, recursive: false)) {
      if (e is File && e.path.contains('.sqlite')) database += await _size(e);
    }
    final prefs = await SharedPreferences.getInstance();
    return StorageReport(
      images: await _dirSize(Directory('${temp.path}/libCachedImageData')),
      database: database,
      downloads: await _dirSize(Directory('${support.path}/downloads')),
      updates: await _dirSize(Directory('${support.path}/updates')),
      logs: await _dirSize(Directory('${support.path}/diagnostics')),
      tmdbEntries: prefs
          .getKeys()
          .where((k) => _tmdbPrefixes.any(k.startsWith))
          .length,
      free: free,
      total: total,
    );
  }

  Future<void> clearImages() async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    try {
      await CachedNetworkImageProvider.defaultCacheManager.emptyCache();
    } catch (_) {
      // Sin índice (primer uso): basta con borrar la carpeta.
    }
    final temp = await getTemporaryDirectory();
    await _deleteContents(Directory('${temp.path}/libCachedImageData'));
  }

  /// Fichas de TMDb guardadas. Se vuelven a pedir solas al abrir cada título.
  Future<void> clearTmdb() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (_tmdbPrefixes.any(key.startsWith)) await prefs.remove(key);
    }
  }

  Future<void> clearUpdates() async {
    final support = await getApplicationSupportDirectory();
    await _deleteContents(Directory('${support.path}/updates'));
  }

  static Stream<FileSystemEntity> _list(Directory dir, {bool recursive = true}) =>
      dir.existsSync()
          ? dir
              .list(recursive: recursive, followLinks: false)
              .handleError((Object _) {})
          : const Stream.empty();

  static Future<int> _size(File f) async {
    try {
      return await f.length();
    } catch (_) {
      return 0; // Borrado mientras se miraba.
    }
  }

  static Future<int> _dirSize(Directory dir) async {
    var total = 0;
    await for (final e in _list(dir)) {
      if (e is File) total += await _size(e);
    }
    return total;
  }

  static Future<void> _deleteContents(Directory dir) async {
    await for (final e in _list(dir, recursive: false)) {
      try {
        await e.delete(recursive: true);
      } catch (_) {}
    }
  }
}

/// «38,9 MB». Unidades decimales, como las muestra Android.
String formatBytes(int bytes, {String decimal = ','}) {
  if (bytes < 1000) return '$bytes B';
  const units = ['kB', 'MB', 'GB', 'TB'];
  var v = bytes / 1000;
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return '${v.toStringAsFixed(v < 100 ? 1 : 0).replaceAll('.', decimal)} '
      '${units[i]}';
}
