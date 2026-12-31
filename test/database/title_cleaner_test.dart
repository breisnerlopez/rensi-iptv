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
      'El Ñandú': 'nandu',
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
