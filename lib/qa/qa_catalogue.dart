import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';

import 'qa_commands.dart';

/// Catálogo inventado y repetible para medir la app a tamaño real sin red.
/// Los ids son los de `scripts/fake_panel.py`, así que con el panel en marcha
/// las carátulas cargan y los títulos se reproducen.
class QaCatalogue {
  static const _adjectives = ['último', 'oscuro', 'largo', 'extraño', 'eterno', 'frágil', 'secreto', 'rojo'];
  static const _nouns = ['invierno', 'faro', 'camino', 'reino', 'silencio', 'horizonte', 'espejo', 'verano', 'río'];
  static const _chunk = 2000;

  static String title(int n) {
    final base = 'El ${_adjectives[n % 8]} ${_nouns[n % 9]}';
    return n < 72 ? base : '$base ${n ~/ 72 + 1}';
  }

  static Future<void> write(AppDatabase db, Playlist p, QaSeedDb size) async {
    Future<void> categories(CategoryType type, int first, String label, int n) =>
        db.insertCategories([
          for (var i = 0; i < n; i++)
            Category(
              categoryId: '${first + i}',
              categoryName: '$label ${i + 1}',
              parentId: 0,
              playlistId: p.id,
              type: type,
            ),
        ]);
    // Tantas categorías como un proveedor real: también cuestan.
    const vodCats = 60, seriesCats = 30, liveCats = 40;
    await categories(CategoryType.vod, 1000, 'Películas', vodCats);
    await categories(CategoryType.series, 2000, 'Series', seriesCats);
    await categories(CategoryType.live, 3000, 'Canales', liveCats);

    // Por tandas, para no tener el catálogo entero en memoria.
    Future<void> chunks(int total, Future<void> Function(int from, int to) save) async {
      for (var i = 0; i < total; i += _chunk) {
        await save(i, i + _chunk < total ? i + _chunk : total);
      }
    }

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await chunks(size.movies, (from, to) => db.insertVodStreams([
          for (var i = from; i < to; i++)
            VodStream.fromJson({
              'stream_id': 1001 + i,
              'name': '${title(i)} (${1980 + i % 45})',
              'stream_icon': '${size.url}/img/m$i.png',
              'category_id': '${1000 + i % vodCats}',
              'rating': '${5 + i % 5}',
              'rating_5based': 2.5 + (i % 5) / 2,
              'container_extension': 'mp4',
              'added': '${now - i * 600}',
            }, p.id),
        ]));
    await chunks(size.series, (from, to) => db.insertSeriesStreams([
          for (var i = from; i < to; i++)
            SeriesStream.fromJson({
              'series_id': 5001 + i,
              'name': 'Serie: ${title(i)}',
              'cover': '${size.url}/img/s$i.png',
              'plot': 'Una historia inventada para las pruebas.',
              'category_id': '${2000 + i % seriesCats}',
              'rating': '${5 + i % 5}',
              'rating_5based': 2.5 + (i % 5) / 2,
              'last_modified': '${now - i * 3600}',
            }, p.id),
        ]));
    await chunks(size.live, (from, to) => db.insertLiveStreams([
          for (var i = from; i < to; i++)
            LiveStream.fromJson({
              'stream_id': 9001 + i,
              'name': 'Canal ${i + 1}',
              'stream_icon': '${size.url}/img/l$i.png',
              'category_id': '${3000 + i % liveCats}',
              'epg_channel_id': 'canal${i + 1}',
            }, p.id),
        ]));

    // Algo que retomar en «Seguir viendo».
    for (var i = 0; i < 12 && i < size.movies; i++) {
      await WatchHistoryService().saveWatchHistory(WatchHistory(
        playlistId: p.id,
        contentType: ContentType.vod,
        streamId: '${1001 + i}',
        lastWatched: DateTime.now().subtract(Duration(hours: i + 1)),
        title: '${title(i)} (${1980 + i % 45})',
        imagePath: '${size.url}/img/m$i.png',
        totalDuration: const Duration(minutes: 10),
        watchDuration: Duration(seconds: 60 + i * 35),
      ));
    }
  }
}
