import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

/// Lleva los vídeos de Drive al reproductor de siempre: dirección local,
/// historial y cola de episodios.
class DrivePlayback {
  DrivePlayback(this.service);

  final DriveService service;

  /// Partición del historial para los vídeos de Drive. No es una lista real:
  /// así el progreso no se mezcla con el de ninguna fuente.
  static const playlistId = '__drive__';
  static const _prefix = 'drive:';

  static String streamIdOf(String fileId) => '$_prefix$fileId';
  static String? fileIdOf(String streamId) =>
      streamId.startsWith(_prefix) ? streamId.substring(_prefix.length) : null;

  static Playlist get playlist => Playlist(
        id: playlistId,
        name: 'Google Drive',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026),
      );

  static DriveStreamProxy? _proxy;
  static Future<DriveStreamProxy>? _starting;
  static String? _proxyBase;

  /// El servidor se comparte entre reproducciones y vive mientras la app: en el
  /// teléfono, cerrar el reproductor no puede cortar lo que se envió a la TV.
  /// Solo escucha en 127.0.0.1; ver [castUrlFor].
  Future<DriveStreamProxy> proxy() async {
    final running = _proxy;
    if (running != null && _proxyBase == service.config.apiBase) return running;
    return _starting ??= () async {
      try {
        await running?.stop();
        final p = await DriveStreamProxy.start(
          apiBase: service.config.apiBase,
          apiKey: service.config.apiKey,
          token: ({rejected}) =>
              service.auth.accessToken(DriveGrant.library, rejected: rejected),
        );
        _proxyBase = service.config.apiBase;
        return _proxy = p;
      } finally {
        _starting = null;
      }
    }();
  }

  @visibleForTesting
  static Future<String?> Function() lanIp = DriveConsentServer.lanIp;

  /// Para «enviar a la TV»: la dirección con la que la TV puede abrir el vídeo
  /// de Drive que aquí se reproduce como [url] (el `id`/`url` del elemento), o
  /// null si [url] no es de Drive o no hay red local. Se pide al ENVIAR y otra
  /// vez al reintentar: la IP del teléfono puede haber cambiado.
  static Future<String?> castUrlFor(String url) async {
    final p = _proxy;
    if (p == null || !p.owns(url)) return null;
    final ip = await lanIp();
    return ip == null ? null : p.publish(url, ip);
  }

  /// Al terminar el envío. Si no se llama, se cierra solo a los 15 minutos sin
  /// que nadie pida nada.
  static void endCast() => _proxy?.unpublish();

  static Future<void> stopProxy() async {
    final p = _proxy;
    _proxy = null;
    await p?.stop();
  }

  ContentItem itemFor(DriveVideo v, DriveStreamProxy proxy) {
    final url = proxy.urlFor(v.id, v.fileName, byLink: v.byLink);
    final type =
        v.kind == DriveVideoKind.episode ? ContentType.series : ContentType.vod;
    return ContentItem(
      // Como en las listas M3U, el id del elemento es su dirección (la usa
      // «enviar a la TV»); el historial usa el id estable de `m3uItem`.
      url,
      v.displayTitle,
      v.poster,
      type,
      description: v.overview.isEmpty ? null : v.overview,
      duration: v.duration,
      containerExtension: v.extension,
      season: v.season,
      seriesId: v.kind == DriveVideoKind.episode
          ? '$_prefix${v.seriesKey}'
          : null,
      overrideUrl: url,
      m3uItem: M3uItem(
        id: streamIdOf(v.id),
        playlistId: playlistId,
        url: url,
        contentType: type,
        name: v.displayTitle,
      ),
    );
  }

  static const _maxQueue = 60;

  /// Un episodio arrastra los siguientes de su serie; lo demás va solo.
  List<DriveVideo> queueFor(DriveVideo v) {
    final episodes = service.library.seriesOf(v)?.episodes;
    final at = episodes?.indexWhere((e) => e.id == v.id) ?? -1;
    if (episodes == null || at < 0) return [v];
    if (episodes.length <= _maxQueue) return episodes;
    final from = (at - 5).clamp(0, episodes.length - _maxQueue);
    return episodes.sublist(from, from + _maxQueue);
  }

  /// Un vídeo por su identificador, esté o no en el índice (historial
  /// restaurado de otra instalación).
  Future<DriveVideo> resolve(String fileId) async {
    await service.library.load();
    final known = service.library.byId(fileId);
    if (known != null) return known;
    if (!service.libraryConnected) {
      throw const DriveException(DriveError.notConnected);
    }
    final client = service.library.client;
    final file = await client.get(fileId);
    final parent = file.parents.firstOrNull;
    final siblings =
        parent == null ? null : await client.listChildren(parent);
    return DriveVideo.fromFile(file, siblings: siblings ?? const []);
  }

  /// «Seguir viendo» de Drive: una entrada por película o serie.
  static Future<List<WatchHistory>> continueWatching() async =>
      collapseSeriesByLatest(resumableFrom(
        await WatchHistoryService().getContinueWatching(playlistId),
      ));

  static Future<WatchHistory?> historyOf(DriveVideo v) =>
      WatchHistoryService().getWatchHistory(playlistId, streamIdOf(v.id));
}
