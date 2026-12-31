import 'dart:math';

import 'package:rensi_iptv/database/database.dart';
import 'package:drift/drift.dart';

/// Catálogo sintético y determinista con el tamaño y la suciedad de uno real:
/// prefijos de idioma y calidad, años, tildes, conectores y duplicados por
/// calidad. Los títulos son combinaciones inventadas; no sale nada de ninguna
/// lista de verdad.
class SyntheticCatalog {
  static const _nouns = [
    'Niño', 'Corazón', 'Canción', 'Sombra', 'Guerra', 'Noche', 'Ciudad',
    'Montaña', 'Señal', 'Camino', 'Última Misión', 'Río', 'Jardín', 'Ladrón',
    'Reina', 'Dragón', 'Océano', 'Invasión', 'Rebelión', 'Espía', 'Doctor',
    'Hermano', 'Tormenta', 'Laberinto', 'Imperio', 'Secreto', 'Prisión',
    'Kingdom', 'Hunter', 'Stranger', 'Midnight', 'Garden', 'Winter', 'Captain',
    'Machine', 'Shadow', 'River', 'Storm', 'Wedding', 'Detective', 'Island',
    'Patrick', 'Superman', 'Memoria', 'Verdad', 'Mentira', 'Familia', 'Fuego',
    'Hielo', 'Cielo', 'Infierno', 'Ángel', 'Demonio', 'Pirata', 'Astronauta',
  ];
  static const _adjectives = [
    'Perdido', 'Eterna', 'Azul', 'Roja', 'Oscuro', 'Final', 'Imposible',
    'Salvaje', 'Mágico', 'Mortal', 'Silencioso', 'Dorada', 'Broken', 'Last',
    'Hidden', 'Golden', 'Endless', 'Wild', 'Cold', 'Burning', 'Invisible',
    'Única', 'Extraña', 'Valiente', 'Infinito', 'Prohibida', 'Lejano',
  ];
  static const _articles = ['El', 'La', 'Los', 'The', '', '', ''];
  static const _links = [' de la ', ' del ', ' y ', ' & ', ' and ', ': '];
  static const _prefixes = [
    '', '', '[ES] ', '4K - ', 'ES - ', '[4K] ', 'ES| ', 'EN: ', 'TOP 12 - ',
    'LAT - ', '|ES| ',
  ];
  static const _suffixes = [
    '', '', '', ' (DUAL)', ' LATINO', ' HD', ' [1080p]', ' 4K',
  ];
  static const _genres = [
    'Acción, Aventura', 'Drama', 'Comedia, Romance', 'Terror', 'Animación',
    'Ciencia ficción', 'Documental', 'Crimen, Suspense',
  ];
  static const _people = [
    'Patricia Rickman', 'Frederick Moore', 'Lucía Pérez', 'John Carter',
    'Kendrick Vale', 'Ana Núñez', 'Omar Díaz', 'Marina Stone',
  ];

  static String _pick(Random r, List<String> l) => l[r.nextInt(l.length)];

  static String title(Random r) {
    final b = StringBuffer(_pick(r, _prefixes));
    final art = _pick(r, _articles);
    if (art.isNotEmpty) b.write('$art ');
    b.write(_pick(r, _nouns));
    if (r.nextInt(10) < 7) b.write(' ${_pick(r, _adjectives)}');
    if (r.nextInt(10) < 5) {
      b.write('${_pick(r, _links)}${_pick(r, _nouns)}');
    }
    if (r.nextInt(10) < 2) b.write(' ${2 + r.nextInt(8)}');
    if (r.nextInt(10) < 6) b.write(' (${1960 + r.nextInt(66)})');
    b.write(_pick(r, _suffixes));
    return b.toString();
  }

  static Future<void> seed(
    AppDatabase db, {
    String playlistId = 'syn',
    int movies = 40000,
    int series = 5000,
    int channels = 2900,
    int seed = 7,
  }) async {
    final r = Random(seed);
    final day = DateTime(2026);
    await db.batch((b) {
      b.insertAll(db.vodStreams, [
        for (var i = 0; i < movies; i++)
          VodStreamsCompanion.insert(
            streamId: 'm$i',
            name: title(r),
            streamIcon: 'https://img.example/m$i.jpg',
            categoryId: 'c${i % 80}',
            rating: '${r.nextInt(100) / 10}',
            rating5based: r.nextInt(50) / 10,
            containerExtension: 'mkv',
            playlistId: playlistId,
            createdAt: Value(day),
            genre: Value(_pick(r, _genres)),
            tmdbId: Value(i % 3 == 0 ? 100000 + i : null),
          ),
      ]);
      b.insertAll(db.seriesStreams, [
        for (var i = 0; i < series; i++)
          SeriesStreamsCompanion.insert(
            seriesId: 's$i',
            name: title(r),
            playlistId: playlistId,
            cover: Value('https://img.example/s$i.jpg'),
            plot: const Value('Sinopsis inventada con unas cuantas palabras '
                'para que la fila tenga un tamaño realista en disco.'),
            cast: Value(List.generate(4, (_) => _pick(r, _people)).join(', ')),
            genre: Value(_pick(r, _genres)),
            rating: Value('${r.nextInt(100) / 10}'),
            rating5based: Value(r.nextInt(50) / 10),
            createdAt: Value(day),
          ),
      ]);
      b.insertAll(db.liveStreams, [
        for (var i = 0; i < channels; i++)
          LiveStreamsCompanion.insert(
            streamId: 'l$i',
            name: '${_pick(r, const ['ES| ', 'PE: ', 'UK| ', ''])}Canal '
                '${_pick(r, _nouns)} ${1 + i % 60} '
                '${_pick(r, const ['HD', 'FHD', '4K', 'SD'])}',
            streamIcon: '',
            categoryId: 'l${i % 40}',
            epgChannelId: '',
            playlistId: playlistId,
            createdAt: Value(day),
          ),
      ]);
    });
  }
}
