import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Un error de red cita la dirección entera, y en IPTV la dirección es la
/// cuenta. `DiagnosticsBoot` filtra lo que se escribe con `debugPrint`, pero no
/// cubre `print`, ni los aislados, ni lo que se enseña: se tacha en origen.
void main() {
  /// Archivos de otros frentes, con el arreglo entregado como parche. Al
  /// aplicarlo hay que borrar la línea de aquí (el test lo pide).
  const pending = <String>{};

  // La app de pruebas lee estas líneas, y sus datos son inventados.
  bool skipped(String path) =>
      path.startsWith('lib/qa/') ||
      path.contains('/l10n/') ||
      path.endsWith('.g.dart');

  final sources = {
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart') && !skipped(f.path))
        f.path: f.readAsStringSync(),
  };

  test('ningún error se escribe ni se enseña sin tachar', () {
    final found = <String, List<int>>{};
    for (final MapEntry(key: path, value: source) in sources.entries) {
      for (final (at, _) in rawErrors(source)) {
        (found[path] ??= []).add(
          '\n'.allMatches(source.substring(0, at)).length + 1,
        );
      }
    }
    expect(
      found.keys.toSet().difference(pending),
      isEmpty,
      reason: 'usa scrubCredentials(e) o e.runtimeType: $found',
    );
    expect(
      pending.difference(found.keys.toSet()),
      isEmpty,
      reason: 'ya arreglado: bórralo de `pending`',
    );
  });

  test('la guarda ve lo que tiene que ver', () {
    for (final bad in [
      r"debugPrint('x: $e');",
      r"debugPrint('x: ${error}');",
      r"print('a' 'b: $err');",
      'debugPrint(e.toString());',
      'Text(snap.error.toString())',
      r"SnackBar(content: Text('falló: $e'))",
      r"RensiToast.show(context, '$error', isError: true);",
      r"log('player', 'algo $url');",
      '_set(CastPhase.error, error: e.toString());',
      r"_error = '$e';",
    ]) {
      expect(rawErrors(bad), isNotEmpty, reason: bad);
    }
    for (final good in [
      r"debugPrint('x: ${scrubCredentials(e)}');",
      r"debugPrint('x: ${e.runtimeType}');",
      r"debugPrint('x: ${_scrub(error)}');",
      r"debugPrint('$count favoritos');",
      r"Text('S$s E$ep')",
      r"debugPrint('$enabled');",
      '_set(CastPhase.error, error: scrubCredentials(e));',
    ]) {
      expect(rawErrors(good), isEmpty, reason: good);
    }
  });

  test('el aviso de una descarga solo lleva su nombre', () {
    final source = sources['lib/services/downloads/download_engine.dart']!;
    final notices = RegExp(
      r"TaskNotification\(\s*\w+,\s*'([^']*)'\s*\)",
    ).allMatches(source).toList();
    expect(notices, hasLength('TaskNotification('.allMatches(source).length));
    expect(notices.map((m) => m[1]).toSet(), {'{displayName}'});
    expect(source, contains('displayName: job.title'));
  });
}

/// Llamadas que escriben o enseñan algo con un error o una dirección en crudo.
Iterable<(int, String)> rawErrors(String source) sync* {
  final sinks = RegExp(
    r'(?<![\w.])(?:debugPrint|print|log|Text|SnackBar|RensiToast\.show)\(',
  );
  const raw = r'(?:e|err|error|ex|exception|url|uri|streamUrl)';
  final leak = RegExp(
    '\\\$$raw\\b(?!\\.)|\\\$\\{$raw(?:\\.toString\\(\\))?\\}|'
    '(?<![\\w])(?:\\w+\\.)*(?:e|err|error|ex)\\.toString\\(\\)',
  );
  // `final url = scrubUrlForDisplay(…)`: ya va tachada.
  final cleanUrl = RegExp(r'\burl = [^;]*\bscrub\w*\(').hasMatch(source);
  for (final m in sinks.allMatches(source)) {
    final lineStart = source.lastIndexOf('\n', m.start) + 1;
    if (source.substring(lineStart, m.start).trimLeft().startsWith('//')) {
      continue;
    }
    var depth = 1, i = m.end;
    while (i < source.length && depth > 0) {
      final c = source[i++];
      if (c == '(') depth++;
      if (c == ')') depth--;
    }
    var call = source.substring(m.end, i);
    if (cleanUrl) call = call.replaceAll(r'$url', '');
    if (leak.hasMatch(call)) yield (m.start, call);
  }
  // Un error guardado para enseñarlo después: `_set(error: e.toString())`.
  final kept = RegExp(
    r'(?<=\b(?:\w*[eE]rror|\w*[mM]essage)\s{0,3}[:=]\s{0,20})'
    r'''(?:(?:e|err|error|ex)\.toString\(\)|["']\$(?:\{)?(?:e|err|error|ex)\}?["'])''',
  );
  for (final m in kept.allMatches(source)) {
    yield (m.start, m[0]!);
  }
}
