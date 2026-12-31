import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/tmdb_cast_resolver.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'discovery_library.dart';
import 'discovery_models.dart';
import 'discovery_storage.dart';

/// Lo que TMDb dice de una película o serie, reducido a lo que se usa aquí.
class TmdbRelated {
  const TmdbRelated({
    required this.recommended,
    this.collectionId,
    this.collectionName,
    this.lastAired,
    this.lastAiredOn,
  });

  /// Recomendados y, detrás, similares; sin repetidos ni contenido para adultos.
  final List<WantedTitle> recommended;
  final int? collectionId;
  final String? collectionName;

  /// Último episodio EMITIDO (no anunciado) de una serie.
  final EpisodeKey? lastAired;
  final DateTime? lastAiredOn;
}

class TmdbSaga {
  const TmdbSaga(this.name, this.parts);
  final String name;

  /// Por fecha de estreno.
  final List<WantedTitle> parts;
}

/// Cliente de TMDb del descubrimiento. Una petición por título (recomendados,
/// similares y saga vienen juntos), guardada en disco [ttl]; en fila de uno en
/// uno, y con un tope por sesión para que un error nunca se convierta en una
/// avalancha.
class DiscoveryTmdb {
  DiscoveryTmdb({
    required this.storage,
    http.Client? client,
    Future<String?> Function()? credential,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
  })  : _client = client ?? http.Client(),
        _credential = credential ?? TmdbCredentialsService.getCredential,
        _now = now ?? DateTime.now,
        _delay = delay ?? Future<void>.delayed;

  static const _api = 'https://api.themoviedb.org/3';
  static const _qa = bool.fromEnvironment('RENSI_QA');

  /// Solo en compilaciones QA: dirección del simulado (vacía = TMDb real).
  static const qaBaseKey = 'qa_base_tmdb';

  /// Los tests no pueden fijar constantes de compilación.
  @visibleForTesting
  static bool? debugQa;

  static const ttl = Duration(days: 7);

  /// Lo que no se encontró se vuelve a buscar antes: puede ser un estreno.
  static const missTtl = Duration(days: 2);
  static const maxPerSession = 150;
  static const _gap = Duration(milliseconds: 120);
  static const _timeout = Duration(seconds: 8);
  static const _prefix = 'tmdb_';

  final DiscoveryStorage storage;
  final http.Client _client;
  final Future<String?> Function() _credential;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;

  int requests = 0;
  DateTime? _pausedUntil;

  /// Clave rechazada: no insistir con ella.
  String? _rejected;
  Future<void> _queue = Future.value();

  Future<(String base, String key)?> _access() async {
    if (debugQa ?? _qa) {
      final raw = (await SharedPreferences.getInstance()).get(qaBaseKey);
      final uri = Uri.tryParse(raw is String ? raw.trim() : '');
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        final base = (raw as String).trim().replaceAll(RegExp(r'/+$'), '');
        return (base, await _safeCredential() ?? 'qa');
      }
    }
    final key = await _safeCredential();
    return key == null ? null : (_api, key);
  }

  Future<String?> _safeCredential() async {
    try {
      return await _credential();
    } catch (_) {
      return null; // almacén seguro inaccesible
    }
  }

  /// Hay clave y no la han rechazado.
  Future<bool> get isAvailable async {
    final a = await _access();
    return a != null && a.$2 != _rejected;
  }

  static String _tag(Locale l) =>
      l.countryCode == null ? l.languageCode : '${l.languageCode}-${l.countryCode}';

  /// Null: sin clave, sin red, límite alcanzado o no existe. Nunca lanza.
  Future<Map<String, dynamic>?> _get(
    String path,
    Map<String, String> params,
  ) {
    final run = _queue.then((_) => _fetch(path, params));
    _queue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<Map<String, dynamic>?> _fetch(
    String path,
    Map<String, String> params,
  ) async {
    final access = await _access();
    if (access == null || access.$2 == _rejected) return null;
    final until = _pausedUntil;
    if (until != null && _now().isBefore(until)) return null;
    if (requests >= maxPerSession) return null;
    if (requests > 0) await _delay(_gap);
    requests++;
    final (base, key) = access;
    final bearer = key.startsWith('eyJ') || key.length > 80;
    try {
      final r = await _client.get(
        Uri.parse('$base/$path').replace(
          queryParameters: {...params, if (!bearer) 'api_key': key},
        ),
        headers: {if (bearer) 'Authorization': 'Bearer $key'},
      ).timeout(_timeout);
      if (r.statusCode == 401) _rejected = key;
      if (r.statusCode == 429 || r.statusCode >= 500) {
        final s = int.tryParse(r.headers['retry-after'] ?? '') ?? 60;
        _pausedUntil = _now().add(Duration(seconds: s.clamp(5, 3600)));
      }
      // 404: el id ya no existe. Se guarda como «nada» para no repetirlo.
      if (r.statusCode == 404) return const {};
      if (r.statusCode != 200) return null;
      final v = jsonDecode(utf8.decode(r.bodyBytes));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      // Sin detalles: la dirección lleva la clave. Con la red caída, los demás
      // de esta tanda fallarían igual, de 8 en 8 segundos.
      _pausedUntil = _now().add(const Duration(seconds: 30));
      return null;
    }
  }

  Future<Map<String, dynamic>?> _cached(
    String name,
    Future<Map<String, dynamic>?> Function() load, {
    bool cachedOnly = false,
  }) async {
    final hit = await storage.read('$_prefix$name');
    final at = hit?['at'];
    if (hit != null && at is int) {
      final age =
          _now().difference(DateTime.fromMillisecondsSinceEpoch(at));
      final life = hit['v'] == null ? missTtl : ttl;
      if (!age.isNegative && age < life) {
        final v = hit['v'];
        return v is Map<String, dynamic> ? v : const {};
      }
    }
    final fresh = cachedOnly ? null : await load();
    if (fresh == null) {
      // Sin red: mejor lo de hace un mes que nada.
      final old = hit?['v'];
      return old is Map<String, dynamic> ? old : null;
    }
    await storage.write('$_prefix$name', {
      'at': _now().millisecondsSinceEpoch,
      'v': fresh.isEmpty ? null : fresh,
    });
    return fresh;
  }

  Future<void> prune() => storage.prune(_prefix,
      maxAge: const Duration(days: 60), keep: 300);

  // ── Consultas ─────────────────────────────────────────────────────────────

  Future<TmdbRelated?> related(
    int id, {
    required bool series,
    required Locale locale,
    bool cachedOnly = false,
  }) async {
    final v = await _cached(
      cachedOnly: cachedOnly,
      '${series ? 'tv' : 'movie'}_${id}_${_tag(locale)}',
      () async {
        final j = await _get('${series ? 'tv' : 'movie'}/$id', {
          'language': _tag(locale),
          'append_to_response': 'recommendations,similar',
        });
        return j == null || j.isEmpty ? j : _shrink(j, id, series);
      },
    );
    if (v == null || v.isEmpty) return null;
    final c = v['c'], l = v['l'];
    return TmdbRelated(
      recommended: _titles(v['r']),
      collectionId: c is List && c.length == 2 ? c[0] as int? : null,
      collectionName: c is List && c.length == 2 ? c[1] as String? : null,
      lastAired: l is List && l.length == 3 ? (l[0] as int, l[1] as int) : null,
      lastAiredOn: l is List && l.length == 3 && l[2] is String
          ? DateTime.tryParse(l[2] as String)
          : null,
    );
  }

  static Map<String, dynamic> _shrink(
    Map<String, dynamic> j,
    int self,
    bool series,
  ) {
    final seen = <int>{self};
    final items = <List<Object?>>[];
    for (final block in ['recommendations', 'similar']) {
      final results = (j[block] as Map?)?['results'];
      if (results is List) items.addAll(_rows(results, series, seen));
    }
    final c = j['belongs_to_collection'], l = j['last_episode_to_air'];
    return {
      'r': items,
      if (c is Map && c['id'] is int) 'c': [c['id'], '${c['name'] ?? ''}'],
      if (l is Map && l['season_number'] is int && l['episode_number'] is int)
        'l': [l['season_number'], l['episode_number'], l['air_date']],
    };
  }

  static List<List<Object?>> _rows(
          List<dynamic> results, bool series, Set<int> seen) =>
      [
        for (final r in results)
          if (r is Map && r['id'] is int && r['adult'] != true)
            if (seen.add(r['id'] as int))
              [
                r['id'],
                r[series ? 'name' : 'title'] ?? '',
                r[series ? 'original_name' : 'original_title'],
                _year(r[series ? 'first_air_date' : 'release_date']),
              ],
      ];

  static int? _year(Object? date) => date is String && date.length >= 4
      ? int.tryParse(date.substring(0, 4))
      : null;

  static List<WantedTitle> _titles(Object? rows) => [
        if (rows is List)
          for (final r in rows)
            if (r is List && r.length == 4 && r[0] is int)
              WantedTitle(
                tmdb: r[0] as int,
                title: '${r[1] ?? ''}',
                original: r[2] is String ? r[2] as String : null,
                year: r[3] is int ? r[3] as int : null,
              ),
      ];

  Future<TmdbSaga?> saga(int collectionId, {required Locale locale}) async {
    final v = await _cached('saga_${collectionId}_${_tag(locale)}', () async {
      final j =
          await _get('collection/$collectionId', {'language': _tag(locale)});
      if (j == null || j.isEmpty) return j;
      final parts = [
        if (j['parts'] is List)
          for (final p in j['parts'] as List) if (p is Map) p,
      ]..sort((a, b) {
          // Sin fecha, anunciada: al final.
          String d(Map p) =>
              '${p['release_date'] ?? ''}'.isEmpty ? '9' : '${p['release_date']}';
          return d(a).compareTo(d(b));
        });
      return {'n': '${j['name'] ?? ''}', 'p': _rows(parts, false, {})};
    });
    if (v == null || v.isEmpty) return null;
    return TmdbSaga('${v['n'] ?? ''}', _titles(v['p']));
  }

  /// Id de TMDb por título y año, solo si la coincidencia es fiable (el mismo
  /// criterio que las fichas y el casting).
  Future<int?> identify(
    String title, {
    int? year,
    required bool series,
    required Locale locale,
  }) async {
    final clean = title.trim();
    if (clean.isEmpty) return null;
    final v = await _cached(
      'id_${series ? 'tv' : 'movie'}_${_hash('$clean|${year ?? ''}')}',
      () async {
        final j = await _get('search/${series ? 'tv' : 'movie'}', {
          'query': clean,
          'include_adult': 'false',
          'language': _tag(locale),
          if (year != null) (series ? 'first_air_date_year' : 'year'): '$year',
        });
        if (j == null) return null;
        final type = series ? TmdbMediaType.tv : TmdbMediaType.movie;
        final results = <TmdbSearchResult>[
          if (j['results'] is List)
            for (final r in j['results'] as List)
              if (r is Map<String, dynamic> &&
                  r['id'] is int &&
                  r['adult'] != true)
                TmdbSearchResult.fromTmdbJson(
                    {...r, 'media_type': series ? 'tv' : 'movie'}),
        ];
        final best = TmdbCastResolver.pickBest(results, clean, year, type);
        return best == null ? const {} : {'id': best.id};
      },
    );
    final id = v?['id'];
    return id is int ? id : null;
  }

  /// FNV-1a: `String.hashCode` cambia de una ejecución a otra.
  static String _hash(String s) {
    var h = 0x811c9dc5;
    for (final b in utf8.encode(s.toLowerCase())) {
      h = ((h ^ b) * 0x01000193) & 0xffffffff;
    }
    return '${h.toRadixString(16)}_${s.length}';
  }
}
