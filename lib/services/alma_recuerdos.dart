import 'package:drift/drift.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/home_filter.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/utils/adult_content.dart';

/// El historial de ESTE aparato, listo para «Tu año», las sorpresas y el
/// juego: solo lo que se puede nombrar (`AlmaPrivacy`) y con el nombre de la
/// serie en lugar del título del episodio.
///
/// Solo lee la base local. No hay red, no escribe nada y no guarda nada entre
/// llamadas: se llama al abrir la pantalla que lo necesita y el resultado
/// muere con ella. Nada del arranque ni de Inicio llega aquí
/// (`test/alma/estructura_test.dart`).
///
/// Privacidad: categoría oculta, con candado o de adultos, título de adultos,
/// fila sin título o sin carátula, o que ya no está en el catálogo → fuera.
/// App cerrada con PIN o sesión en incógnito → lista vacía. Lo visto en
/// incógnito nunca llegó al historial.
abstract final class AlmaRecuerdos {
  static const int _chunk = 400;

  static Future<List<AlmaVisto>> load({
    AppDatabase? database,
    HomeFilter? filter,
    AlmaPrivacy? privacy,
  }) async {
    final db = database ?? getIt<AppDatabase>();
    final f = filter ?? await HomeFilter.load();
    final p = privacy ?? AlmaPrivacy(f);
    if (p.silent) return const [];

    final byList = <String, List<WatchHistory>>{};
    for (final d in await db.select(db.watchHistories).get()) {
      final h = WatchHistory.fromDrift(d);
      if (h.contentType == ContentType.liveStream) continue;
      (byList[h.playlistId] ??= []).add(h);
    }
    final out = <AlmaVisto>[];
    for (final e in byList.entries) {
      final ok = p.mentionable(
          e.key, e.value, await f.categoriesOf(e.key, e.value));
      if (ok.isEmpty) continue;
      final names = await _names(db, e.key, ok);
      // El bloqueo o el incógnito pueden haber llegado mientras se leía.
      if (p.silent) return const [];
      for (final h in ok) {
        final serie = h.contentType == ContentType.series;
        final known = names[_id(h)];
        final title = known?.title ?? h.title;
        if (title.trim().isEmpty || isAdultTitle(title)) continue;
        final total = h.totalDuration ?? Duration.zero;
        var watched = h.watchDuration ?? Duration.zero;
        if (total > Duration.zero && watched > total) watched = total;
        out.add(AlmaVisto(
          key: '${e.key}|${h.contentType.index}|'
              '${serie ? known?.group ?? h.seriesId ?? h.streamId : h.streamId}',
          title: title.trim(),
          at: h.lastWatched.toLocal(),
          serie: serie,
          watched: watched,
          finished: h.isWatched,
          byHand:
              AlmaHechos.markedByHand(h.watchDuration, h.totalDuration),
          genres: known?.genres ?? const [],
        ));
      }
    }
    return out;
  }

  static String _id(WatchHistory h) => '${h.contentType.index}|${h.streamId}';

  static final _separator = RegExp(r'[,/|;]');

  /// El título del catálogo (y, de un episodio, el de su serie) de cada fila.
  static Future<Map<String, _Name>> _names(
      AppDatabase db, String playlistId, List<WatchHistory> rows) async {
    final out = <String, _Name>{};
    Future<void> read(
      String sql,
      Iterable<String> ids,
      void Function(QueryRow r, _Name name) put,
    ) async {
      final all = ids.toSet().toList();
      for (var i = 0; i < all.length; i += _chunk) {
        final part = all.sublist(
            i, i + _chunk > all.length ? all.length : i + _chunk);
        final found = await db.customSelect(
          '$sql IN (${List.filled(part.length, '?').join(', ')})',
          variables: [
            Variable.withString(playlistId),
            for (final id in part) Variable.withString(id),
          ],
        ).get();
        for (final r in found) {
          final clean = r.readNullable<String>('t');
          final name = r.readNullable<String>('n');
          // El título limpio del catálogo; nunca el nombre del proveedor en
          // bruto («Título (2020) [HD]»).
          final title = clean != null && clean.trim().isNotEmpty
              ? clean
              : deriveKeys(CatalogRaw(name: name ?? '')).title;
          if (title.trim().isEmpty) continue;
          put(
            r,
            _Name(title, r.read<String>('id'), [
              for (final g
                  in (r.readNullable<String>('g') ?? '').split(_separator))
                if (g.trim().isNotEmpty) g.trim(),
            ]),
          );
        }
      }
    }

    final movies = [
      for (final h in rows)
        if (h.contentType == ContentType.vod) h.streamId,
    ];
    final movie = ContentType.vod.index, serie = ContentType.series.index;
    await read(
        'SELECT id, name AS n, clean_title AS t, NULL AS g FROM m3u_items '
        'WHERE playlist_id = ? AND id',
        movies,
        (r, n) => out['$movie|${n.group}'] = n);
    await read(
        'SELECT stream_id AS id, name AS n, clean_title AS t, genre AS g '
        'FROM vod_streams WHERE playlist_id = ? AND stream_id',
        movies,
        (r, n) => out['$movie|${n.group}'] = n);

    // Episodios: el nombre es el de su serie.
    final bySeries = <String, List<String>>{};
    final loose = <String>[];
    for (final h in rows) {
      if (h.contentType != ContentType.series) continue;
      final id = h.seriesId;
      id == null ? loose.add(h.streamId) : (bySeries[id] ??= []).add(h.streamId);
    }
    void series(QueryRow r, _Name n) {
      for (final episode in bySeries[n.group] ?? const <String>[]) {
        out['$serie|$episode'] = n;
      }
    }

    await read(
        'SELECT series_id AS id, name AS n, clean_title AS t, NULL AS g '
        'FROM m3u_series WHERE playlist_id = ? AND series_id',
        bySeries.keys,
        series);
    await read(
        'SELECT series_id AS id, name AS n, clean_title AS t, genre AS g '
        'FROM series_streams WHERE playlist_id = ? AND series_id',
        bySeries.keys,
        series);
    // El historial antiguo no trae su serie: se sabe por el episodio.
    await read(
        'SELECT s.series_id AS id, e.episode_id AS ep, s.name AS n, '
        's.clean_title AS t, s.genre AS g FROM episodes e '
        'JOIN series_streams s ON s.playlist_id = e.playlist_id '
        'AND s.series_id = e.series_id '
        'WHERE e.playlist_id = ? AND e.episode_id',
        loose,
        (r, n) => out['$serie|${r.read<String>('ep')}'] = n);
    return out;
  }
}

class _Name {
  const _Name(this.title, this.group, this.genres);
  final String title;

  /// El id de la fila del catálogo: el de la serie, para un episodio.
  final String group;
  final List<String> genres;
}
