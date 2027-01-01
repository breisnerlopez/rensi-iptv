import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/drive/drive_name_parser.dart';

/// Capítulos que salían como películas sueltas: cada forma habitual de
/// nombrarlos, y las películas que NO deben pasar por capítulos.
void main() {
  (String, int?, int?) one(String name, [List<String> folders = const []]) {
    final n = parseDriveVideoName(name, folders);
    return (n.title, n.season, n.episode);
  }

  List<(String, int?, int?)> all(List<String> names,
          [List<String> folders = const []]) =>
      [
        for (final n in parseDriveFolderVideos(names, folders))
          (n.title, n.season, n.episode),
      ];

  test('un archivo solo: las formas que no dejan duda', () {
    for (final (name, folders, want) in <(String, List<String>, (String, int?, int?))>[
      ('Puerto Gris S01E02.mkv', [], ('Puerto Gris', 1, 2)),
      ('Puerto.Gris.1x02.720p.HDTV.x264-GRP.avi', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris - Temporada 1 Capítulo 2.mp4', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris Cap 02.mkv', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris - Capitulo 12 [1080p].mkv', [], ('Puerto Gris', 1, 12)),
      ('Puerto Gris [Cap.102] [HDTV].avi', [], ('Puerto Gris', 1, 2)),
      ('Puerto Gris [Cap.1012].avi', [], ('Puerto Gris', 10, 12)),
      ('Puerto Gris Ep 7.mkv', [], ('Puerto Gris', 1, 7)),
      ('Puerto Gris E07 WEB-DL.mkv', [], ('Puerto Gris', 1, 7)),
      ('Puerto Gris - 01.mkv', [], ('Puerto Gris', 1, 1)),
      ('Puerto Gris - 03 [720p].mkv', [], ('Puerto Gris', 1, 3)),
      ('Puerto Gris - 04 - El faro.mkv', [], ('Puerto Gris', 1, 4)),
      ('www.ejemplo.com - Puerto Gris S02E03.mkv', [], ('Puerto Gris', 2, 3)),
      // Carpeta de serie con subcarpetas de temporada.
      ('02.mkv', ['Temporada 1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('Capítulo 2.mkv', ['Temporada 1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('Puerto Gris 02.mkv', ['T1', 'Puerto Gris'], ('Puerto Gris', 1, 2)),
      ('2 - El faro.mkv', ['Season 3', 'Puerto Gris (2020)'], ('Puerto Gris', 3, 2)),
      ('Cap 05.mkv', ['Puerto Gris'], ('Puerto Gris', 1, 5)),
    ]) {
      expect(one(name, folders), want, reason: '$name $folders');
    }
  });

  test('una carpeta entera: mismo título y número distinto', () {
    expect(
      all(['Puerto Gris 01.mkv', 'Puerto Gris 02.mkv', 'Puerto Gris 10.mkv']),
      [('Puerto Gris', 1, 1), ('Puerto Gris', 1, 2), ('Puerto Gris', 1, 10)],
    );
    expect(
      all(['Puerto Gris - 1.mkv', 'Puerto Gris - 2.mkv']),
      [('Puerto Gris', 1, 1), ('Puerto Gris', 1, 2)],
    );
    // Con su temporada, si la carpeta la dice.
    expect(
      all(['Puerto Gris 01.mkv', 'Puerto Gris 02.mkv'],
          ['Temporada 2', 'Puerto Gris']),
      [('Puerto Gris', 2, 1), ('Puerto Gris', 2, 2)],
    );
  });

  test('una carpeta entera: números al inicio, la serie es la carpeta', () {
    expect(
      all(['01 - Piloto.mkv', '02 - El faro.mkv', '3. La niebla.mkv'],
          ['Puerto Gris']),
      [('Puerto Gris', 1, 1), ('Puerto Gris', 1, 2), ('Puerto Gris', 1, 3)],
    );
    expect(all(['01.mkv', '02.mkv'], ['Puerto Gris (2020)']),
        [('Puerto Gris', 1, 1), ('Puerto Gris', 1, 2)]);
  });

  test('las películas siguen siendo películas', () {
    // Secuelas: número sin guion ni cero.
    expect(all(['Rocky 2.mkv', 'Rocky 3.mkv', 'Rocky 4 (1985).mkv']).map((e) => e.$3),
        [null, null, null]);
    // Títulos que empiezan por un número, sin separador.
    expect(
        all(['12 Monos (1995).mkv', '21 Gramos.mkv', '1917 (2019).mkv',
            '2001 A Space Odyssey (1968).mkv'], ['Pelis']).map((e) => e.$3),
        [null, null, null, null]);
    // Numeradas al inicio pero sueltas en la raíz: no hay serie que nombrar.
    expect(all(['01 - Dune.mkv', '02 - Alien.mkv']).map((e) => e.$3),
        [null, null]);
    // Un único archivo numerado en su carpeta no hace una serie.
    expect(all(['01 - Dune.mkv', 'Alien (1979).mkv'], ['Pelis']).map((e) => e.$3),
        [null, null]);
    for (final n in ['Blade Runner 2049 (2017).mkv', 'Los 4 Caminos 2019.avi',
        'Ocean Drive - 2004 - Castellano.m4v', 'Apolo 13 (1995).mkv',
        'Cumpleaños de Ana.mp4', 'VID_20230514_101010.mp4']) {
      expect(parseDriveVideoName(n).isEpisode, isFalse, reason: n);
    }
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
