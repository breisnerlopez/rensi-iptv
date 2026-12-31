import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/http_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Guía que el panel Xtream da canal a canal, para cuando no hay guía guardada.
///
/// Todo pasa por [EpgService]: 4 peticiones a la vez como mucho, nada se repite
/// antes de 30 minutos (un canal SIN guía tampoco) y, tras 5 fallos seguidos,
/// 5 minutos sin preguntar.
class EpgPanel {
  EpgPanel(this.playlist, {Future<List<EpgEntry>?> Function(String)? short})
      : _short = EpgService(
          short ?? _shortFetch(playlist),
          maxFailures: 5,
        ),
        _full = EpgService(
          (id) => _table(playlist, id),
          maxConcurrent: 1,
          maxFailures: 3,
        );

  final Playlist playlist;
  final EpgService _short, _full;

  /// El servicio de la guía corta, para quien pregunta por su cuenta (En vivo):
  /// así la caché y los límites son los mismos en toda la app.
  EpgService get service => _short;

  static EpgPanel? _current;

  /// El de la lista activa, o null si no es Xtream. Uno solo por lista: la
  /// caché y los límites se comparten entre la rejilla y la miniguía.
  static EpgPanel? of(Playlist? playlist) {
    if (playlist == null ||
        playlist.type != PlaylistType.xtream ||
        (playlist.url ?? '').isEmpty) {
      return null;
    }
    final now = _current;
    if (now != null &&
        now.playlist.id == playlist.id &&
        now.playlist.url == playlist.url &&
        now.playlist.username == playlist.username &&
        now.playlist.password == playlist.password) {
      return now;
    }
    return _current = EpgPanel(playlist);
  }

  /// Lo que se emite y los siguientes (unas cuatro entradas).
  Future<List<EpgEntry>> short(String streamId, {bool Function()? wanted}) =>
      _short.entriesFor(streamId, wanted: wanted);

  /// La programación completa del canal, con el pasado que conserve el panel.
  Future<List<EpgEntry>> full(String streamId, {bool Function()? wanted}) =>
      _full.entriesFor(streamId, wanted: wanted);

  static Future<List<EpgEntry>?> Function(String) _shortFetch(Playlist p) {
    // Con la lista activa se reutiliza su repositorio (y sus cabeceras).
    final repo = AppState.currentPlaylist?.id == p.id
        ? AppState.xtreamCodeRepository
        : null;
    return repo != null
        ? repo.getShortEpg
        : (id) => _query(p, 'get_short_epg', id, const {'limit': '4'});
  }

  static Future<List<EpgEntry>?> _table(Playlist p, String id) =>
      _query(p, 'get_simple_data_table', id, const {});

  static Future<List<EpgEntry>?> _query(Playlist p, String action,
      String streamId, Map<String, String> extra) async {
    try {
      final uri = Uri.parse('${p.url}/player_api.php').replace(
        queryParameters: {
          'username': p.username ?? '',
          'password': p.password ?? '',
          'action': action,
          'stream_id': streamId,
          ...extra,
        },
      );
      final r = await HttpService.get(uri,
          timeout: const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      return parse(utf8.decode(r.bodyBytes, allowMalformed: true), streamId);
    } catch (e) {
      debugPrint('[EPG] $action: ${scrubCredentials(e)}');
      return null;
    }
  }

  /// `{"epg_listings": […]}` o la lista a secas, según el panel.
  static List<EpgEntry> parse(String body, String streamId) {
    final decoded = jsonDecode(body);
    final list = decoded is Map ? decoded['epg_listings'] : decoded;
    return [
      if (list is List)
        for (final e in list)
          if (e is Map<String, dynamic>)
            if (EpgEntry.fromJson(e, streamId) case final entry?) entry,
    ]..sort((a, b) => a.start.compareTo(b.start));
  }
}
