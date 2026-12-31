/// Analizador puro de las órdenes QA: extras `qa_*`, enlaces `rensi://qa/…` y
/// el archivo `qa-seed.json`. Sin E/S ni Flutter, para poder probarlo entero.
/// Formato y ejemplos en docs/QA.md.
library;

import 'dart:convert';

sealed class QaCommand {
  const QaCommand();
}

/// Orden que no se entendió. [reason] nunca incluye los valores recibidos:
/// pueden llevar credenciales y acaba en logcat.
class QaInvalid extends QaCommand {
  final String reason;
  const QaInvalid(this.reason);
}

class QaSeed extends QaCommand {
  final bool xtream;
  final String url;
  final String? username;
  final String? password;
  final String name;

  /// Vuelve a descargar el catálogo aunque la lista ya exista con contenido.
  final bool refresh;

  const QaSeed({
    required this.xtream,
    required this.url,
    this.username,
    this.password,
    this.name = 'QA',
    this.refresh = false,
  });
}

class QaPref extends QaCommand {
  final String key;

  /// bool, int, double o String.
  final Object value;
  const QaPref(this.key, this.value);
}

enum QaContent { movie, series, live, episode }

class QaOpen extends QaCommand {
  final QaContent type;
  final String id;
  final int season;
  final int episode;

  /// Reproducir directamente en vez de abrir la ficha.
  final bool play;
  const QaOpen(
    this.type,
    this.id, {
    this.season = 1,
    this.episode = 1,
    this.play = false,
  });
}

class QaPlayUrl extends QaCommand {
  final String url;
  final String title;
  final bool live;
  final int? positionMs;
  const QaPlayUrl(this.url, {this.title = 'QA', this.live = false, this.positionMs});
}

enum QaAction { pause, resume, stop, state }

class QaControl extends QaCommand {
  final QaAction action;
  const QaControl(this.action);
}

class QaSeek extends QaCommand {
  final int positionMs;
  const QaSeek(this.positionMs);
}

/// Traduce un intent a órdenes, siempre en este orden: preferencias, siembra y
/// después abrir/reproducir; así un único `am start` puede llevarlo todo.
List<QaCommand> parseQaIntent({
  Map<String, String> extras = const {},
  String? uri,
}) {
  final out = <QaCommand>[];
  if (extras['qa_pref'] case final raw?) {
    for (final pair in raw.split(',')) {
      final eq = pair.indexOf('=');
      out.add(eq <= 0
          ? const QaInvalid('qa_pref: se espera clave=valor')
          : _pref(pair.substring(0, eq).trim(), pair.substring(eq + 1)));
    }
  }
  if (extras['qa_decoder'] case final mode?) {
    out.add(QaPref('video_decoder_mode', mode));
  }

  final refresh = _bool(extras['qa_refresh']);
  if (extras['qa_seed_xtream'] case final raw?) {
    final p = raw.split('|');
    out.add(p.length < 3
        ? const QaInvalid('qa_seed_xtream: se espera url|usuario|clave[|nombre]')
        : _seed(
            xtream: true,
            url: p[0],
            username: p[1],
            password: p[2],
            name: p.length > 3 ? p[3] : null,
            refresh: refresh,
          ));
  }
  if (extras['qa_seed_m3u'] case final raw?) {
    final p = raw.split('|');
    out.add(_seed(
      xtream: false,
      url: p[0],
      name: p.length > 1 ? p[1] : null,
      refresh: refresh,
    ));
  }

  if (extras['qa_open'] case final raw?) out.add(_open(raw, play: false));
  if (extras['qa_play'] case final raw?) out.add(_open(raw, play: true));
  if (extras['qa_play_url'] case final url?) {
    out.add(_playUrl(
      url,
      title: extras['qa_title'],
      live: _bool(extras['qa_live']),
      ms: extras['qa_ms'],
    ));
  }
  if (extras['qa_cmd'] case final raw?) {
    out.add(_control(raw, extras['qa_ms']));
  }
  if (uri != null) out.addAll(_parseUri(uri));
  if (out.isEmpty) out.add(const QaInvalid('extra qa_* desconocido'));
  return out;
}

/// Contenido de `qa-seed.json`: un objeto con `type` (`xtream`/`m3u`), `url`,
/// `username`, `password`, `name`, `refresh` y `prefs` (objeto opcional).
List<QaCommand> parseQaSeedFile(String text) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    // Sin el mensaje original: cita el texto, que lleva la clave.
    return const [QaInvalid('qa-seed.json: JSON no válido')];
  }
  if (json is! Map<String, dynamic>) {
    return const [QaInvalid('qa-seed.json: se espera un objeto')];
  }
  final out = <QaCommand>[];
  if (json['prefs'] case final Map<String, dynamic> prefs) {
    prefs.forEach((key, value) {
      out.add(value is bool || value is num || value is String
          ? QaPref(key, value as Object)
          : const QaInvalid('qa-seed.json: preferencia de tipo no admitido'));
    });
  }
  final type = json['type'] ?? 'xtream';
  if (type != 'xtream' && type != 'm3u') {
    return [...out, const QaInvalid('qa-seed.json: type debe ser xtream o m3u')];
  }
  out.add(_seed(
    xtream: type == 'xtream',
    url: json['url']?.toString() ?? '',
    username: json['username']?.toString(),
    password: json['password']?.toString(),
    name: json['name']?.toString(),
    refresh: json['refresh'] == true,
  ));
  return out;
}

List<QaCommand> _parseUri(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.scheme != 'rensi' || uri.host != 'qa') {
    return const [QaInvalid('enlace no válido')];
  }
  final q = uri.queryParameters;
  final order = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
  switch (order) {
    case 'add-playlist':
      final xtream = q['user'] != null || q['type'] == 'xtream';
      return [
        _seed(
          xtream: xtream,
          url: q['url'] ?? '',
          username: q['user'],
          password: q['pass'],
          name: q['name'],
          refresh: _bool(q['refresh']),
        ),
      ];
    case 'set-pref':
      final key = q['k'] ?? '', value = q['v'];
      return [
        key.isEmpty || value == null
            ? const QaInvalid('set-pref: faltan k y v')
            : _pref(key, value),
      ];
    case 'play' when q['url'] != null:
      return [
        _playUrl(q['url']!, title: q['title'], live: _bool(q['live']), ms: q['ms']),
      ];
    case 'play' || 'open':
      return [
        _open(
          [q['type'] ?? 'movie', q['id'] ?? '', q['s'] ?? '1', q['e'] ?? '1']
              .join('|'),
          play: order == 'play',
        ),
      ];
    default:
      return [_control(order, q['ms'])];
  }
}

QaCommand _seed({
  required bool xtream,
  required String url,
  String? username,
  String? password,
  String? name,
  required bool refresh,
}) {
  final clean = url.trim().replaceAll(RegExp(r'/+$'), '');
  if (!_isHttp(clean)) return const QaInvalid('siembra: url http(s) no válida');
  final user = username?.trim() ?? '', pass = password?.trim() ?? '';
  if (xtream && (user.isEmpty || pass.isEmpty)) {
    return const QaInvalid('siembra: faltan usuario o clave');
  }
  final label = name?.trim() ?? '';
  return QaSeed(
    xtream: xtream,
    url: clean,
    username: xtream ? user : null,
    password: xtream ? pass : null,
    // La app exige nombres de dos caracteres o más.
    name: label.length < 2 ? 'QA' : label,
    refresh: refresh,
  );
}

QaCommand _open(String raw, {required bool play}) {
  final p = raw.split('|');
  final type = QaContent.values.asNameMap()[p[0]];
  if (type == null || p.length < 2 || p[1].isEmpty) {
    return const QaInvalid('se espera movie|id, series|id, live|id '
        'o episode|idSerie|temporada|episodio');
  }
  int at(int i) => p.length > i ? int.tryParse(p[i]) ?? 1 : 1;
  return QaOpen(type, p[1], season: at(2), episode: at(3), play: play);
}

QaCommand _playUrl(String url, {String? title, required bool live, String? ms}) {
  if (!(Uri.tryParse(url)?.hasScheme ?? false)) {
    return const QaInvalid('reproducir: url no válida');
  }
  return QaPlayUrl(
    url,
    title: title == null || title.isEmpty ? 'QA' : title,
    live: live,
    positionMs: ms == null ? null : int.tryParse(ms),
  );
}

QaCommand _control(String raw, String? ms) {
  if (raw == 'seek') {
    final at = int.tryParse(ms ?? '');
    return at == null || at < 0
        ? const QaInvalid('seek: falta ms')
        : QaSeek(at);
  }
  final action = QaAction.values.asNameMap()[raw];
  return action == null
      ? const QaInvalid('orden desconocida')
      : QaControl(action);
}

/// El tipo se deduce del texto; `s:` delante fuerza cadena (`s:1`).
QaPref _pref(String key, String raw) {
  final Object value = switch (raw) {
    'true' => true,
    'false' => false,
    _ when raw.startsWith('s:') => raw.substring(2),
    _ => int.tryParse(raw) ?? double.tryParse(raw) ?? raw,
  };
  return QaPref(key, value);
}

bool _bool(String? v) => v == '1' || v == 'true';

bool _isHttp(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}
