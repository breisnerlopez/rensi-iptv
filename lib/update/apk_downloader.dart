import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/update/release_feed.dart';
import 'package:rensi_iptv/update/update_hosts.dart';

enum DownloadFailure { network, noSpace, corrupt, disk }

class DownloadException implements Exception {
  const DownloadException(this.failure, [this.detail]);
  final DownloadFailure failure;
  final String? detail;
  @override
  String toString() =>
      'DownloadException(${failure.name}${detail == null ? '' : ' $detail'})';
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// Baja un APK a [dir], lo reanuda si se cortó y comprueba tamaño y SHA-256.
class ApkDownloader {
  ApkDownloader({
    required this.dir,
    http.Client? client,
    this.freeBytes,
    this.hosts = const UpdateHosts.github(),
    this.stallTimeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  final Directory dir;
  final http.Client _client;
  final UpdateHosts hosts;

  /// Espacio libre en la carpeta, o null si no se sabe.
  final Future<int?> Function(String path)? freeBytes;

  /// Sin recibir nada durante este tiempo se da por cortada.
  final Duration stallTimeout;

  bool _cancelled = false;

  void cancel() => _cancelled = true;

  File fileFor(ReleaseAsset asset) =>
      File('${dir.path}/${asset.name.replaceAll(RegExp(r'[^\w.\-]'), '_')}');

  File _partFor(ReleaseAsset asset) => File('${fileFor(asset).path}.part');

  /// El APK ya descargado y comprobado de una vez anterior, o null.
  Future<File?> ready(ReleaseAsset asset) async {
    final file = fileFor(asset);
    if (!file.existsSync()) return null;
    if (await _isValid(file, asset)) return file;
    file.deleteSync();
    return null;
  }

  Future<File> download(
    ReleaseAsset asset, {
    void Function(int received, int total)? onProgress,
    void Function()? onVerifying,
  }) async {
    _cancelled = false;
    if (!hosts.allowsAsset(asset.url)) {
      throw const DownloadException(DownloadFailure.corrupt, 'origen');
    }
    final done = await ready(asset);
    if (done != null) return done;

    dir.createSync(recursive: true);
    final part = _partFor(asset);
    _removeOthers(keep: part.path);

    var have = part.existsSync() ? part.lengthSync() : 0;
    if (asset.size > 0 && have > asset.size) {
      part.deleteSync();
      have = 0;
    }
    // Lo que falta, más otra copia entera que hace el instalador, más margen.
    final needed = (asset.size - have) + asset.size + 30 * 1000 * 1000;
    final free = await freeBytes?.call(dir.path);
    if (free != null && free < needed) {
      throw DownloadException(DownloadFailure.noSpace, '$needed');
    }

    if (asset.size == 0 || have < asset.size) {
      // Un corte a mitad se reintenta solo, desde donde iba.
      for (var attempt = 0; ; attempt++) {
        final before = part.existsSync() ? part.lengthSync() : 0;
        try {
          await _fetch(asset, part, onProgress);
          break;
        } on DownloadException catch (e) {
          if (e.failure != DownloadFailure.network) rethrow;
          final now = part.existsSync() ? part.lengthSync() : 0;
          if (now > before) attempt = 0; // Avanza: no es un intento perdido.
          if (attempt >= 2) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 500 << attempt));
          if (_cancelled) throw const DownloadCancelled();
        }
      }
    }

    onVerifying?.call();
    if (!await _isValid(part, asset)) {
      part.deleteSync();
      throw const DownloadException(DownloadFailure.corrupt);
    }
    return part.renameSync(fileFor(asset).path);
  }

  Future<void> _fetch(
    ReleaseAsset asset,
    File part,
    void Function(int, int)? onProgress,
  ) async {
    final have = part.existsSync() ? part.lengthSync() : 0;
    final http.StreamedResponse response;
    try {
      response = await hosts
          .get(_client, asset.url, {
            'User-Agent': 'Rensi-IPTV',
            'Accept': 'application/octet-stream',
            if (have > 0) 'Range': 'bytes=$have-',
          })
          .timeout(stallTimeout);
    } catch (e) {
      throw DownloadException(DownloadFailure.network, '${e.runtimeType}');
    }
    final resumed = response.statusCode == 206;
    if (!resumed && response.statusCode != 200) {
      if (response.statusCode == 416) {
        part.deleteSync(); // Trozo que ya no vale.
      }
      throw DownloadException(
        DownloadFailure.network,
        'http ${response.statusCode}',
      );
    }
    // Un 200 a una petición parcial trae el archivo entero desde el principio.
    var received = resumed ? have : 0;
    final total = asset.size > 0
        ? asset.size
        : received + (response.contentLength ?? 0);
    final RandomAccessFile out;
    try {
      out = part.openSync(mode: resumed ? FileMode.append : FileMode.write);
    } on FileSystemException {
      throw const DownloadException(DownloadFailure.disk);
    }
    try {
      onProgress?.call(received, total);
      await for (final chunk in response.stream.timeout(stallTimeout)) {
        if (_cancelled) throw const DownloadCancelled();
        try {
          out.writeFromSync(chunk);
        } on FileSystemException {
          throw const DownloadException(DownloadFailure.disk);
        }
        received += chunk.length;
        onProgress?.call(received, total);
      }
    } on DownloadCancelled {
      rethrow;
    } on DownloadException {
      rethrow;
    } catch (e) {
      throw DownloadException(DownloadFailure.network, '${e.runtimeType}');
    } finally {
      out.closeSync();
    }
    if (asset.size > 0 && received < asset.size) {
      throw const DownloadException(DownloadFailure.network, 'cut');
    }
  }

  static Future<bool> _isValid(File file, ReleaseAsset asset) async {
    if (asset.size > 0 && file.lengthSync() != asset.size) return false;
    final expected = asset.sha256;
    if (expected == null) return true;
    // En otro hilo: 40 MB en una TV lenta congelarían la interfaz segundos.
    return await _sha256Of(file.path) == expected;
  }

  static Future<String> _sha256Of(String path) => Isolate.run(
    () async => (await sha256.bind(File(path).openRead()).first).toString(),
  );

  /// Restos de otras versiones: cada uno son 40 MB.
  void _removeOthers({required String keep}) {
    for (final e in dir.listSync()) {
      if (e is File && e.path != keep) {
        try {
          e.deleteSync();
        } catch (_) {}
      }
    }
  }
}
