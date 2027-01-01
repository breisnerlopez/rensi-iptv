import 'dart:async';

import 'package:android_intent_plus/android_intent.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:url_launcher/url_launcher.dart';

/// Vídeos que se prueban antes de pasar a la búsqueda.
const _maxCandidates = 5;

/// Claves de YouTube en el orden en que se prueban. La del proveedor ([panel])
/// va detrás de los tráileres de TMDb, que se mantienen al día, y delante de los
/// avances.
List<String> trailerCandidates({
  required List<TmdbVideo> videos,
  required String language,
  String? panel,
}) {
  final ranked = TmdbVideo.ranked(videos, language);
  return {
    for (final v in ranked)
      if (v.isTrailer) v.key,
    ?panel,
    for (final v in ranked)
      if (!v.isTrailer) v.key,
  }.take(_maxCandidates).toList();
}

/// Abre tráileres en YouTube. La app de YouTube no dice si el vídeo falló, así
/// que antes se pregunta si sigue existiendo.
class TrailerService {
  TrailerService({http.Client? client, this.timeout = _timeout})
    : _client = client;

  static const _timeout = Duration(milliseconds: 1500);
  static const _tvApp = 'com.google.android.youtube.tv';

  final http.Client? _client;
  final Duration timeout;

  /// Cierto solo si YouTube asegura que el vídeo no existe o es privado. Un 401
  /// es «no se puede incrustar»: en la app sí se ve. Los bloqueos por región o
  /// edad no los cuenta. Solo sale la clave del vídeo, y solo al pulsar.
  Future<bool> isGone(String key) async {
    final uri = Uri.https('www.youtube.com', '/oembed', {
      'format': 'json',
      'url': watchUri(key).toString(),
    });
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final code = (await (_client?.get(uri) ?? http.get(uri)).timeout(
          timeout,
        )).statusCode;
        if (code != 429 && code < 500) {
          return code == 400 || code == 403 || code == 404;
        }
      } catch (_) {
        /* fallo temporal: se repite una vez */
      }
    }
    return false;
  }

  static Uri watchUri(String key) =>
      Uri.https('www.youtube.com', '/watch', {'v': key});

  static Uri searchUri(String query) =>
      Uri.https('www.youtube.com', '/results', {'search_query': query});

  Future<bool> open(String key, {required bool tv}) async {
    final uri = watchUri(key);
    return tv &&
            await _inTvApp(
              AndroidIntent(
                action: 'android.intent.action.VIEW',
                data: uri.toString(),
                package: _tvApp,
              ),
            ) ||
        await _launch(uri);
  }

  Future<bool> search(String query, {required bool tv}) async =>
      tv &&
          await _inTvApp(
            AndroidIntent(
              action: 'android.intent.action.SEARCH',
              package: _tvApp,
              arguments: {'query': query},
            ),
          ) ||
      await _launch(searchUri(query));

  /// Por su nombre: un navegador instalado podría quedarse con el enlace.
  Future<bool> _inTvApp(AndroidIntent intent) async {
    try {
      if (!(await intent.canResolveActivity() ?? false)) return false;
      await intent.launch();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _launch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
