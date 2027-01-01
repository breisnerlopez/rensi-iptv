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

enum QaAction { pause, resume, stop, state, reset, keep, texts, focusables, audio }

class QaControl extends QaCommand {
  final QaAction action;
  const QaControl(this.action);
}

class QaSeek extends QaCommand {
  final int positionMs;
  const QaSeek(this.positionMs);
}

/// Tecla mantenida: [key] es un código de Android o su nombre (`DPAD_DOWN`).
class QaHold extends QaCommand {
  final String key;
  final int ms;
  const QaHold(this.key, this.ms);
}

/// Letras que el motor dejó en blanco; deja la hoja en pantalla [ms]. Con [heal],
/// antes recrea la superficie.
class QaGlyphs extends QaCommand {
  final int ms;
  final bool heal;
  const QaGlyphs(this.ms, {this.heal = false});
}

/// Rompe la hoja de control para que actúe el remedio (ver GlyphGuard).
class QaGlyphsBreak extends QaCommand {
  const QaGlyphsBreak();
}

/// Pierde de verdad las letras nuevas durante [ms] y cambia el tamaño del texto a
/// [scale] para que las haya (ver `rensi_qa_glyphs.c`).
class QaGlyphsLose extends QaCommand {
  final int ms;
  final double scale;
  const QaGlyphsLose(this.ms, this.scale);
}

/// Una tanda de letras nuevas por cuadro durante [ms] (ver QaGlyphStress).
class QaGlyphStressRun extends QaCommand {
  final int ms;
  const QaGlyphStressRun(this.ms);
}

/// Pausa en un fotograma concreto.
class QaFrame extends QaCommand {
  final int number;
  const QaFrame(this.number);
}

class QaLocale extends QaCommand {
  final String code;
  const QaLocale(this.code);
}

/// Publica o retira las filas de Google TV y «Seguir viendo».
class QaTvRows extends QaCommand {
  final bool on;
  const QaTvRows(this.on);
}

/// Escribe [text] letra a letra en el buscador, sin pantalla, y mide.
class QaSearchProbe extends QaCommand {
  final String text;
  const QaSearchProbe(this.text);
}

/// Hace como si el dictado hubiera devuelto [text].
class QaVoice extends QaCommand {
  final String text;
  const QaVoice(this.text);
}

/// Catálogo sintético escrito directamente en la base de datos, sin red.
class QaSeedDb extends QaCommand {
  final int movies, series, live;

  /// Panel del que saldrían carátulas y vídeos (los ids son los de fake_panel.py).
  final String url;
  const QaSeedDb({
    this.movies = 40000,
    this.series = 5000,
    this.live = 2900,
    this.url = 'http://127.0.0.1:8799',
  });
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
  if (extras['qa_surface'] case final surface?) {
    out.add(const {'plano', 'textura', 'auto'}.contains(surface)
        ? QaPref('video_surface', surface)
        : const QaInvalid('qa_surface: plano, textura o auto'));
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
    out.add(_control(raw, extras['qa_ms'], extras['qa_arg']));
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
      return [
        _control(
          order,
          q['ms'],
          switch (order) {
            'hold' => q['key'],
            'frame' => q['n'],
            'tv-rows' => q['on'],
            'locale' => q['code'],
            'voice-result' || 'search-probe' => q['text'],
            'seed-db' => [q['movies'], q['series'], q['live'], q['url']]
                .map((v) => v ?? '')
                .join('|'),
            _ => null,
          },
        ),
      ];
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

QaCommand _control(String raw, String? ms, [String? arg]) {
  final at = int.tryParse(ms ?? '');
  switch (raw) {
    case 'seek':
      return at == null || at < 0 ? const QaInvalid('seek: falta ms') : QaSeek(at);
    case 'hold':
      return arg == null || arg.isEmpty || at == null || at <= 0 || at > 60000
          ? const QaInvalid('hold: faltan tecla y ms (1-60000)')
          : QaHold(arg, at);
    case 'glyphs-stress':
      return QaGlyphStressRun((at ?? 60000).clamp(1000, 300000));
    case 'glyphs-lose':
      return QaGlyphsLose((at ?? 1500).clamp(0, 3000), double.tryParse(arg ?? '') ?? 1.15);
    case 'glyphs-break':
      return const QaGlyphsBreak();
    case 'glyphs' || 'glyphs-heal':
      return QaGlyphs((at ?? 0).clamp(0, 20000), heal: raw == 'glyphs-heal');
    case 'frame':
      final n = int.tryParse(arg ?? '');
      return n == null || n < 0 ? const QaInvalid('frame: falta n') : QaFrame(n);
    case 'tv-rows':
      return QaTvRows(_bool(arg));
    case 'locale':
      return RegExp(r'^[a-z]{2}$').hasMatch(arg ?? '')
          ? QaLocale(arg!)
          : const QaInvalid('locale: código de dos letras');
    case 'voice-result':
      return (arg ?? '').trim().isEmpty
          ? const QaInvalid('voice-result: falta text')
          : QaVoice(arg!);
    case 'search-probe':
      return (arg ?? '').trim().isEmpty
          ? const QaInvalid('search-probe: falta text')
          : QaSearchProbe(arg!);
    case 'seed-db':
      final p = (arg ?? '').split('|');
      int count(int i, int otherwise) =>
          (p.length > i ? int.tryParse(p[i]) : null)?.clamp(0, 200000) ??
          otherwise;
      final url = p.length > 3 ? p[3].replaceAll(RegExp(r'/+$'), '') : '';
      if (url.isNotEmpty && !_isHttp(url)) {
        return const QaInvalid('seed-db: url no válida');
      }
      const base = QaSeedDb();
      return QaSeedDb(
        movies: count(0, base.movies),
        series: count(1, base.series),
        live: count(2, base.live),
        url: url.isEmpty ? base.url : url,
      );
  }
  // `dump-state` y `keep-real-playlist` son los nombres del plan.
  final name = switch (raw) {
    'dump-state' => 'state',
    'audio-probe' => 'audio',
    'keep-real-playlist' => 'keep',
    _ => raw,
  };
  final action = QaAction.values.asNameMap()[name];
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
