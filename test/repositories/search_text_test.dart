import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/search_text.dart';

void main() {
  group('foldSearchText', () {
    const cases = {
      'Niño': 'nino',
      'ÁRBOL Pingüino': 'arbol pinguino',
      "Ocean's Eleven": 'oceans eleven',
      'Spider-Man: No Way Home': 'spider man no way home',
      'E.T. El extraterrestre': 'et el extraterrestre',
      'S.W.A.T.': 'swat',
      'Дюна': 'дюна',
      'Ёлки': 'елки',
      '寄生虫': '寄生虫',
      'Straße œuvre': 'strasse oeuvre',
      '  ¿Qué   pasó?  ': 'que paso',
      'Cafe\u0301': 'cafe', // forma descompuesta
    };
    cases.forEach((raw, folded) {
      test('"$raw" → "$folded"', () => expect(foldSearchText(raw), folded));
    });
  });

  group('indexTitle quita las etiquetas del proveedor', () {
    const cases = {
      '[ES] Niño': 'nino',
      '4K - Dune (2021)': 'dune',
      'ES - Dune': 'dune',
      'ES| Dune 4K': 'dune',
      '|ES| Dune': 'dune',
      'EN: Dune HD': 'dune',
      'TOP 1 - Dune': 'dune',
      '[4K] Dune (DUAL)': 'dune',
      'Dune LATINO HDTS': 'dune',
      'Dune - 2021': 'dune',
      'Rick & Morty': 'rick morty',
      'Rick y Morty': 'rick morty',
      'Rick and Morty': 'rick morty',
      // Lo que NO es etiqueta se conserva.
      'It': 'it',
      'It - Capítulo 2': 'it capitulo 2',
      'Es por tu bien': 'es por tu bien',
      'Blade Runner 2049': 'blade runner 2049',
      '1917': '1917',
      '[REC]': 'rec',
      'X-Men': 'x men',
      // Revisión: paréntesis y corchetes que son parte del título.
      '[REC] 2': 'rec 2',
      '(500) Días juntos': '500 dias juntos',
      'IT: Capítulo Dos': 'it capitulo dos',
      'US: Nosotros': 'us nosotros',
      'Dune (Parte dos)': 'dune parte dos',
      'Room 720': 'room 720',
      'Birdman (o la inesperada virtud)': 'birdman o la inesperada virtud',
      'Y tu mamá también': 'y tu mama tambien',
    };
    cases.forEach((raw, title) {
      test('"$raw" → "$title"', () => expect(indexTitle(raw).title, title));
    });

    test('las etiquetas siguen siendo buscables y el artículo se separa', () {
      final t = indexTitle('[ES] El Padrino (1972) 4K');
      expect(t.title, 'el padrino');
      expect(t.bareTitle, 'padrino');
      expect(t.tags.split(' '), containsAll(['es', '1972', '4k']));
    });
  });

  test('normalizeQuery ignora conectores salvo al principio', () {
    expect(normalizeQuery('Rick & Mor'), 'rick mor');
    expect(normalizeQuery('rick y'), 'rick');
    expect(normalizeQuery('y tu'), 'y tu');
    expect(normalizeQuery('  '), '');
    expect(normalizeQuery('¿?'), '');
  });

  test('editDistance está acotada', () {
    expect(editDistance('matrix', 'matriz'), 1);
    expect(editDistance('dune', 'dune'), 0);
    expect(editDistance('abc', 'xyzuvw', max: 2), 3);
  });
}
