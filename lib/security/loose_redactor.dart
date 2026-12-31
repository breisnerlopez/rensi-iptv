/// Secretos que aparecen en un texto **sin** una URL completa alrededor.
///
/// `scrubCredentials` reconstruye cada `esquema://…` y tapa lo que no conoce,
/// pero un error también puede traer la ruta suelta (`uri = /live/USUARIO/…`),
/// la URL codificada dentro de otra, un mapa impreso (`{username: …}`) o una
/// cabecera. Esta es su segunda pasada; no depende de la lista activa.
///
/// Sin estado y sin excepciones: se usa dentro de `ErrorWidget.builder`.
library;

import 'dart:convert';

const _m = '***';

/// `http%3A%2F%2Fservidor%2FUSUARIO…`, hasta donde acaba el valor.
final _encodedUrl = RegExp(
  r'\b([a-z][a-z0-9+.\-]{1,15}%3A%2F%2F)[^\s&"' "'" r'<>,;)\]}]+',
  caseSensitive: false,
);

/// `/live/USUARIO/CLAVE/…` sin servidor delante. La clave llega hasta el
/// siguiente separador o el final.
final _streamPath = RegExp(
  r'(?<!\w)/(live|movie|series|timeshift|hlsr)/[^/\s]{1,200}/[^/\s,;)\]}"'
  "'"
  r']{1,200}',
  caseSensitive: false,
);

/// `//servidor/USUARIO/…` y `servidor:8080/USUARIO/…`.
final _hostPath = RegExp(
  r'(?<![\w:/.@\-])(//[\w.\-]{1,253}(?::\d{1,5})?|'
  r'[\w\-]{1,63}(?:\.[\w\-]{1,63}){1,8}:\d{2,5})/[^\s"'
  "'"
  r'<>]*',
);

/// `usuario:clave@servidor` sin esquema.
final _userInfo = RegExp(r'(?<![\w/@:])[^\s:/@"' "'" r']{1,200}:[^\s/@]{1,200}@(?=[\w\[])');

/// `password=…`, `"token": "…"`, `{username: …}`. Con `:` se exige que la clave
/// abra un mapa o vaya entre comillas: «Password: required» es una frase.
const _names =
    r'(?:user(?:name)?|usuario|pass(?:word|wd|phrase)?|contraseña|clave|pwd|'
    r'pin|(?:(?:access|refresh|id|auth|session|device|client)[_-]?)?'
    r'(?:token|secret)|(?:x-)?api[_-]?key)';
const _value = r'''("(?:[^"\\]|\\.)*"|'[^']*'|[^\s"',;&}\])]+)''';
final _equals = RegExp('(?<![\\w-])($_names)(\\s?=\\s?)$_value',
    caseSensitive: false);
final _mapEntry = RegExp(
    '((?:[{,]\\s*|["\'])$_names["\']?\\s*:\\s*)$_value',
    caseSensitive: false);

/// Cabeceras de autorización.
final _header = RegExp(
  r'\b((?:proxy-)?authorization["' "'" r']?\s*[:=]\s*["' "'" r']?)'
  r'(?:(?:bearer|basic)\s+)?[\w.~+/=\-]{6,}',
  caseSensitive: false,
);

/// `Basic …` y `Bearer …` sin la cabecera delante. «Basic Instinct» es una
/// película y «Basic channels» una frase: decide [_looksLikeToken].
final _looseHeader = RegExp(
  r'\b(basic|bearer)(\s+)([\w.~+/=\-]{8,})',
  caseSensitive: false,
);

/// Lo que tiene forma de testigo: `usuario:clave` en base64, un UUID o hexadecimal
/// largo, letras y cifras revueltas, o un trozo largo que no es una palabra.
bool _looksLikeToken(String value) {
  final text = value.replaceFirst(RegExp(r'[.\-]+$'), '');
  try {
    final plain = utf8.decode(base64.decode(base64.normalize(text)));
    if (plain.contains(':') && !plain.contains(RegExp(r'[\x00-\x1f]'))) {
      return true;
    }
  } on FormatException {
    // No es base64 de un texto.
  }
  if (RegExp(r'^[0-9a-fA-F\-]{32,}$').hasMatch(text)) return true;
  if (RegExp(r'[a-zA-Z]\d+[a-zA-Z]').hasMatch(text)) return true;
  return text.split(RegExp(r'[.\-/]')).any((part) =>
      part.length >= 24 ||
      (part.length >= 12 && RegExp(r'(?=.*\d).*[a-z][A-Z]').hasMatch(part)) ||
      (part.length >= 16 && RegExp(r'\d|[a-z][A-Z]').hasMatch(part)));
}

/// `panel.tv/USUARIO/CLAVE/1.ts` y `panel.tv:8080/…`. Más exigente que
/// [_hostPath]: en un título, «AC/DC», «24/7» y «Rock.FM:101» no son
/// direcciones. Sin ruta no hay cuenta que tapar.
final _bareAddress = RegExp(
  r'(?<![\w:/.@\-])(?://)?((?:[\w\-]{1,63}\.){1,8}[a-z]{2,24}|'
  r'(?:\d{1,3}\.){3}\d{1,3}|localhost)'
  r'(?::\d{2,5}/\S*|(?=/\S*(?:\.\w{2,4}|/\d+|\?\S+)(?:\s|$))/\S+)',
  caseSensitive: false,
);
final _bareUserInfo = RegExp(
  r'(?<![\w/@:])[^\s:/@]{1,200}:[^\s/@]{1,200}@(?=[\w\-]+(?:\.[\w\-]+)+)',
);
final _accountQuery = RegExp(
  r'(?<=[?&])(username|password)=[^\s&]+',
  caseSensitive: false,
);

/// Solo direcciones, para un título: las palabras de una película («Token»,
/// «Password», «Basic»…) no se tocan aunque en un registro delaten un secreto.
String redactAddresses(String text) => text
    .replaceAllMapped(_encodedUrl, (m) => '${m[1]}$_m')
    .replaceAllMapped(_bareAddress, (m) => '${m[1]}/$_m')
    .replaceAllMapped(_streamPath, (m) => '/${m[1]}/$_m/$_m')
    .replaceAllMapped(_accountQuery, (m) => '${m[1]}=$_m')
    .replaceAll(_bareUserInfo, '$_m@');

/// Reconocibles por su forma: Google (acceso, renovación, clave y secreto de
/// cliente), JWT y GitHub.
final _shapes = RegExp(
  r'\bya29\.[\w\-]{4,}|\b1//[\w\-]{8,}|\bAIza[\w\-]{20,}|\bGOCSPX-[\w\-]{8,}|'
  r'\beyJ[\w\-]{8,}(?:\.[\w\-]+){0,2}|\bgh[a-z]_\w{16,}|\bgithub_pat_\w{16,}',
);

String redactLooseSecrets(String text) => text
    .replaceAllMapped(_encodedUrl, (m) => '${m[1]}$_m')
    .replaceAllMapped(_hostPath, (m) => '${m[1]}/$_m')
    .replaceAllMapped(_streamPath, (m) => '/${m[1]}/$_m/$_m')
    .replaceAll(_userInfo, '$_m@')
    .replaceAllMapped(_header, (m) => '${m[1]}$_m')
    .replaceAllMapped(
        _looseHeader,
        (m) => _looksLikeToken(m[3]!) ? '${m[1]}${m[2]}$_m' : m[0]!)
    .replaceAllMapped(_equals, (m) => '${m[1]}${m[2]}${_quoted(m[3]!)}')
    .replaceAllMapped(_mapEntry, (m) => '${m[1]}${_quoted(m[2]!)}')
    .replaceAll(_shapes, _m);

/// Conserva las comillas y lo que no es un secreto.
String _quoted(String value) {
  if (value == 'null' || value == '""' || value == "''") return value;
  final q = value[0];
  return q == '"' || q == "'" ? '$q$_m$q' : _m;
}
