// Cliente de la API REST de OpenSubtitles (api.opensubtitles.com/api/v1).
//
// Reglas de su documentación que condicionan el código:
// - `Api-Key` y `User-Agent: <App> v<versión>` en todas las peticiones; con otro
//   formato de User-Agent responde 403.
// - Parámetros en minúsculas y ORDENADOS: si no, redirige y tarda el doble.
// - 5 peticiones por segundo; al pasarse, 429 con `ratelimit-reset`.
// - Buscar no gasta cupo. Lo gasta `POST /download`, no bajar el fichero; el
//   enlace que devuelve caduca a las 3 horas. Cupo agotado: 406.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';

class OpenSubtitlesDownload {
  const OpenSubtitlesDownload({required this.link, this.remaining});
  final Uri link;

  /// Descargas que quedan en el periodo actual.
  final int? remaining;
}

class OpenSubtitlesClient {
  OpenSubtitlesClient({
    required this.apiKey,
    required this.userAgent,
    Uri? base,
    http.Client? httpClient,
  })  : base = base ?? Uri.parse('https://api.opensubtitles.com/api/v1'),
        _http = httpClient ?? http.Client();

  final String apiKey;
  final String userAgent;
  final Uri base;
  final http.Client _http;

  static const Duration timeout = Duration(seconds: 15);

  /// Un `.srt` de verdad no llega a 1 MB: más que esto no es un subtítulo.
  static const int maxBytes = 5 * 1024 * 1024;

  Map<String, String> get _headers =>
      {'Api-Key': apiKey, 'User-Agent': userAgent, 'Accept': 'application/json'};

  /// Película: [tmdbId]. Episodio: [parentTmdbId] + [season] + [episode].
  /// Sin identificador se busca por texto.
  Future<List<OnlineSubtitle>> search({
    int? tmdbId,
    int? parentTmdbId,
    int? season,
    int? episode,
    String? query,
    List<String> languages = const [],
  }) async {
    final params = <String, String>{
      if (episode != null) 'episode_number': '$episode',
      if (languages.isNotEmpty)
        'languages': (languages.map((l) => l.toLowerCase()).toSet().toList()..sort())
            .join(','),
      if (parentTmdbId != null) 'parent_tmdb_id': '$parentTmdbId',
      if (tmdbId == null && parentTmdbId == null && query != null)
        'query': query.trim().toLowerCase(),
      if (season != null) 'season_number': '$season',
      if (tmdbId != null) 'tmdb_id': '$tmdbId',
    };
    final response = await _send(() => _http.get(
        base.replace(path: '${base.path}/subtitles', queryParameters: params),
        headers: _headers));
    final data = _json(response)['data'];
    if (data is! List) return const [];
    return [
      for (final row in data)
        if (row is Map && row['attributes'] is Map)
          if (_subtitle(row['attributes'] as Map) case final s?) s,
    ];
  }

  static OnlineSubtitle? _subtitle(Map<dynamic, dynamic> a) {
    final files = a['files'];
    // Varios ficheros = película partida en CD: no encaja con un solo vídeo.
    if (files is! List || files.length != 1 || files.first is! Map) return null;
    final id = (files.first as Map)['file_id'];
    final language = a['language'];
    if (id is! num || language is! String) return null;
    return OnlineSubtitle(
      fileId: id.toInt(),
      language: language.toLowerCase(),
      release: '${a['release'] ?? ''}'.trim(),
      downloads: a['download_count'] is num
          ? (a['download_count'] as num).toInt()
          : 0,
      hearingImpaired: a['hearing_impaired'] == true,
      aiTranslated: a['ai_translated'] == true || a['machine_translated'] == true,
    );
  }

  /// Pide el enlace de descarga. ESTO gasta una descarga del cupo.
  Future<OpenSubtitlesDownload> requestDownload(int fileId) async {
    final response = await _send(() => _http.post(
        base.replace(path: '${base.path}/download'),
        headers: {..._headers, 'Content-Type': 'application/json'},
        body: jsonEncode({'file_id': fileId, 'sub_format': 'srt'})));
    final body = _json(response);
    final link = Uri.tryParse('${body['link'] ?? ''}');
    if (link == null || !link.hasScheme) {
      throw const OnlineSubtitlesException(OnlineSubtitlesError.network);
    }
    final left = body['remaining'];
    return OpenSubtitlesDownload(
        link: link, remaining: left is num && left >= 0 ? left.toInt() : null);
  }

  /// Baja el texto. La clave no viaja a este enlace: puede ser otro servidor.
  Future<String> download(Uri link) async {
    final response =
        await _send(() => _http.get(link, headers: {'User-Agent': userAgent}));
    final bytes = response.bodyBytes;
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const OnlineSubtitlesException(OnlineSubtitlesError.network);
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  }

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    for (var attempt = 0;; attempt++) {
      final http.Response r;
      try {
        r = await request().timeout(timeout);
      } on Exception {
        // Sin el detalle: podría arrastrar la URL o las cabeceras a un registro.
        throw const OnlineSubtitlesException(OnlineSubtitlesError.network);
      }
      if (r.statusCode == 200) return r;
      if (r.statusCode == 429 && attempt == 0) {
        final wait = int.tryParse(r.headers['ratelimit-reset'] ?? '') ?? 1;
        if (wait <= 3) {
          await Future<void>.delayed(Duration(seconds: wait < 1 ? 1 : wait));
          continue;
        }
      }
      throw OnlineSubtitlesException(switch (r.statusCode) {
        429 => OnlineSubtitlesError.rateLimited,
        406 => OnlineSubtitlesError.quota,
        401 || 403 => OnlineSubtitlesError.badKey,
        _ => OnlineSubtitlesError.network,
      });
    }
  }

  static Map<String, dynamic> _json(http.Response r) {
    try {
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      if (body is Map<String, dynamic>) return body;
    } on FormatException {/* no era JSON */}
    throw const OnlineSubtitlesException(OnlineSubtitlesError.network);
  }

  void close() => _http.close();
}
