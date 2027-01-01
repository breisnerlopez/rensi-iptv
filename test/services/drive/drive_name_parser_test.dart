import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/drive/drive_name_parser.dart';

/// Capítulos que salían como películas sueltas, y, sobre todo, películas que
/// NO deben pasar por capítulos: ante la duda, película.
void main() {
  (String, int?, int?) one(String name, [List<String> folders = const []]) {
    final n = parseDriveVideoName(name, folders);
    return (n.title, n.season, n.episode);
  }

  List<(String, int?, int?)> all(List<String> names,
          [List<String> folders = const [], List<Duration?> d = const []]) =>
      [
        for (final n in parseDriveFolderVideos(names, folders, d))
          (n.title, n.season, n.episode),
      ];

  /// Ninguno es capítulo.
  void movies(List<String> names,
      [List<String> folders = const [], List<Duration?> d = const []]) {
    expect(all(names, folders, d).map((e) => e.$3), everyElement(isNull),
        reason: '$folders $names');
    for (final n in names) {
      expect(parseDriveVideoName(n, folders).isEpisode, isFalse,
          reason: '$folders/$n');
    }
  }

  List<Duration?> min(List<int> m) => [for (final x in m) Duration(minutes: x)];

  test('un archivo solo: las formas que no dejan duda', () {
    for (final (name, folders, want)
        in <(String, List<String>, (String, int?, int?))>[
      ('Puerto Gris S01E02.mkv', [], ('Puerto Gris', 1, 2)),
      ('Puerto.Gris.1x02.720p.HDTV.x264-GRP.avi', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris - Temporada 1 Capítulo 2.mp4', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris Season 1 Episode 2.mp4', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris [Cap.102] [HDTV].avi', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris [Cap.1012].avi', [], ('Puerto Gris', 10, 12)),
      ('www.ejemplo.com - Puerto Gris S02E03.mkv', [], ('Puerto Gris', 2, 3)),
      // Carpeta de serie con subcarpetas de temporada.
      ('02.mkv', ['Temporada 1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('Capítulo 2.mkv', ['Temporada 1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('Cap 02.mkv', ['Temporada 1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('E05.mkv', ['Season 1', 'Puerto Gris'], ('Puerto Gris', 1, 5)),
      ('Puerto Gris 02.mkv', ['T1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('2 - El faro.mkv', ['Season 3', 'Puerto Gris (2020)'],
          ('Puerto Gris', 3, 2)),
    ]) {
      expect(one(name, folders), want, reason: '$name $folders');
    }
  });

  test('un archivo solo con una forma ambigua: película', () {
    for (final n in [
      'El Padrino - 02.mkv',
      'Matrix - 03 - Revolutions.mkv',
      'Star Wars Episodio 4.mkv',
      'Star Wars - Episodio 3 - La venganza.mkv',
      'Puerto Gris Cap 02.mkv',
      'Puerto Gris Ep 7.mkv',
      'Puerto Gris E07 WEB-DL.mkv',
      'Puerto Gris - 01.mkv',
      '01 - Piloto.mkv',
    ]) {
      expect(parseDriveVideoName(n).isEpisode, isFalse, reason: n);
      expect(parseDriveVideoName(n, ['Puerto Gris']).isEpisode, isFalse,
          reason: n);
    }
  });

  group('con la evidencia de la carpeta entera', () {
    test('mismo título, tres o más, desde el 1, con cero delante', () {
      expect(
        all(['Puerto Gris 01.mkv', 'Puerto Gris 02.mkv', 'Puerto Gris 03.mkv']),
        [('Puerto Gris', 1, 1), ('Puerto Gris', 1, 2), ('Puerto Gris', 1, 3)],
      );
      expect(
        all([
          'Puerto Gris - 01.mkv',
          'Puerto Gris - 02 - El faro.mkv',
          'Puerto Gris - 03 [720p].mkv',
          'Puerto Gris - 05.mkv',
        ], [
          'Puerto Gris'
        ]).map((e) => e.$3),
        [1, 2, 3, 5],
        reason: 'un hueco pequeño no estorba',
      );
    });

    test('más de 9 capítulos sin duración de Drive: anchura fija, no «empieza '
        'por cero»', () {
      String two(int n) => '$n'.padLeft(2, '0');
      final eps = [for (var n = 1; n <= 24; n++) n];
      for (final names in [
        [for (final n in eps) 'Naruto - ${two(n)}.mkv'],
        [for (final n in eps) 'Naruto ${two(n)}.mkv'],
        [for (final n in eps) 'Naruto - ${two(n)} [720p].mkv'],
        [for (final n in eps) '${two(n)} - Capítulo ${two(n)}x.mkv'],
        [for (final n in eps) '${two(n)} Título $n.mkv'],
        [for (final n in eps) '${two(n)}.mkv'],
      ]) {
        final got = all(names, ['Naruto']);
        expect(got.map((e) => e.$3), eps, reason: names.first);
        expect(got.map((e) => e.$1).toSet(), {'Naruto'}, reason: names.first);
      }
      expect(
          all([for (var n = 1; n <= 10; n++) '${two(n)} - Piloto $n.mkv'],
              ['Puerto Gris']).map((e) => e.$3),
          [for (var n = 1; n <= 10; n++) n]);
      // De 99 a 100 la anchura crece: sigue siendo la misma numeración.
      final long = [for (var n = 1; n <= 120; n++) n];
      for (final names in [
        [for (final n in long) 'Naruto - ${two(n)}.mkv'],
        [for (final n in long) '${two(n)}.mkv'],
      ]) {
        expect(all(names, ['Naruto']).map((e) => e.$3), long,
            reason: names.first);
      }
      movies(['Rocky 1.mkv', 'Rocky 02.mkv', 'Rocky 100.mkv'], ['Rocky']);
      // Con tres cifras también.
      expect(
          all([for (final n in [1, 2, 3, 100, 101]) 'Naruto ${'$n'.padLeft(3, '0')}.mkv'],
              ['Naruto']).map((e) => e.$3),
          everyElement(isNull),
          reason: 'hueco grande');
      expect(
          all([for (var n = 1; n <= 120; n++) 'Naruto ${'$n'.padLeft(3, '0')}.mkv'],
              ['Naruto']).map((e) => e.$3),
          [for (var n = 1; n <= 120; n++) n]);
      // La anchura fija no salva a las películas largas ni a las colecciones.
      movies([for (final n in eps) 'Naruto - ${two(n)}.mkv'], ['Naruto'],
          [for (final _ in eps) const Duration(minutes: 110)]);
      movies([for (final n in eps) '${two(n)} - Peli $n.mkv'], ['Top 100']);
      // Ni vale mezclar anchuras.
      movies(['Rocky 1.mkv', 'Rocky 2.mkv', 'Rocky 10.mkv'], ['Rocky']);
    });

    test('lo que por prudencia queda como vídeo suelto', () {
      movies(['Niebla Cap 02.mkv'], ['Niebla']);
      movies(['Niebla E05.mkv', 'Niebla E06.mkv'], ['Niebla']);
      movies(['Niebla 01.mkv', 'Niebla 02.mkv'], ['Niebla']);
      // Miniserie con capítulos de 90 minutos.
      movies(['Niebla 01.mkv', 'Niebla 02.mkv', 'Niebla 03.mkv'], ['Niebla'],
          min([90, 92, 88]));
      // Una tanda sin el 01.
      movies([for (var n = 13; n <= 24; n++) 'Niebla - $n.mkv'], ['Niebla']);
    });

    test('«Cap N» sin temporada', () {
      expect(
        all(['Niebla Cap 1.mkv', 'Niebla Cap 2 HDTV.mkv', 'Niebla Capítulo 3.mkv'],
            ['Niebla']),
        [('Niebla', 1, 1), ('Niebla', 1, 2), ('Niebla', 1, 3)],
      );
    });

    test('con guion o «Episodio» solo si las duraciones son de capítulo', () {
      const dash = ['Bahía - 1.mkv', 'Bahía - 2.mkv', 'Bahía - 3.mkv'];
      const word = ['Bahía Episodio 1.mkv', 'Bahía Episodio 2.mkv',
          'Bahía Ep 3.mkv'];
      for (final names in [dash, word]) {
        expect(all(names, ['Bahía'], min([42, 44, 41])).map((e) => e.$3),
            [1, 2, 3]);
        movies(names, ['Bahía']);
        movies(names, ['Bahía'], min([120, 125, 131]));
        movies(names, ['Bahía'], min([22, 95, 40]));
      }
    });

    test('números al inicio: la serie es la carpeta', () {
      const names = ['01 - Piloto.mkv', '02 - El faro.mkv', '03. La niebla.mkv'];
      // Títulos distintos tras el número: solo si duran lo que un capítulo.
      expect(all(names, ['Puerto Gris'], min([41, 43, 40])),
          [('Puerto Gris', 1, 1), ('Puerto Gris', 1, 2), ('Puerto Gris', 1, 3)]);
      movies(names, ['Puerto Gris']);
      // Sin título, o con el mismo en todos, no hacen falta duraciones.
      for (final same in [
        ['01.mkv', '02.mkv', '03.mkv'],
        ['01 - Capítulo 1.mkv', '02 - Capítulo 2.mkv', '03 - Capítulo 3.mkv'],
        ['01 - Puerto Gris - Piloto.mkv', '02 - Puerto Gris - El faro.mkv',
            '03 - Puerto Gris.mkv'],
        ['01 El episodio uno.mkv', '02 El episodio dos.mkv', '03.mkv'],
      ]) {
        expect(all(same, ['Puerto Gris']).map((e) => e.$3), [1, 2, 3],
            reason: '$same');
      }
      expect(
          all(['1. Piloto.mkv', '2. El faro.mkv', '3. La niebla.mkv', '12 Monos.mkv'],
              ['Puerto Gris'], min([40, 41, 43, 129])).map((e) => e.$3),
          [1, 2, 3, null]);
      // Sin carpeta con nombre no hay serie que nombrar.
      movies(names);
    });
  });

  group('los falsos positivos del revisor siguen siendo películas', () {
    test('numeración inicial', () {
      movies(['01 - El Padrino.mkv', '02 - Casablanca.mkv'], ['Películas']);
      movies(['01 - El Padrino.mkv', '02 - Casablanca.mkv', '03 - Vértigo.mkv'],
          ['Películas']);
      movies(['01 - El Padrino.mkv', '02 - Casablanca.mkv', '03 - Vértigo.mkv'],
          ['Cine clásico']);
      movies(['1. Alien.mkv', '2. Aliens.mkv', '3. Alien 3.mkv'],
          ['Saga Alien']);
      movies(['1. Alien.mkv', '2. Aliens.mkv', '3. Alien 3.mkv'], ['Alien'],
          min([117, 137, 114]));
      movies(['007 - Skyfall.mkv', '12 - Monos.mkv'], ['Varios']);
      // Películas numeradas en una carpeta cualquiera: títulos distintos.
      movies(['01 - El Padrino.mkv', '02 - Casablanca.mkv', '03 - Vértigo.mkv'],
          ['Varios']);
      movies(['01 - El Padrino.mkv', '02 - El Padrino II.mkv',
          '03 - El apartamento.mkv'], ['Varios']);
      // Con año entre paréntesis, ni con duraciones de capítulo.
      const years = ['01 - El Padrino (1972).mkv', '02 - Casablanca (1942).mkv',
          '03 - Vértigo (1958).mkv'];
      movies(years, ['Varios']);
      movies(years, ['Varios'], min([45, 44, 46]));
      movies(['300.mkv', '21.mkv', '9.mkv'], ['Varios']);
      movies(['01 - Dune.mkv', 'Alien (1979).mkv'], ['Varios']);
      for (final folder in ['Top 100', 'Las mejores', 'Mi lista', 'Best of']) {
        movies(
            ['01 - El Padrino.mkv', '02 - Casablanca.mkv', '03 - Vértigo.mkv'],
            [folder]);
      }
    });

    test('mismo título y número al final', () {
      movies(['Rocky 2.mkv', 'Rocky 3.mkv', 'Rocky 04.mkv'], ['Rocky']);
      movies(['Rocky 1.mkv', 'Rocky 2.mkv', 'Rocky 03.mkv'], ['Rocky']);
      movies(['Rocky 2.mkv', 'Rocky 3.mkv', 'Rocky 4 (1985).mkv']);
      movies(['Rocky - 2.mkv', 'Rocky - 3.mkv'], ['Rocky']);
      movies(['Rocky - 1.mkv', 'Rocky - 2.mkv', 'Rocky - 3.mkv'], ['Rocky']);
      movies([
        'Harry Potter - 1 - La piedra filosofal.mkv',
        'Harry Potter - 2 - La cámara secreta.mkv',
      ], [
        'Harry Potter'
      ]);
      movies([
        'Harry Potter - 1 - La piedra filosofal.mkv',
        'Harry Potter - 2 - La cámara secreta.mkv',
        'Harry Potter - 3 - El prisionero de Azkaban.mkv',
      ], [
        'Harry Potter'
      ], min([152, 161, 142]));
      // Ni con cero delante, si duran lo que una película o están en «Saga».
      movies(['Matrix 01.mkv', 'Matrix 02.mkv', 'Matrix 03.mkv'], ['Matrix'],
          min([136, 138, 129]));
      movies(['Matrix 01.mkv', 'Matrix 02.mkv', 'Matrix 03.mkv'],
          ['Saga Matrix']);
    });

    test('«Episodio N» en el título', () {
      movies(['Star Wars Episodio 4.mkv']);
      movies([
        'Star Wars - Episodio 1 - La amenaza fantasma.mkv',
        'Star Wars - Episodio 2 - El ataque de los clones.mkv',
        'Star Wars - Episodio 3 - La venganza.mkv',
      ], [
        'Star Wars'
      ]);
      movies([
        'Star Wars Episodio 1.mkv',
        'Star Wars Episodio 2.mkv',
        'Star Wars Episodio 3.mkv',
      ], [
        'Star Wars'
      ], min([136, 142, 140]));
    });
  });

  test('las que ya iban bien', () {
    movies([
      'Rocky 2.mkv',
      '1917 (2019).mkv',
      '2001 - Una odisea del espacio.mkv',
      '2001 A Space Odyssey (1968).mkv',
      'Toy Story 3 - 1080p.mkv',
      'Kill Bill Parte 1.mkv',
      'Kill Bill Parte 2.mkv',
      'Dune Part 2 (2024).mkv',
      'Night Harbor (2019).mkv',
      'Night Harbor 2019 DTS 5.1.mkv',
      'Night.Harbor.2019.DDP5.1.x264.mkv',
      '12 Monos (1995).mkv',
      '21 Gramos.mkv',
      'Blade Runner 2049 (2017).mkv',
      'Los 4 Caminos 2019.avi',
      'Ocean Drive - 2004 - Castellano.m4v',
      'Apolo 13 (1995).mkv',
      'Cumpleaños de Ana.mp4',
      'VID_20230514_101010.mp4',
    ], [
      'Varios'
    ]);
    expect(one('Toy Story 3 - 1080p.mkv').$1, 'Toy Story 3');
    expect(one('2001 - Una odisea del espacio.mkv').$1,
        '2001 - Una odisea del espacio');
  });

  test('título limpio: sin extensión ni marcas de calidad, códec o grupo', () {
    String t(String n) => parseDriveVideoName(n).title;
    expect(t('Night.Harbor.2019.1080p.BluRay.x264-GRP.mkv'), 'Night Harbor');
    expect(t('Night Harbor [BDRemux 1080p][AC3 5.1 Castellano].mkv'),
        'Night Harbor');
    expect(t('Night_Harbor_FullHD_HEVC_10bit.mp4'), 'Night Harbor');
    expect(t('Night Harbor MicroHD Dual.mkv'), 'Night Harbor');
    expect(t('www.ejemplo.com - Night Harbor HDRip.avi'), 'Night Harbor');
    // Lo que no se reconoce se queda con su nombre, limpio.
    expect(t('Cumpleaños de Ana.mp4'), 'Cumpleaños de Ana');
    expect(t('boda_final.MOV'), 'boda final');
  });
}
