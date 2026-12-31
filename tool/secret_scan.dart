// Busca en el repositorio lo que no debe publicarse: claves (TMDb, Trakt,
// Google, GitHub…), direcciones de la red de casa y cuentas o dominios de
// proveedores de IPTV.
//
//   dart tool/secret_scan.dart                    lo que se subiría ahora
//   dart tool/secret_scan.dart --historial        también lo que ya se borró
//   dart tool/secret_scan.dart --privado ARCHIVO  además, estos textos exactos
//                                                 (uno por línea, FUERA del repo)
//   RENSI_SECRET_LIST=ARCHIVO …                   lo mismo, también en el test
//
// Sale con 1 si encuentra algo. Nunca escribe el secreto: solo dónde está. Un
// falso positivo se marca en su línea con `secret-scan:ignore` y el motivo.
import 'dart:convert';
import 'dart:io';

import 'package:rensi_iptv/security/network_policy.dart';

class Finding {
  const Finding(this.where, this.line, this.rule);
  final String where;
  final int line;
  final String rule;

  @override
  String toString() => '$where:$line  $rule';
}

/// Archivo, FUERA del repo, con los dominios y textos que no deben aparecer.
const privateListVariable = 'RENSI_SECRET_LIST';

const ignoreMark = 'secret-scan:ignore';

final _keys = <String, RegExp>{
  'clave de API de Google': RegExp(r'\bAIza[\w\-]{35}'),
  'secreto de cliente de Google': RegExp(r'\bGOCSPX-[\w\-]{20,}'),
  'cliente OAuth de Google': RegExp(
    r'\b\d{6,}-[a-z0-9]{20,}\.apps\.googleusercontent\.com',
  ),
  'token de Google': RegExp(r'\bya29\.[\w\-]{20,}|\b1//0[\w\-]{20,}'),
  'token de GitHub': RegExp(r'\bgh[pousr]_\w{30,}|\bgithub_pat_\w{30,}'),
  'clave de AWS': RegExp(r'\bAKIA[0-9A-Z]{16}\b'),
  'token de Slack': RegExp(r'\bxox[abprs]-[\w\-]{10,}'),
  // El token de lectura v4 de TMDb es un JWT.
  'JWT (TMDb v4 u otro)': RegExp(r'\beyJ[\w\-]{10,}\.[\w\-]{10,}\.[\w\-]{10,}'),
  'clave privada': RegExp('-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----'),
};

/// TMDb v3: 32 cifras hexadecimales. Se señala siempre: un MD5 legítimo se marca
/// con [ignoreMark].
final _tmdbKey = RegExp(
  r'(?<![0-9a-zA-Z])(?:[0-9a-f]{32}|[0-9A-F]{32})(?![0-9a-zA-Z])',
);

/// Trakt: 64. Un SHA-256 tiene la misma forma, así que se exige que la línea, la
/// anterior o la ruta hablen de una clave.
final _hexKey = RegExp(
  r'(?<![0-9a-fA-F])(?:[0-9a-f]{64}|[0-9A-F]{64})(?![0-9a-fA-F])',
);
/// `0123…ef` repetido: la clave de los ejemplos y de las copias de prueba.
bool _isSequence(String hex) =>
    hex.toLowerCase().replaceAll('0123456789abcdef', '').isEmpty ||
    !hex.contains(RegExp('[1-9a-fA-F]')); // todo ceros
final _aboutKeys = RegExp(
  r'tmdb|themoviedb|trakt|opensubtitles|api[_\-]?key|client[_\-]?(?:id|secret)|token|secret',
  caseSensitive: false,
);

/// Listas de resúmenes de paquetes.
final _lockFile = RegExp(
  r'(?:^|/)(?:pubspec\.lock|package-lock\.json|Package\.resolved|Podfile\.lock)$',
);

final _privateIp = RegExp(
  r'(?<![\w.])(?:10(?:\.\d{1,3}){3}|192\.168(?:\.\d{1,3}){2}|'
  r'172\.(?:1[6-9]|2\d|3[01])(?:\.\d{1,3}){2}|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])(?:\.\d{1,3}){2})'
  r'(?![\w.]*\d)',
);

/// Inventadas, para ejemplos y pruebas. `10.0.2.2` es el PC visto desde el
/// emulador. Una prueba nueva usa una de estas.
const exampleAddresses = {
  '10.0.2.2', '10.0.0.2', '10.0.0.4', '10.0.0.5', '10.0.0.6', '10.0.0.7',
  '10.1.1.1', '10.2.3.4', '10.20.30.40', '10.55.1.2', '10.8.0.2',
  '100.70.1.2',
  '172.20.1.9',
  '192.168.1.1',
  '192.168.1.9',
  '192.168.1.10',
  '192.168.1.20',
  '192.168.1.23', '192.168.1.50', '192.168.1.73', //
};

/// Los números de versión tienen la misma forma que una IP.
final _versionLine = RegExp(
  r'version|revision|\bv?10\.\d+\.\d+\.\d+\s*[)"]?\s*SDK',
  caseSensitive: false,
);

final _url = RegExp(
  r'''\b(?:https?|rtmps?|rtsp|mms|udp)://[^\s"'<>`\\]+''',
  caseSensitive: false,
);
final _streamPath = RegExp(
  r'^/(?:live|movie|series|timeshift)/[^/]+/[^/]+/',
  caseSensitive: false,
);
final _bareStream = RegExp(
  r'^/[^/]+/[^/]+/\d+(?:\.(?:ts|m3u8|mp4|mkv|avi))?$',
  caseSensitive: false,
);
final _accountQuery = RegExp(
  r'(?:^|&)(?:username|password)=',
  caseSensitive: false,
);
final _panelFile = RegExp(
  r'/(?:get|player_api|panel_api|xmltv)\.php$',
  caseSensitive: false,
);

/// Nombres que no son de nadie: los reservados (RFC 2606), los de una sola
/// palabra (`http://host/…`) y los de ejemplo de los tests.
bool isFictionalHost(String host) {
  final h = host.toLowerCase();
  if (h.isEmpty || !h.contains('.') || h.contains(r'$')) return true;
  if (InternetAddress.tryParse(h) case final ip?) {
    // De documentación (RFC 5737) y de la propia máquina; las de casa tienen su
    // regla.
    return ip.isLoopback ||
        ip.isMulticast ||
        h.startsWith(RegExp(r'192\.0\.2\.|198\.51\.100\.|203\.0\.113\.')) ||
        _privateIp.hasMatch(h);
  }
  if (RegExp(r'\.(?:example|invalid|test|localhost|local)$').hasMatch(h)) {
    return true;
  }
  if (RegExp(r'(?:^|\.)example\.(?:com|org|net)$').hasMatch(h)) return true;
  return _testHosts.contains(h);
}

const _testHosts = {
  'a.b', 'h.com', 'x.com', 'x.tv', 'host.tv', 'ejemplo.tv', 'm.com',
  'stream-url.com', 'legacy.com', //
};

/// Por qué [url] parece de un proveedor, o null.
String? providerUrl(String url) {
  final uri = Uri.tryParse(url.replaceAll(RegExp(r'[).,;\]}]+$'), ''));
  if (uri == null || isFictionalHost(uri.host) || isSecureService(uri.host)) {
    return null;
  }
  if (_streamPath.hasMatch(uri.path) ||
      _bareStream.hasMatch(uri.path) ||
      _accountQuery.hasMatch(uri.query) ||
      uri.userInfo.contains(':')) {
    return 'cuenta de un proveedor dentro de una dirección';
  }
  // Puertos típicos de los paneles; las webs normales no llevan ninguno.
  if (_panelFile.hasMatch(uri.path) ||
      (uri.hasPort && uri.port != 80 && uri.port != 443)) {
    return 'servidor de un proveedor';
  }
  return null;
}

/// Todo lo que hay en [line]. [private] son textos exactos de fuera del repo.
Iterable<String> rulesIn(
  String line, {
  String path = '',
  String previous = '',
  List<String> private = const [],
}) sync* {
  if (line.contains(ignoreMark)) return;
  for (final MapEntry(key: name, value: pattern) in _keys.entries) {
    if (pattern.hasMatch(line)) yield name;
  }
  if (!_lockFile.hasMatch(path)) {
    bool real(RegExp key) =>
        key.allMatches(line).any((m) => !_isSequence(m[0]!));
    if (real(_tmdbKey) ||
        (real(_hexKey) &&
            [line, previous, path].any(_aboutKeys.hasMatch))) {
      yield 'clave hexadecimal (TMDb v3 / Trakt)';
    }
    if (!_versionLine.hasMatch(line) &&
        _privateIp
            .allMatches(line)
            .any((m) => !exampleAddresses.contains(m[0]))) {
      yield 'dirección de una red privada';
    }
    for (final m in _url.allMatches(line)) {
      if (providerUrl(m[0]!) case final why?) {
        yield why;
        break;
      }
    }
  }
  final lower = private.isEmpty ? '' : line.toLowerCase();
  if (private.any(lower.contains)) yield 'texto de la lista privada';
}

/// Null si [bytes] no son texto.
String? _text(List<int> bytes) {
  if (bytes.take(8000).contains(0)) return null;
  return utf8.decode(bytes, allowMalformed: true);
}

Future<List<String>> _git(List<String> args, String root) async {
  final r = await Process.run(
    'git',
    args,
    workingDirectory: root,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (r.exitCode != 0) throw StateError('git ${args.first}: ${r.stderr}');
  return const LineSplitter().convert(r.stdout as String);
}

/// Lo que se subiría: seguido por git o nuevo sin ignorar.
Future<List<Finding>> scanTree(
  String root, {
  List<String> private = const [],
}) async {
  final out = <Finding>[];
  final files = await _git([
    '-c', 'core.quotePath=false', //
    'ls-files', '--cached', '--others', '--exclude-standard',
  ], root);
  for (final path in files.toSet()) {
    final file = File('$root/$path');
    if (!file.existsSync()) continue; // borrado sin confirmar, o enlace roto
    for (final rule in rulesIn(path, private: private)) {
      out.add(Finding(path, 0, '$rule (en el nombre)'));
    }
    final text = _text(file.readAsBytesSync());
    if (text == null) continue;
    var previous = '';
    for (final (i, line) in const LineSplitter().convert(text).indexed) {
      final rules =
          rulesIn(line, path: path, previous: previous, private: private);
      previous = line;
      for (final rule in rules.toList()) {
        out.add(Finding(path, i + 1, rule));
      }
    }
  }
  return out;
}

/// Lo que alguna vez se añadió, aunque ya no esté: en un repo público sigue a
/// la vista de quien mire el historial.
Future<List<Finding>> scanHistory(
  String root, {
  List<String> private = const [],
}) async {
  final git = await Process.start('git', [
    '-c', 'core.quotePath=false', //
    'log', '--all', '-p', '--unified=0', '--no-color', '--no-renames',
    '--no-ext-diff', '--format=\x01%h',
  ], workingDirectory: root);
  final errors = git.stderr.drain<void>();
  final out = <Finding>[];
  final seen = <String>{};
  var commit = '', path = '', line = 0, inHeader = false;
  await for (final raw
      in git.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
    if (raw.startsWith('\x01')) {
      commit = raw.substring(1);
    } else if (raw.startsWith('diff --git ')) {
      inHeader = true;
    } else if (inHeader && raw.startsWith('+++ ')) {
      path = raw.startsWith('+++ b/') ? raw.substring(6) : raw.substring(4);
    } else if (raw.startsWith('@@ ')) {
      inHeader = false;
      line = int.parse(RegExp(r'\+(\d+)').firstMatch(raw)![1]!);
    } else if (!inHeader && raw.startsWith('+')) {
      for (final rule in rulesIn(
        raw.substring(1),
        path: path,
        private: private,
      )) {
        // La misma línea repetida en otra confirmación no es otro hallazgo.
        if (seen.add('$path|$rule|${raw.hashCode}')) {
          out.add(Finding('$commit $path', line, rule));
        }
      }
      line++;
    }
  }
  await errors;
  if (await git.exitCode != 0) throw StateError('git log falló');
  return out;
}

/// Textos exactos y dominios sueltos (`panel.tv`), uno por línea; `#` comenta.
List<String> readPrivateList(String path) => [
  for (final l in File(path).readAsLinesSync())
    // Con menos letras saldría en cualquier parte.
    if (l.trim().length >= 5 && !l.trimLeft().startsWith('#'))
      l.trim().toLowerCase(),
];

/// La lista de [privateListVariable]; vacía si no está puesta. Si lo está y no
/// se puede leer, falla: callarlo daría por bueno un repositorio sin mirar.
List<String> privateListFromEnvironment() {
  final path = Platform.environment[privateListVariable] ?? '';
  return path.isEmpty ? const [] : readPrivateList(path);
}

Future<void> main(List<String> args) async {
  final at = args.indexOf('--privado');
  final fromEnv = privateListFromEnvironment();
  if (at >= 0 && at + 1 >= args.length) {
    stderr.writeln('--privado necesita un archivo');
    exit(64);
  }
  final private = [...fromEnv, if (at >= 0) ...readPrivateList(args[at + 1])];
  final history = args.contains('--historial');
  final found = history
      ? await scanHistory('.', private: private)
      : await scanTree('.', private: private);
  found.forEach(stdout.writeln);
  stdout.writeln(
    found.isEmpty
        ? 'Sin secretos${history ? ' en el historial' : ''}.'
        : '${found.length} hallazgo(s).',
  );
  exitCode = found.isEmpty ? 0 : 1;
}
