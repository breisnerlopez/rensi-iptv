import 'dart:math';

import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';

/// Catálogo sintético con los adornos típicos de los proveedores.
final Playlist catalogPlaylist = Playlist(
  id: 'cat-pl',
  name: 'Lista sintética',
  type: PlaylistType.xtream,
  url: 'http://example.test',
  username: 'u',
  password: 'p',
  createdAt: DateTime(2026),
);

const _words = [
  'Aurora', 'Bosque', 'Ciudad', 'Destino', 'Eclipse', 'Faro', 'Guardián', //
  'Horizonte', 'Isla', 'Jardín', 'Kilómetro', 'Laberinto', 'Montaña', 'Noche',
  'Ñandú', 'Océano', 'Puente', 'Quimera', 'Río', 'Sombra', 'Tormenta',
  'Último', 'Viento', 'Whisky', 'Xilófono', 'Yate', 'Zafiro', '1984', '7 Días',
];
const _prefix = ['', '', '', 'TOP 3 - ', 'ES | ', '[4K] ', '4K - ', '⭐ '];
const _suffix = ['', '', '', ' (DUAL)', ' LATINO HDTS', ' 1080p', ' HD'];
const _article = ['', 'El ', 'La ', 'The ', 'Los ', ''];
const _genres = ['Acción, Aventura', 'Drama', 'Comedia / Romance', 'Terror', ''];

String dirtyTitle(Random r, int i) {
  T pick<T>(List<T> l) => l[r.nextInt(l.length)];
  final year = 1950 + r.nextInt(76);
  return '${pick(_prefix)}${pick(_article)}${pick(_words)} ${pick(_words)} $i '
      '($year)${pick(_suffix)}';
}

List<VodStream> syntheticMovies(int n, {int categories = 120, int seed = 7}) {
  final r = Random(seed);
  return [
    for (var i = 0; i < n; i++)
      VodStream(
        streamId: 'm$i',
        name: dirtyTitle(r, i),
        streamIcon: '',
        categoryId: 'v${i % categories}',
        rating: (r.nextInt(100) / 10).toStringAsFixed(1),
        rating5based: 0,
        containerExtension: 'mkv',
        playlistId: catalogPlaylist.id,
        createdAt: DateTime(2026).subtract(Duration(minutes: r.nextInt(900000))),
        genre: _genres[r.nextInt(_genres.length)],
      ),
  ];
}

List<SeriesStream> syntheticSeries(int n, {int categories = 40, int seed = 9}) {
  final r = Random(seed);
  return [
    for (var i = 0; i < n; i++)
      SeriesStream(
        playlistId: catalogPlaylist.id,
        seriesId: 's$i',
        name: dirtyTitle(r, i),
        cover: '',
        plot: 'Sinopsis ' * 40,
        categoryId: 'w${i % categories}',
        rating: (r.nextInt(100) / 10).toStringAsFixed(1),
        genre: _genres[r.nextInt(_genres.length)],
        releaseDate: '${1990 + r.nextInt(36)}-05-01',
        // Las dos formas en que llega la fecha.
        lastModified: i.isEven
            ? '${1700000000 + r.nextInt(50000000)}'
            : DateTime(2025, 1 + r.nextInt(12), 3).toString(),
      ),
  ];
}

Future<void> seedCatalogCategories(AppDatabase db,
    {int movies = 120, int series = 40}) =>
    db.insertCategories([
      for (var i = 0; i < movies; i++)
        Category(
            categoryId: 'v$i',
            categoryName: 'Películas $i',
            parentId: 0,
            playlistId: catalogPlaylist.id,
            type: CategoryType.vod),
      for (var i = 0; i < series; i++)
        Category(
            categoryId: 'w$i',
            categoryName: 'Series $i',
            parentId: 0,
            playlistId: catalogPlaylist.id,
            type: CategoryType.series),
    ]);
