import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Quita de un texto todo lo que identifica al usuario o a su proveedor.
///
/// Se apoya en [scrubCredentials] (usuario y contraseña dentro de las URL) y va
/// más allá, porque un informe de diagnóstico sale de la casa: servidores,
/// direcciones IP y MAC, correos, claves sueltas, nombres de archivos de vídeo y
/// los datos literales de las listas guardadas ([learn]).
///
/// Un servidor se sustituye por un alias estable (`servidor-3f2a`): se puede ver
/// si dos errores son del mismo sin saber cuál es.
class SensitiveMask {
  SensitiveMask({this.salt = ''});

  /// Al azar por instalación: sin ella, el alias se podría adivinar probando
  /// nombres de servidores conocidos.
  final String salt;

  final Set<String> _secrets = {};
  final Set<String> _hosts = {};

  /// Servicios públicos que usa cualquier instalación: no delatan nada y saber
  /// cuál falla es media solución.
  static const _publicHosts = {
    'api.github.com', 'github.com', 'objects.githubusercontent.com',
    'release-assets.githubusercontent.com', 'api.themoviedb.org',
    'image.tmdb.org', 'api.trakt.tv', 'trakt.tv', 'www.googleapis.com',
    'oauth2.googleapis.com', 'accounts.google.com', 'api.opensubtitles.com',
    'localhost', '127.0.0.1', //
  };

  /// Esquemas cuyo «servidor» no es una máquina.
  static const _localSchemes = {'rensi', 'package', 'asset', 'dart', 'content'};

  static const _media =
      'mkv|mp4|m4v|avi|mov|ts|m2ts|webm|mpg|mpeg|flv|wmv|'
      'm3u8?|srt|ass|vtt|mp3|aac|json|aipbak';

  static final _url = RegExp(
    r'''([a-zA-Z][a-zA-Z0-9+.\-]*)://(\*\*\*@)?(\[[^\]\s]+\]|[^/:\s?#'")\],;]+)''',
  );
  static final _lookup = RegExp(
    r'''(host lookup: '|address = |host: ?|Host: ?)([^\s',)]+)''',
  );
  static final _assignment = RegExp(
    r'''\b(user(?:name)?|usuario|pass(?:word|wd|phrase)?|contraseña|clave|pwd|'''
    r'''pin|secret|(?:(?:access|refresh|id|auth|session|device|user|client)'''
    r'''[_-]?)?(?:token|secret)|(?:device|user|auth)[_-]?code|'''
    r'''(?:x-)?api[_-]?key|authorization|cookie|mac)'''
    r'''(["']?\s*[:=]\s*)("(?:[^"\\]|\\.)*"|'[^']*'|'''
    r'''(?:(?:bearer|basic)\s+)?[^\s"',;&}\]]+)''',
    caseSensitive: false,
  );

  /// Cabeceras que algunos proveedores usan como clave: se tapan enteras.
  static final _header = RegExp(
    r'''\b(user-?agent|referr?er|x-[\w\-]+)(["']?\s*[:=]\s*["']?)'''
    r'''([^,"'}\]\r\n]+)''',
    caseSensitive: false,
  );

  /// `code=` solo cuando parece de OAuth: «code: 404» sirve para diagnosticar.
  static final _oauthCode = RegExp(
    r'''\b(code)(["']?\s*[:=]\s*["']?)(?=[^\s"',;&}\]]*[A-Za-z/])'''
    r'''(?=[^\s"',;&}\]]*\d)([^\s"',;&}\]]{6,})''',
    caseSensitive: false,
  );

  /// Tokens reconocibles aunque nada diga que lo son: Google y JWT.
  static final _token = RegExp(
    r'\bya29\.[\w\-]+|\b1//[\w\-]{8,}|\b4/0[\w\-]{8,}|'
    r'\beyJ[\w\-]{8,}(?:\.[\w\-]+){0,2}',
  );
  static final _ipv6 = RegExp(
    r'(?<![\w:.])(?:[0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}(?![\w:])',
  );

  /// `servidor.com:8080` sin esquema, que no es `archivo.dart:42`.
  static final _hostPort = RegExp(
    r'(?<![\w./@\-])((?:[a-zA-Z0-9\-]+\.)+([a-zA-Z]{2,})):(\d{2,5})(?![\w:])',
  );
  static const _codeFiles = {
    'dart', 'kt', 'java', 'cc', 'cpp', 'so', 'js', 'json', 'xml', 'html', //
  };

  /// Ruta de Xtream sin servidor delante.
  static final _streamPath = RegExp(
    r'(?<![\w])/(live|movie|series|timeshift)/[^/\s?]+/[^/\s?]+/',
  );
  /// La misma ruta sin esquema: `servidor.com/usuario/clave/1.ts`.
  static final _bareStream = RegExp(
    r'(?<![\w/:.@\-])((?:[\w\-]+\.)+[a-zA-Z]{2,})((?::\d+)?)(?:/[^/\s]+){2,}/'
    '(?:\\d+|[^/\\s]+\\.(?:$_media))(?![\\w/])',
    caseSensitive: false,
  );

  /// Archivos del usuario: también las carpetas las nombra él.
  static final _userFile = RegExp(
    r'''(/(?:storage|sdcard|mnt)/)(?:[^\n"']*/)?[^\s"']*?(\.\w{2,5})?(?=[\s"',;:)\]]|$)''',
  );

  /// Direcciones que la pasada estructural no reconoce como tales: sin esquema
  /// (`//servidor/…`), codificadas, con una barra de menos o de un solo tramo.
  static final _oddUrl = RegExp(
    r'(?<![\w:/])//[^/\s]+\.[^/\s]+/\S+'
    r'|\b[a-z][\w+.\-]*%3a(?:%2f|/){1,2}\S+'
    r'|\b(?:https?|rtmps?|rtsp|udp|rtp):/(?!/)\S+'
    r'|(?<![\w/:.@\-])(?:[\w\-]+\.)+[a-z]{2,}:\d{2,5}/\S+'
    r'|(?<![\w/:.@\-])(?:[\w\-]+\.)+[a-z]{2,}/\S*\?\S+'
    '|(?<![\\w/:.@\\-])(?:[\\w\\-]+\\.)+[a-z]{2,}/[^/\\s]+\\.(?:$_media)\\b',
    caseSensitive: false,
  );
  static final _bearer = RegExp(
    r'\b(bearer|basic)\s+[A-Za-z0-9._~+/=\-]{8,}',
    caseSensitive: false,
  );
  static final _email = RegExp(r'\b[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+\b');
  static final _ipv4 = RegExp(
    r'(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}'
    r'(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\w.]*\d)',
  );
  static final _mac = RegExp(r'\b(?:[0-9a-fA-F]{2}[:\-]){5}[0-9a-fA-F]{2}\b');
  static final _filePath = RegExp(
    r'''(/(?:[^/\n'"]+/)+)([^/\n'"]+)\.('''
    '$_media'
    r''')\b''',
    caseSensitive: false,
  );

  /// Datos de una lista guardada, para tacharlos aparezcan donde aparezcan.
  void learn({String? url, String? username, String? password, String? name}) {
    final uri = url == null ? null : Uri.tryParse(url.trim());
    if (uri != null) {
      if (uri.host.isNotEmpty) _hosts.add(uri.host.toLowerCase());
      for (final key in const ['username', 'password']) {
        _learnSecret(uri.queryParameters[key]);
      }
    }
    _learnSecret(username);
    _learnSecret(password);
    _learnSecret(name);
  }

  // Con menos de cuatro letras se destrozaría cualquier texto; dentro de una
  // URL ya lo tapa la pasada estructural.
  void _learnSecret(String? value) {
    final v = value?.trim() ?? '';
    if (v.length >= 4) _secrets.add(v);
  }

  String alias(String host) {
    final h = host.toLowerCase();
    if (_publicHosts.contains(h) || h == '***') return host;
    final digest = sha256.convert(utf8.encode('$salt|$h')).toString();
    return 'servidor-${digest.substring(0, 4)}';
  }

  String call(Object? input) =>
      (input?.toString() ?? '').split('\n').map(_line).join('\n');

  String _line(String line) {
    if (line.trim().isEmpty) return line;
    var s = scrubCredentials(line);
    s = s.replaceAllMapped(_url, (m) {
      if (_localSchemes.contains(m[1]!.toLowerCase()) || m[1] == 'file') {
        return m[0]!;
      }
      return '${m[1]}://${m[2] ?? ''}${alias(m[3]!)}';
    });
    s = s.replaceAllMapped(_lookup, (m) => '${m[1]}${alias(m[2]!)}');
    s = s.replaceAllMapped(
      _bareStream,
      (m) => '${alias(m[1]!)}${m[2]}/***',
    );
    s = s.replaceAllMapped(_userFile, (m) => '${m[1]}***${m[2] ?? ''}');
    s = s.replaceAll(_oddUrl, '***');
    s = s.replaceAllMapped(
      _hostPort,
      (m) => _codeFiles.contains(m[2]!.toLowerCase())
          ? m[0]!
          : '${alias(m[1]!)}:${m[3]}',
    );
    s = s.replaceAllMapped(_streamPath, (m) => '/${m[1]}/***/***/');
    for (final host in _hosts) {
      s = _literal(s, host, alias(host));
    }
    for (final secret
        in _secrets.toList()..sort((a, b) => b.length.compareTo(a.length))) {
      s = _literal(s, secret, '***');
    }
    return s
        .replaceAllMapped(_header, (m) => '${m[1]}${m[2]}***')
        .replaceAllMapped(_assignment, (m) {
          final quote = RegExp('^["\']').stringMatch(m[3]!) ?? '';
          return '${m[1]}${m[2]}$quote***$quote';
        })
        .replaceAllMapped(_oauthCode, (m) => '${m[1]}${m[2]}***')
        .replaceAll(_token, '***')
        .replaceAllMapped(_bearer, (m) => '${m[1]} ***')
        .replaceAll(_email, '***@***')
        .replaceAll(_mac, '**:**:**')
        .replaceAllMapped(
          _ipv6,
          (m) => m[0]!.length > 4 && InternetAddress.tryParse(m[0]!) != null
              ? '*:*'
              : m[0]!,
        )
        .replaceAllMapped(
          _ipv4,
          (m) => _publicHosts.contains(m[0]) ? m[0]! : '*.*.*.*',
        )
        .replaceAllMapped(_filePath, (m) => '${m[1]}***.${m[3]}');
  }

  /// Solo como palabra suelta: un usuario «live» no debe tachar «liveStream».
  static String _literal(String text, String secret, String mask) =>
      text.replaceAll(
        RegExp(
          '(?<![\\p{L}\\p{N}])${RegExp.escape(secret)}(?![\\p{L}\\p{N}])',
          caseSensitive: false,
          unicode: true,
        ),
        mask,
      );
}
