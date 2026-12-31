import 'package:drift/drift.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

/// Recuentos y estado de una lista guardada.
class ListStats {
  const ListStats({
    required this.id,
    required this.name,
    required this.type,
    this.movies,
    this.series,
    this.channels,
    this.categories,
    this.lastSync,
    this.status,
    this.expires,
    this.activeConnections,
    this.maxConnections,
  });

  final String id, name;
  final PlaylistType type;

  /// Null: no se pudo leer (que no es lo mismo que cero).
  final int? movies, series, channels, categories;
  final DateTime? lastSync, expires;
  final String? status, activeConnections, maxConnections;

  bool get isEmpty =>
      (movies ?? 1) == 0 && (series ?? 1) == 0 && (channels ?? 1) == 0;

  bool isExpired(DateTime now) => expires != null && expires!.isBefore(now);
}

class ListStatsReader {
  ListStatsReader(this._db);
  final AppDatabase _db;

  /// Vacío si la base de datos no llegó a abrirse (modo seguro).
  static Future<List<ListStats>> readAll() async {
    if (!GetIt.instance.isRegistered<AppDatabase>()) return const [];
    final reader = ListStatsReader(GetIt.instance<AppDatabase>());
    return [
      for (final p in await PlaylistService.getPlaylists())
        await reader.read(p),
    ];
  }

  // Cada consulta por separado: si una tabla cambia, el resto del informe vale.
  Future<QueryRow?> _row(String sql, String id) async {
    try {
      return await _db
          .customSelect(sql, variables: [Variable.withString(id)])
          .getSingleOrNull();
    } catch (_) {
      return null;
    }
  }

  Future<int?> _count(String table, String id, [String extra = '']) async =>
      (await _row(
        'SELECT COUNT(*) AS n FROM $table WHERE playlist_id = ?$extra',
        id,
      ))?.read<int>('n');

  Future<ListStats> read(Playlist p) async {
    final m3u = p.type == PlaylistType.m3u;
    final sync = await _row(
      'SELECT MAX(${m3u ? 'updated_at' : 'created_at'}) AS t '
      'FROM ${m3u ? 'm3u_items' : 'categories'} WHERE playlist_id = ?',
      p.id,
    );
    final account = m3u
        ? null
        : await _row(
            'SELECT status, exp_date, active_cons, max_connections '
            'FROM user_infos WHERE playlist_id = ? ORDER BY id DESC LIMIT 1',
            p.id,
          );
    final expires = int.tryParse(
      account?.readNullable<String>('exp_date') ?? '',
    );
    return ListStats(
      id: p.id,
      name: p.name,
      type: p.type,
      movies: await (m3u
          ? _count('m3u_items', p.id, ' AND content_type = 1')
          : _count('vod_streams', p.id)),
      series: await _count(m3u ? 'm3u_series' : 'series_streams', p.id),
      channels: await (m3u
          ? _count('m3u_items', p.id, ' AND content_type = 0')
          : _count('live_streams', p.id)),
      categories: await _count('categories', p.id),
      lastSync: sync?.readNullable<DateTime>('t'),
      status: account?.readNullable<String>('status'),
      expires: expires == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expires * 1000),
      activeConnections: account?.readNullable<String>('active_cons'),
      maxConnections: account?.readNullable<String>('max_connections'),
    );
  }

  /// Dirección de una película (o canal) de la lista, para medir la velocidad
  /// con lo mismo que se reproduce. Null si la lista aún está vacía.
  Future<Uri?> sampleUrl(Playlist p) async {
    if (p.type == PlaylistType.m3u) {
      final row = await _row(
        'SELECT url FROM m3u_items WHERE playlist_id = ? '
        'ORDER BY content_type = 1 DESC LIMIT 1',
        p.id,
      );
      return Uri.tryParse(row?.read<String>('url') ?? '');
    }
    final row = await _row(
      'SELECT stream_id, container_extension FROM vod_streams '
      'WHERE playlist_id = ? LIMIT 1',
      p.id,
    );
    if (row == null || p.url == null) return null;
    final ext = row.read<String>('container_extension');
    return Uri.tryParse(
      '${p.url}/movie/${p.username}/${p.password}/'
      '${row.read<String>('stream_id')}${ext.isEmpty ? '' : '.$ext'}',
    );
  }
}
