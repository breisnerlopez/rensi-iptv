import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';

void main() {
  CatalogKeys k(String name) => deriveKeys(CatalogRaw(name: name));

  test('separa la obra de los adornos del proveedor', () {
    // nombre → (título, año, calidad, idioma)
    const cases = <String, (String, int?, String?, String?)>{
      'TOP 1 - Vengadores: Doomsday (2026) LATINO HDTS':
          ('Vengadores: Doomsday', 2026, 'CAM', 'LAT'),
      '[ES] El faro': ('El faro', null, null, 'ES'),
      '4K - Dune (2021)': ('Dune', 2021, '4K', null),
      'ES | 4K | Dune': ('Dune', null, '4K', 'ES'),
      '┃ES┃ Coco': ('Coco', null, null, 'ES'),
      'Primate CALIDAD CAM': ('Primate', null, 'CAM', null),
      'Supergirl 4K ULTRA HD+HDR': ('Supergirl', null, '4K', null),
      'Zafiro (DUAL) (2026)': ('Zafiro', 2026, null, 'DUAL'),
      'Matrix 1080p': ('Matrix', null, 'FHD', null),
      'Heat - 1995': ('Heat', 1995, null, null),
      '⭐ Coco HD': ('Coco', null, 'HD', null),
      'VOD | Coco': ('Coco', null, null, null),
      'Una última aventura: Detrás de cámaras (Parte 2)':
          ('Una última aventura: Detrás de cámaras (Parte 2)', null, null, null),
    };
    cases.forEach((name, want) {
      final got = k(name);
      expect((got.title, got.year, got.quality, got.lang), want, reason: name);
    });
  });

  test('prefijos de país, plataforma y separadores raros', () {
    const cases = <String, (String, String?, String?)>{
      'DE - Das Boot': ('Das Boot', null, 'DE'),
      'US - Friends': ('Friends', null, 'EN'),
      'NETFLIX - Dark': ('Dark', null, null),
      'NETFLIX | Dark': ('Dark', null, null),
      'D+ | Loki': ('Loki', null, null),
      'ES • Coco': ('Coco', null, 'ES'),
      'ES★ Coco': ('Coco', null, 'ES'),
      'EX-YU | Film': ('Film', null, null),
      '4K-ES: Coco': ('Coco', '4K', 'ES'),
      '4K-ES - Coco': ('Coco', '4K', 'ES'),
      'XYZ | Coco': ('Coco', null, null),
      'Up | Down': ('Up Down', null, null),
      '300 | El origen de un imperio':
          ('300 El origen de un imperio', null, null),
      '1917 • Edición especial': ('1917 Edición especial', null, null),
      'WALL★E': ('WALL★E', null, null),
      'M•A•S•H': ('M•A•S•H', null, null),
      'Max - El perro': ('Max - El perro', null, null),
      'La La Land': ('La La Land', null, null),
      'Prime | Coco': ('Coco', null, null),
    };
    cases.forEach((name, want) {
      final got = k(name);
      expect((got.title, got.quality, got.lang), want, reason: name);
    });
    final file = k('Coco.2017.1080p.WEB-DL');
    expect((file.title, file.year, file.quality), ('Coco', 2017, 'FHD'));
    expect(k('E.T.').title, 'E.T.');
    expect(k('S.W.A.T.').title, 'S.W.A.T.');
  });

  // Los 200 títulos que pide el plan: cada obra con cada forma de ensuciarla.
  test('200 combinaciones de obra y adorno dan el título limpio', () {
    const works = [
      'Coco', 'El faro', 'Blade Runner 2049', 'X-Men', 'WALL-E', //
      'Spider-Man: No Way Home', '¿Qué pasó ayer?', 'La casa de papel',
      'Die Hard', '12 hombres sin piedad',
    ];
    final dirty = <String Function(String)>[
      (t) => t,
      (t) => 'TOP 3 - $t',
      (t) => 'ES | $t',
      (t) => '|ES| $t',
      (t) => '[LAT] $t',
      (t) => '4K - $t',
      (t) => 'ES | 4K | $t',
      (t) => 'US - $t',
      (t) => 'NETFLIX - $t',
      (t) => 'ES • $t',
      (t) => '⭐ $t',
      (t) => '$t (2019)',
      (t) => '$t - 2019',
      (t) => '$t (2019) LATINO HDTS',
      (t) => '$t 1080p',
      (t) => '$t 4K ULTRA HD+HDR',
      (t) => '$t (DUAL) (2019)',
      (t) => '$t [4K] [VOSE]',
      (t) => '4K-ES: $t (2019)',
      (t) => 'EN ▎$t HD',
    ];
    expect(works.length * dirty.length, 200);
    final wrong = [
      for (final w in works)
        for (final d in dirty)
          if (k(d(w)).title != w) '${d(w)} -> ${k(d(w)).title}',
    ];
    expect(wrong, isEmpty);
  });

  test('no se come palabras que son parte del título', () {
    for (final t in [
      'Blade Runner 2049', '1917', '2012', 'Die Hard', 'IT - Capítulo 2', //
      'Spider-Man: No Way Home', 'X-Men', 'Un Latino en Nueva York', 'It',
      'Rec', '[REC] 2', 'Sub', 'Dual', 'E.T.', 'EL CAM', '¿Qué pasó ayer?',
      'Top Gun', 'La casa de papel', 'WALL-E', 'Se7en', 'Мастер и Маргарита',
    ]) {
      expect(k(t).title, t, reason: t);
    }
  });

  test('clave de orden: sin tildes, sin signos y sin artículo inicial', () {
    const cases = {
      'El Ñandú': 'n~andu',
      'España': 'espana',
      'La La Land': 'la land',
      'The Matrix': 'matrix',
      "L'Avare": 'avare',
      'A todo gas': 'a todo gas',
      'Die Hard': 'die hard',
      '¿Qué pasó ayer?': 'que paso ayer',
      '¡Ávatar!': 'avatar',
      '7 días': '7 dias',
      'El': 'el',
      '***': '***',
      '   ': '',
      'Брат': 'брат',
    };
    cases.forEach((t, want) => expect(k(t).sortName, want, reason: t));
  });

  test('géneros, nota y fechas', () {
    expect(genreKeyOf('Acción, Aventura'), '|accion|aventura|');
    expect(genreKeyOf('Action & Adventure'), genreKeyOf('Action and Adventure'));
    expect(genreKeyOf(' '), isNull);
    expect(deriveKeys(const CatalogRaw(name: 'x', rating: '0', rating5: 3.5))
        .rating, 7);
    expect(deriveKeys(const CatalogRaw(name: 'x', rating: '')).rating, isNull);
    expect(parseEpochSeconds('1700000000'), 1700000000);
    expect(parseEpochSeconds('2023-11-14 22:13:20'),
        DateTime(2023, 11, 14, 22, 13, 20).millisecondsSinceEpoch ~/ 1000);
    expect(parseEpochSeconds('nada'), isNull);
    expect(deriveKeys(const CatalogRaw(name: 'x (1990)', releaseDate: '2004-1-1'))
        .year, 2004);
  });
}
