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
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

/// Lleva los vídeos de Drive al reproductor de siempre: dirección local,
/// historial y cola de episodios.
class DrivePlayback {
  DrivePlayback(this.service);

  final DriveService service;

  /// La lista de Drive: aquí se guarda el progreso, se abra desde donde se abra.
  static const playlistId = DriveLink.playlistId;

  static String streamIdOf(String fileId) => DriveLink.streamIdOf(fileId);
  static String? fileIdOf(String streamId) => DriveLink.fileIdOf(streamId);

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
    final link = DriveLink.parse(url);
    if (link != null) {
      // Enviado desde la ficha, sin haber sonado aquí.
      try {
        final p = await DrivePlayback(await DriveService.instance()).proxy();
        final local = p.urlFor(link.fileId, link.fileName, byLink: link.byLink);
        final ip = await lanIp();
        return ip == null ? null : await p.publish(local, ip);
      } catch (_) {
        return null;
      }
    }
    final p = _proxy;
    if (p == null || !p.owns(url)) return null;
    final ip = await lanIp();
    return ip == null ? null : p.publish(url, ip);
  }

  /// [url] solo se puede abrir en este aparato: su nombre en el catálogo o la
  /// dirección del servidor local. Nunca se manda a la TV.
  static bool isPrivate(String url) =>
      DriveLink.isDrive(url) || (_proxy?.owns(url) ?? false);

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
          ? DriveLink.seriesIdOf(v.nameKey)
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

  /// [item] del catálogo listo para el reproductor: misma identidad, con la
  /// dirección local en vez de `gdrive://`. Lo que no es de Drive no cambia.
  static ContentItem playable(ContentItem item, DriveStreamProxy proxy) {
    final link = DriveLink.parse(item.url);
    if (link == null) return item;
    final url = proxy.urlFor(link.fileId, link.fileName, byLink: link.byLink);
    return ContentItem(
      item.id,
      item.name,
      item.imagePath,
      item.contentType,
      description: item.description,
      duration: item.duration,
      coverPath: item.coverPath,
      containerExtension: item.containerExtension,
      season: item.season,
      seriesId: item.seriesId,
      overrideUrl: url,
      // Hay colas que solo traen la dirección: el historial necesita el id.
      m3uItem: M3uItem(
        id: link.streamId,
        playlistId: playlistId,
        url: url,
        contentType: item.contentType,
        name: item.name,
        tvgLogo: item.imagePath.isEmpty ? null : item.imagePath,
        groupTitle: item.m3uItem?.groupTitle,
        categoryId: item.m3uItem?.categoryId,
      ),
    );
  }

  /// Google dice que el archivo ya no está (borrado, o en la papelera).
  Future<bool> isGone(DriveLink link) async {
    final library = service.library;
    try {
      final file =
          await (link.byLink ? library.linkClient : library.client)
              .get(link.fileId);
      return file.trashed;
    } on DriveException catch (e) {
      return e.error == DriveError.notFound;
    }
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
