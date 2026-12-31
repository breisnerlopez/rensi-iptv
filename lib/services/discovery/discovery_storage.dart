import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Estado propio del descubrimiento (huellas de episodios, respuestas de TMDb).
/// Son datos que se pueden volver a calcular: viven en archivos y no en la base,
/// y no viajan en la copia de seguridad.
abstract class DiscoveryStorage {
  Future<Map<String, dynamic>?> read(String name);

  /// Null borra.
  Future<void> write(String name, Map<String, dynamic>? value);

  /// Borra lo escrito hace más de [maxAge] y lo más antiguo que pase de [keep].
  Future<void> prune(String prefix, {required Duration maxAge, required int keep});
}

class FileDiscoveryStorage implements DiscoveryStorage {
  FileDiscoveryStorage({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;

  Future<Directory> _dir() async {
    final d = Directory('${(await _directory()).path}/discovery');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<File> _file(String name) async =>
      File('${(await _dir()).path}/${name.replaceAll(RegExp(r'[^\w.-]'), '_')}.json');

  @override
  Future<Map<String, dynamic>?> read(String name) async {
    try {
      final f = await _file(name);
      if (!await f.exists()) return null;
      final v = jsonDecode(await f.readAsString());
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null; // dañado: se vuelve a calcular
    }
  }

  @override
  Future<void> write(String name, Map<String, dynamic>? value) async {
    try {
      final f = await _file(name);
      if (value == null) {
        if (await f.exists()) await f.delete();
        return;
      }
      // Aparte y renombrar: un corte de luz deja el archivo anterior.
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(value), flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      // Sin sitio o sin permiso: se calculará otra vez.
    }
  }

  @override
  Future<void> prune(
    String prefix, {
    required Duration maxAge,
    required int keep,
  }) async {
    try {
      final files = <(File, DateTime)>[
        await for (final f in (await _dir()).list())
          if (f is File && f.uri.pathSegments.last.startsWith(prefix))
            (f, (await f.stat()).modified),
      ]..sort((a, b) => b.$2.compareTo(a.$2));
      final limit = DateTime.now().subtract(maxAge);
      for (final (i, (f, at)) in files.indexed) {
        if (i >= keep || at.isBefore(limit)) await f.delete();
      }
    } catch (_) {
      // Limpieza: si falla, ya se hará.
    }
  }
}

class MemoryDiscoveryStorage implements DiscoveryStorage {
  final Map<String, String> data = {};

  @override
  Future<Map<String, dynamic>?> read(String name) async {
    final raw = data[name];
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  @override
  Future<void> write(String name, Map<String, dynamic>? value) async =>
      value == null ? data.remove(name) : data[name] = jsonEncode(value);

  @override
  Future<void> prune(
    String prefix, {
    required Duration maxAge,
    required int keep,
  }) async {}
}
