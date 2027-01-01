import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

/// Un título del grupo tal como está en MI catálogo. Cada miembro tiene su
/// proveedor: lo que viaja es la identidad común (TMDb), y esto es dónde la
/// tengo yo. Nunca sale del aparato.
@immutable
class GroupTarget {
  const GroupTarget._(this.playlistId, this.type,
      {this.movie, this.series, this.file});

  final String playlistId;
  final ContentType type;
  final VodStream? movie;
  final SeriesStream? series;
  final M3uItem? file;

  String get id => movie?.streamId ?? series?.seriesId ?? file!.id;
  String get name => movie?.name ?? series?.name ?? file?.name ?? '';
  String get image => movie?.streamIcon ?? series?.cover ?? file?.tvgLogo ?? '';
  String? get categoryId =>
      movie?.categoryId ?? series?.categoryId ?? file?.categoryId;

  ContentItem _build(String? url) => ContentItem(
        file?.url ?? id,
        name,
        image,
        type,
        containerExtension: movie?.containerExtension,
        vodStream: movie,
        seriesStream: series,
        m3uItem: file,
        overrideUrl: url,
      );

  /// Para pintar la tarjeta. No sirve para reproducir: no lleva dirección, y
  /// así dibujar una fila no compone ninguna con las credenciales.
  ContentItem get card => _build('');

  /// Para abrirlo. Hay que llamarlo con su lista ya apuntada
  /// ([GroupCatalog.open]): la dirección se compone con las credenciales de la
  /// lista activa.
  ContentItem item() => _build(null);
}

/// El cruce de unas claves del grupo con mi catálogo.
@immutable
class GroupCross {
  const GroupCross({this.open = const {}, this.hidden = const {}});

  /// Clave → dónde lo tengo. Solo lo que se puede enseñar ahora.
  final Map<String, GroupTarget> open;

  /// Lo que no debe asomar en este aparato (categoría oculta, bloqueada o de
  /// adultos, o título de adultos): ni en filas ni en la cuenta de «No está en
  /// tu proveedor».
  final Set<String> hidden;

  bool shows(String key) => !hidden.contains(key);
}

/// Cruza lo que llega del grupo con MI catálogo y con el control parental de
/// este aparato. Solo lee la base local: ni una petición a la red ni al
/// proveedor.
class GroupCatalog {
  GroupCatalog(this.service, {AppDatabase? db}) : _db = db;

  final GroupService service;
  final AppDatabase? _db;
  AppDatabase get db => _db ?? getIt<AppDatabase>();

  static const _chunk = 400;

  static Iterable<List<T>> _chunks<T>(Iterable<T> all) sync* {
    final list = all.toList();
    for (var i = 0; i < list.length; i += _chunk) {
      yield list.sublist(
          i, i + _chunk > list.length ? list.length : i + _chunk);
    }
  }

  /// La lista del grupo (`movie|603`, `tv|1399`) contra mi catálogo.
  Future<GroupCross> crossList(List<GroupListItem> items) async {
    final filter = await HomeFilter.load();
    final open = <String, GroupTarget>{};
    final hidden = <String>{
      for (final i in items)
        if (isAdultTitle(i.title)) i.key,
    };

    final movies = {
      for (final i in items)
        if (!i.isShow && i.tmdb > 0) 'm:${i.tmdb}': i.key,
    };
    if (movies.isNotEmpty) {
      final found = await _targets(await service.progress.locate(movies.keys));
      for (final e in found.entries) {
        open[movies[e.key]!] = e.value;
      }
    }

    final shows = {
      for (final i in items)
        if (i.isShow && i.tmdb > 0) i.tmdb: i.key,
    };
    final preferred = AppState.currentPlaylist?.id;
    for (final ids in _chunks(shows.keys)) {
      final rows = await (db.select(db.seriesStreams)
            ..where((s) => s.tmdbId.isIn(ids)))
          .get();
      for (final r in rows) {
        final key = shows[r.tmdbId];
        if (key == null) continue;
        final old = open[key];
        // Si está en varias listas, la activa: se abre sin cambiar de cuenta.
        if (old != null &&
            (old.playlistId == preferred || r.playlistId != preferred)) {
          continue;
        }
        open[key] = GroupTarget._(r.playlistId, ContentType.series,
            series: SeriesStream.fromDriftSeriesStream(r));
      }
    }
    return _filtered(open, hidden, filter);
  }

  /// Claves de actividad (`m:603`, `e:1399:1:3`, `mt:título:año`) contra mi
  /// catálogo. De un episodio se abre la ficha de su serie.
  Future<GroupCross> crossActivity(List<GroupActivity> items) async {
    final filter = await HomeFilter.load();
    final hidden = <String>{
      for (final a in items)
        if (isAdultTitle(a.title)) a.key,
    };
    final open = await _targets(
        await service.progress.locate([for (final a in items) a.key]));
    return _filtered(open, hidden, filter);
  }

  GroupCross _filtered(
      Map<String, GroupTarget> open, Set<String> hidden, HomeFilter filter) {
    final shown = <String, GroupTarget>{};
    for (final e in open.entries) {
      final t = e.value;
      if (hidden.contains(e.key)) continue;
      if (filter.shows(t.playlistId, t.categoryId, t.type) &&
          !isAdultTitle(t.name)) {
        shown[e.key] = t;
      } else {
        hidden.add(e.key);
      }
    }
    return GroupCross(open: shown, hidden: hidden);
  }

  /// Las filas completas de lo localizado, por tandas y por lista.
  Future<Map<String, GroupTarget>> _targets(
      Map<String, TraktLocalTarget> located) async {
    final out = <String, GroupTarget>{};
    final byPlaylist = <String, Map<String, TraktLocalTarget>>{};
    for (final e in located.entries) {
      (byPlaylist[e.value.playlistId] ??= {})[e.key] = e.value;
    }
    for (final p in byPlaylist.entries) {
      final pid = p.key;
      final movieIds = <String>{}, seriesIds = <String>{};
      for (final t in p.value.values) {
        final series = t.seriesId;
        if (series != null) {
          seriesIds.add(series);
        } else if (t.type == ContentType.vod) {
          movieIds.add(t.streamId);
        }
      }
      final movies = <String, VodStream>{};
      final files = <String, M3uItem>{};
      final series = <String, SeriesStream>{};
      for (final ids in _chunks(movieIds)) {
        final rows = await (db.select(db.vodStreams)
              ..where((t) => t.playlistId.equals(pid) & t.streamId.isIn(ids)))
            .get();
        for (final r in rows) {
          movies[r.streamId] = VodStream.fromDriftVodStream(r);
        }
        final missing = [
          for (final id in ids)
            if (!movies.containsKey(id)) id,
        ];
        if (missing.isEmpty) continue;
        final m3u = await (db.select(db.m3uItems)
              ..where((t) => t.playlistId.equals(pid) & t.id.isIn(missing)))
            .get();
        for (final r in m3u) {
          files[r.id] = M3uItem.fromData(r);
        }
      }
      for (final ids in _chunks(seriesIds)) {
        final rows = await (db.select(db.seriesStreams)
              ..where((t) => t.playlistId.equals(pid) & t.seriesId.isIn(ids)))
            .get();
        for (final r in rows) {
          series[r.seriesId] = SeriesStream.fromDriftSeriesStream(r);
        }
      }
      for (final e in p.value.entries) {
        final t = e.value;
        final show = t.seriesId == null ? null : series[t.seriesId];
        if (show != null) {
          out[e.key] = GroupTarget._(pid, ContentType.series, series: show);
        } else if (movies[t.streamId] case final m?) {
          out[e.key] = GroupTarget._(pid, ContentType.vod, movie: m);
        } else if (files[t.streamId] case final f?) {
          out[e.key] = GroupTarget._(pid, ContentType.vod, file: f);
        }
      }
    }
    return out;
  }

  /// Si [item] (de la lista [playlistId]) se puede contar al grupo: lo de una
  /// categoría oculta, bloqueada o de adultos no sale del aparato, se haya dado
  /// el PIN o no. La misma regla que Trakt.
  static Future<bool> canRecommend(ContentItem item, String? playlistId,
      {String? category}) async {
    if (playlistId == null || isAdultTitle(item.name)) return false;
    try {
      final filter = await HomeFilter.load();
      return category == null
          ? filter.isPublicItem(playlistId, item)
          : filter.isPublic(playlistId, category, item.contentType);
    } catch (_) {
      return false; // sin poder saberlo, no sale
    }
  }

  /// Abre [target]. Si es de otra de mis listas, apunta a ella en el mismo
  /// tick antes de navegar y vuelve a la activa al cerrar, como «Mi lista».
  /// Falso si su lista ya no existe.
  static Future<bool> open(
      GroupTarget target, FutureOr<void> Function(ContentItem) onOpen) async {
    final previous = AppState.currentPlaylist;
    if (previous?.id == target.playlistId) {
      await onOpen(target.item());
      return true;
    }
    final Playlist? origin;
    try {
      origin = await PlaylistService.getPlaylistById(target.playlistId);
    } catch (_) {
      return false;
    }
    if (origin == null) return false;
    final search = GlobalSearchService()..repointTo(origin);
    try {
      await onOpen(target.item());
    } finally {
      if (previous != null) search.repointTo(previous);
    }
    return true;
  }
}
