import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/screens/catalog/catalog_alphabet.dart';

/// Iniciales en el orden de la lista: «inicial: títulos».
List<CatalogLetter> _raw(Map<String, int> counts) {
  var offset = 0;
  return [
    for (final MapEntry(:key, :value) in counts.entries)
      CatalogLetter(key, (offset += value) - value, value),
  ];
}

String _labels(CatalogAlphabet a) => a.letters.map((l) => l.label).join(' ');
const _az = 'A B C D E F G H I J K L M N O P Q R S T U V W X Y Z';

void main() {
  final mixed = _raw({
    '#': 10, 'A': 100, 'B': 0, 'N': 50, 'Ñ': 2, 'O': 40, 'Z': 5, //
    'Б': 4, 'М': 3, 'ا': 6, 'अ': 2, 'த': 1, 'か': 2, '中': 1, '国': 1,
  });

  test('español: A–Z con Ñ y «#», sin otros alfabetos', () {
    final a = CatalogAlphabet(mixed, 'es');
    expect(_labels(a), '# ${_az.replaceFirst('N', 'N Ñ')}');
    expect(a.letters, hasLength(28));
    expect(a.letters.first.count, 10 + 20);
    expect(a.letters.map((l) => l.count).reduce((x, y) => x + y), 227);
    // Cada posición tiene su entrada, también las del final.
    expect(a.labelAt(0), '#');
    expect(a.labelAt(10), 'A');
    expect(a.labelAt(161), 'Ñ');
    expect(a.labelAt(226), '#');
    expect(a.labelAt(227), isNull);
    // Sin títulos en la B: a la N, la siguiente que tiene.
    expect(a.letters[2].count, 0);
    expect(a.offsetOf('B', from: 0), 110);
    // «#» desde fuera va a las cifras; repetido, a los otros alfabetos.
    expect(a.offsetOf('#', from: 50), 0);
    expect(a.offsetOf('#', from: 0), 207);
    expect(a.offsetOf('#', from: 207), 0);
  });

  test('en otro idioma latino la Ñ es parte de la N', () {
    final a = CatalogAlphabet(mixed, 'en');
    expect(_labels(a), '# $_az');
    expect(a.letters.firstWhere((l) => l.label == 'N').count, 52);
    expect(a.labelAt(161), 'N');
  });

  test('un alfabeto ajeno con más del 20 % lleva una sola entrada', () {
    final a = CatalogAlphabet(
        _raw({'A': 70, 'Б': 20, 'М': 10, 'ا': 5}), 'es');
    expect(a.letters.last.label, 'АБВ');
    expect(a.letters.last.count, 30);
    expect(a.letters.last.offset, 70);
    expect(a.labelAt(95), 'АБВ');
    expect(a.labelAt(103), '#');
  });

  test('ruso: su alfabeto si hay títulos; si apenas hay, el latino', () {
    final ru = CatalogAlphabet(
        _raw({'A': 40, 'А': 30, 'Ё': 1, 'Я': 30}), 'ru');
    expect(ru.letters, hasLength(31));
    expect(_labels(ru), startsWith('# ABC А Б В'));
    expect(ru.letters[1].count, 40);
    expect(_labels(CatalogAlphabet(mixed, 'ru')), '# $_az');
  });

  test('árabe y hindi caben en la tira', () {
    final ar = CatalogAlphabet(_raw({'أ': 5, 'ا': 5, 'ب': 5}), 'ar');
    expect(ar.letters, hasLength(29));
    expect(ar.labelAt(0), 'ا');
    final hi = CatalogAlphabet(
        _raw({for (var c = 0x905; c < 0x939; c++) String.fromCharCode(c): 1}),
        'hi');
    expect(hi.letters.length, lessThanOrEqualTo(30));
    expect([for (var i = 0; i < 52; i++) hi.labelAt(i)], everyElement(isNot('#')));
  });

  test('vacío', () {
    expect(CatalogAlphabet(const [], 'es').letters, isEmpty);
    expect(CatalogAlphabet(_raw({'#': 0, 'A': 0}), 'es').letters, isEmpty);
  });
}
