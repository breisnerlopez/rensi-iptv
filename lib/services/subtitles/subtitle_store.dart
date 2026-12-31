// Subtítulos descargados, guardados por título: volver a ver algo no gasta otra
// descarga ni necesita red.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';

class SubtitleStore {
  SubtitleStore({Future<Directory> Function()? root}) : _root = root ?? _defaultRoot;

  final Future<Directory> Function() _root;

  /// Títulos que se conservan; al pasar de aquí se borran los más antiguos.
  static const int maxTitles = 200;

  static Future<Directory> _defaultRoot() async => Directory(
      '${(await getApplicationSupportDirectory()).path}/subtitles');

  Future<Directory> _dirOf(String title) async => Directory(
      '${(await _root()).path}/${sha1.convert(utf8.encode(title))}');

  /// Lo guardado para [title]; vacío si no hay nada o no se puede leer.
  Future<List<OnlineSubtitle>> list(String title) async {
    try {
      final dir = await _dirOf(title);
      if (!await dir.exists()) return const [];
      final result = <OnlineSubtitle>[];
      await for (final f in dir.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        final Object? m;
        try {
          m = jsonDecode(await f.readAsString());
        } on FormatException {
          continue; // índice a medio escribir
        }
        if (m is! Map || m['id'] is! int || m['language'] is! String) continue;
        result.add(OnlineSubtitle(
          fileId: m['id'] as int,
          language: m['language'] as String,
          release: '${m['release'] ?? ''}',
          hearingImpaired: m['hi'] == true,
          aiTranslated: m['ai'] == true,
          saved: true,
        ));
      }
      return result;
    } on Exception {
      return const [];
    }
  }

  Future<String?> read(String title, int fileId) async {
    try {
      final f = File('${(await _dirOf(title)).path}/$fileId.srt');
      return await f.exists() ? await f.readAsString() : null;
    } on Exception {
      return null;
    }
  }

  Future<void> save(String title, OnlineSubtitle s, String text) async {
    final dir = await _dirOf(title);
    await dir.create(recursive: true);
    // El índice, al final: si algo se corta, no queda anunciado algo a medias.
    await File('${dir.path}/${s.fileId}.srt').writeAsString(text, flush: true);
    await File('${dir.path}/${s.fileId}.json').writeAsString(
        jsonEncode({
          'id': s.fileId,
          'language': s.language,
          'release': s.release,
          'hi': s.hearingImpaired,
          'ai': s.aiTranslated,
        }),
        flush: true);
    await _prune(await _root());
  }

  static Future<void> _prune(Directory root) async {
    final dirs = await root.list().where((e) => e is Directory).toList();
    if (dirs.length <= maxTitles) return;
    final dated = [for (final d in dirs) (d, (await d.stat()).modified)]
      ..sort((a, b) => a.$2.compareTo(b.$2));
    for (final (d, _) in dated.take(dirs.length - maxTitles)) {
      await d.delete(recursive: true);
    }
  }
}
