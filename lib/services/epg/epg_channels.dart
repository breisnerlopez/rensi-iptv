import 'package:drift/drift.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/live/m3u_catchup.dart';

/// Canales en directo de una lista, en versión ligera y en el orden del
/// proveedor. Lee solo las columnas que usa la guía.
class EpgChannels {
  EpgChannels(this._db);
  final AppDatabase _db;

  static final OrderingTerm _rowOrder =
      OrderingTerm(expression: const CustomExpression<int>('rowid'));

  Future<List<EpgChannelRef>> load(String playlistId, PlaylistType type) =>
      type == PlaylistType.xtream ? _xtream(playlistId) : _m3u(playlistId);

  Future<List<EpgChannelRef>> _xtream(String playlistId) async {
    final t = _db.liveStreams;
    final rows = await (_db.selectOnly(t)
          ..addColumns([
            t.streamId, t.name, t.epgChannelId, t.streamIcon, t.categoryId, //
            t.tvArchive, t.tvArchiveDuration, t.channelNumber,
          ])
          ..where(t.playlistId.equals(playlistId))
          ..orderBy([_rowOrder]))
        .get();
    return [
      for (final (i, r) in rows.indexed)
        EpgChannelRef(
          id: r.read(t.streamId)!,
          key: r.read(t.streamId)!,
          name: r.read(t.name) ?? '',
          guideId: r.read(t.epgChannelId) ?? '',
          logo: r.read(t.streamIcon) ?? '',
          category: r.read(t.categoryId),
          archiveDays: (r.read(t.tvArchive) ?? 0) > 0
              ? r.read(t.tvArchiveDuration) ?? 0
              : 0,
          number: switch (r.read(t.channelNumber)) {
            final n? when n != 0 => n,
            _ => i + 1,
          },
        ),
    ];
  }

  Future<List<EpgChannelRef>> _m3u(String playlistId) async {
    final t = _db.m3uItems;
    final rows = await (_db.selectOnly(t)
          ..addColumns(
              [t.id, t.name, t.tvgId, t.tvgLogo, t.categoryId, t.tvgShift, t.tvgRec])
          ..where(t.playlistId.equals(playlistId) &
              t.contentType.equals(ContentType.liveStream.index))
          ..orderBy([_rowOrder]))
        .get();
    return [
      for (final (i, r) in rows.indexed)
        EpgChannelRef(
          id: r.read(t.id)!,
          key: EpgChannelRef.m3uKey(r.read(t.tvgId), r.read(t.name)),
          name: r.read(t.name) ?? '',
          guideId: r.read(t.tvgId) ?? '',
          logo: r.read(t.tvgLogo) ?? '',
          category: r.read(t.categoryId),
          archiveDays: M3uCatchup.decode(r.read(t.tvgRec))?.days ?? 0,
          shiftSeconds: _hours(r.read(t.tvgShift)),
          number: M3uCatchup.numberOf(r.read(t.tvgRec)) ?? i + 1,
        ),
    ];
  }

  /// Clave de [item] en la guía guardada (`EpgStore`).
  static String keyOf(ContentItem item) {
    final m3u = item.m3uItem;
    return item.liveStream?.streamId ??
        (m3u == null ? item.id : EpgChannelRef.m3uKey(m3u.tvgId, m3u.name));
  }

  /// `tvg-shift` va en horas, con signo y decimales: «+1», «-0.5».
  static int _hours(String? s) {
    final h = double.tryParse((s ?? '').trim().replaceFirst('+', ''));
    return h == null || h.abs() > 24 ? 0 : (h * 3600).round();
  }

  /// El canal completo, listo para reproducir. Null si ya no está en la lista.
  Future<ContentItem?> resolve(
      String playlistId, PlaylistType type, String id) async {
    if (type == PlaylistType.xtream) {
      final row = await (_db.select(_db.liveStreams)
            ..where((c) =>
                c.playlistId.equals(playlistId) & c.streamId.equals(id)))
          .getSingleOrNull();
      if (row == null) return null;
      final live = LiveStream.fromDriftLiveStream(row);
      return ContentItem(
          live.streamId, live.name, live.streamIcon, ContentType.liveStream,
          liveStream: live);
    }
    final row = await (_db.select(_db.m3uItems)
          ..where((c) => c.playlistId.equals(playlistId) & c.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    final item = M3uItem.fromData(row);
    return ContentItem(item.url, item.name ?? '', item.tvgLogo ?? '',
        ContentType.liveStream,
        m3uItem: item);
  }

  /// Un canal por su clave, su identificador o su `tvg-id`: los recordatorios
  /// antiguos guardaban este último.
  static EpgChannelRef? find(List<EpgChannelRef> all, String anyId) {
    if (anyId.isEmpty) return null;
    EpgChannelRef? byGuide;
    for (final c in all) {
      if (c.key == anyId || c.id == anyId) return c;
      if (byGuide == null && c.guideId == anyId) byGuide = c;
    }
    return byGuide;
  }
}
