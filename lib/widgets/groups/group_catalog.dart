import 'dart:async';
import 'dart:convert';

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
import 'package:rensi_iptv/services/parental_categories.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/trakt_library.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Un título del grupo tal como está en MI catálogo. Cada miembro tiene su
/// proveedor: lo que viaja es la identidad común (TMDb), y esto es dónde la
/// tengo yo. Nunca sale del aparato.
@immutable
class GroupTarget {
  const GroupTarget._(this.playlistId, this.type,
      {this.movie,
      this.series,
      this.file,
      this.listSeries,
      this.followable = true});

  GroupTarget _manual() => GroupTarget._(playlistId, type,
      movie: movie,
      series: series,
      file: file,
      listSeries: listSeries,
      followable: false);

  /// Una serie de una lista M3U: allí las series no tienen más que esto.
  final ({String id, String name, String cover, String? categoryId})?
      listSeries;

  /// Falso si lo tengo solo porque lo emparejé a mano en su ficha: se puede
  /// abrir, pero «Seguir donde lo dejó…» no sabe encontrar el episodio.
  final bool followable;

  final String playlistId;
  final ContentType type;
  final VodStream? movie;
  final SeriesStream? series;
  final M3uItem? file;

  String get id =>
      movie?.streamId ?? series?.seriesId ?? listSeries?.id ?? file!.id;
  String get name =>
      movie?.name ?? series?.name ?? listSeries?.name ?? file?.name ?? '';
  String get image =>
      movie?.streamIcon ??
      series?.cover ??
      listSeries?.cover ??
      file?.tvgLogo ??
      '';
  String? get categoryId =>
      movie?.categoryId ??
      series?.categoryId ??
      listSeries?.categoryId ??
      file?.categoryId;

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
  const GroupCross(
      {this.open = const {}, this.hidden = const {}, this.known = true});

  /// Falso si mi catálogo aún no está cargado (recién instalada la app, o
  /// descargándose la lista): lo que no aparece en [open] no es que falte, es
  /// que todavía no se sabe. No se dice «No está en tu proveedor».
  final bool known;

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
    final wanted = <(bool, int), List<String>>{
      for (final i in items)
        if (i.tmdb > 0) (i.isShow, i.tmdb): [i.key],
    };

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
    await _applyManual(open, wanted, followable: true);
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
    final wanted = <(bool, int), List<String>>{};
    for (final a in items) {
      final ref = TraktRef.fromKey(a.key);
      final tmdb = ref?.tmdb;
      if (ref == null || tmdb == null || tmdb <= 0) continue;
      (wanted[(ref.kind != TraktKind.movie, tmdb)] ??= []).add(a.key);
    }
    await _applyManual(open, wanted, followable: false);
    return _filtered(open, hidden, filter);
  }

  /// Lo que el usuario emparejó a mano en una ficha («Corregir coincidencia»)
  /// manda sobre lo automático, en los dos sentidos: un título que mi catálogo
  /// trae sin identidad (o con otra) y que yo até a esta cuenta como lo que se
  /// recomienda; y uno que el catálogo ata a ella pero yo dije que no lo es.
  ///
  /// [wanted]: (es serie, id de TMDb) → las claves del grupo que lo piden.
  Future<void> _applyManual(
    Map<String, GroupTarget> open,
    Map<(bool, int), List<String>> wanted, {
    required bool followable,
  }) async {
    if (wanted.isEmpty) return;
    final manual = await _manualMatches();
    if (manual.isEmpty) return;
    final tmdbOf = <String, int>{
      for (final e in wanted.entries)
        for (final k in e.value) k: e.key.$2,
    };
    // Lo que el catálogo ata a este título pero yo corregí a otro (o a
    // ninguno, 0): no es ese.
    open.removeWhere((key, t) {
      final mine = manual[(t.playlistId, t.type == ContentType.series, t.id)];
      return mine != null && mine != tmdbOf[key];
    });
    // Lo que yo até a mano a un título que se pide.
    final preferred = AppState.currentPlaylist?.id;
    final add = <String, TraktLocalTarget>{};
    for (final e in manual.entries) {
      final (pid, isShow, id) = e.key;
      for (final key in wanted[(isShow, e.value)] ?? const <String>[]) {
        final has = open[key]?.playlistId ?? add[key]?.playlistId;
        // Si ya lo tengo, solo gana la copia de la lista activa.
        if (has != null && (has == preferred || pid != preferred)) continue;
        add[key] = TraktLocalTarget(
          playlistId: pid,
          streamId: isShow ? '' : id,
          seriesId: isShow ? id : null,
          title: '',
          type: isShow ? ContentType.series : ContentType.vod,
        );
      }
    }
    if (add.isEmpty) return;
    // Solo lo que sigue existiendo en el catálogo: una corrección de un título
    // que el proveedor ya retiró no abre nada.
    for (final e in (await _targets(add)).entries) {
      open[e.key] = followable ? e.value : e.value._manual();
    }
  }

  /// (lista, es serie, id en el catálogo) → id de TMDb elegido a mano; 0 =
  /// «ninguna coincidencia es correcta». Lo guardan las fichas.
  static Future<Map<(String, bool, String), int>> _manualMatches() async {
    try {
      final raw = (await SharedPreferences.getInstance()).get('tmdb.matches');
      final json = raw is String ? jsonDecode(raw) : null;
      if (json is! Map) return const {};
      final out = <(String, bool, String), int>{};
      for (final e in json.entries) {
        final key = '${e.key}';
        final value = e.value;
        if (value is! int) continue;
        for (final (mark, isShow) in [('|tv|', true), ('|movie|', false)]) {
          final at = key.indexOf(mark);
          if (at <= 0) continue;
          out[(key.substring(0, at), isShow, key.substring(at + mark.length))] =
              value;
          break;
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<GroupCross> _filtered(Map<String, GroupTarget> open,
      Set<String> hidden, HomeFilter filter) async {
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
    return GroupCross(
        open: shown,
        hidden: hidden,
        known: shown.isNotEmpty || await _hasCatalogue());
  }

  /// Hay algo de cine o series en la base: el catálogo está cargado.
  Future<bool> _hasCatalogue() async {
    Future<bool> any(TableInfo<Table, dynamic> t) async =>
        (await (db.select(t)..limit(1)).get()).isNotEmpty;
    return await any(db.vodStreams) ||
        await any(db.seriesStreams) ||
        await any(db.m3uItems) ||
        await any(db.m3uSeries);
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
      // Las series de una lista M3U viven en otra tabla.
      final listed = <String, M3uSeriesData>{};
      final unfound = [
        for (final id in seriesIds)
          if (!series.containsKey(id)) id,
      ];
      for (final ids in _chunks(unfound)) {
        final rows = await (db.select(db.m3uSeries)
              ..where((t) => t.playlistId.equals(pid) & t.seriesId.isIn(ids)))
            .get();
        for (final r in rows) {
          listed[r.seriesId] = r;
        }
      }
      for (final e in p.value.entries) {
        final t = e.value;
        final show = t.seriesId == null ? null : series[t.seriesId];
        final plain = t.seriesId == null ? null : listed[t.seriesId];
        if (show != null) {
          out[e.key] = GroupTarget._(pid, ContentType.series, series: show);
        } else if (plain != null) {
          out[e.key] = GroupTarget._(pid, ContentType.series, listSeries: (
            id: plain.seriesId,
            name: plain.name,
            cover: plain.cover ?? '',
            categoryId: plain.categoryId,
          ));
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
  /// el PIN o no. La misma regla que Trakt, y más estricta en un punto: si no
  /// se puede saber de qué categoría es, NO sale.
  static Future<bool> canRecommend(ContentItem item, String? playlistId,
      {String? category, AppDatabase? db}) async {
    if (playlistId == null || isAdultTitle(item.name)) return false;
    try {
      var id = category ?? categoryIdOf(item);
      if (id == null || id.isEmpty) {
        // La ficha se abrió sin la fila del catálogo (búsqueda, historial).
        id = await _categoryOf(db ?? getIt<AppDatabase>(), item, playlistId);
      }
      if (id == null || id.isEmpty) return false;
      final filter = await HomeFilter.load();
      return filter.isPublic(playlistId, id, item.contentType);
    } catch (_) {
      return false; // sin poder saberlo, no sale
    }
  }

  static Future<String?> _categoryOf(
      AppDatabase db, ContentItem item, String playlistId) async {
    if (item.contentType == ContentType.series) {
      final row = await db.findSeriesById(item.id, playlistId);
      if (row != null) return row.categoryId;
      final listed = await (db.select(db.m3uSeries)
            ..where((t) =>
                t.playlistId.equals(playlistId) & t.seriesId.equals(item.id))
            ..limit(1))
          .getSingleOrNull();
      return listed?.categoryId;
    }
    final row = await db.findMovieById(item.id, playlistId);
    if (row != null) return row.categoryId;
    final file = await (db.select(db.m3uItems)
          ..where((t) => t.playlistId.equals(playlistId) & t.id.equals(item.id))
          ..limit(1))
        .getSingleOrNull();
    return file?.categoryId;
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
