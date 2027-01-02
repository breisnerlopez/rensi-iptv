// `tool/l10n_merge.dart` deja en su texto los `select`/`plural` que en un
// idioma solo tienen la rama `other`: dicen siempre lo mismo y cada uno cuesta
// código en los 10 idiomas.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/l10n_merge.dart' show soloOther;

void main() {
  test('una sola rama: queda lo de dentro', () {
    expect(soloOther('{hour, select, other{Ends at {time}}}'), 'Ends at {time}');
    expect(soloOther('{n, plural, other{{time} kaldı}}'), '{time} kaldı');
    expect(soloOther('a {x, select, other{b {y}}} c {n, plural, other{{n} d}}'),
        'a b {y} c {n} d');
    // Anidados.
    expect(soloOther('{h, select, other{{n, plural, other{{n} bölüm}}}}'),
        '{n} bölüm');
    expect(soloOther('{ hour ,select , other {X {time}} }'), 'X {time}');
  });

  test('con más ramas no se toca', () {
    for (final t in [
      '{hour, select, one{a la {time}} other{a las {time}}}',
      '{hour, select, other{a las {time}} one{a la {time}}}',
      '{n, plural, =1{1 episodio} other{{n} episodios}}',
      'Sin marcadores',
      '{time}',
      '{part, select, dawn{a} other{b}} y {n, plural, one{c} other{d}}',
    ]) {
      expect(soloOther(t), t);
    }
    // Lo de una rama dentro de uno de varias sí se aplana.
    expect(
        soloOther('{hour, select, one{la {n, plural, other{{n} h}}} other{las}}'),
        '{hour, select, one{la {n} h} other{las}}');
  });

  test('los textos ensamblados conservan sus marcadores de texto', () {
    // En los idiomas ya ensamblados (si lo están) no queda ninguno de una
    // sola rama, y la plantilla inglesa sigue intacta.
    final es = File('lib/l10n/app_es.arb');
    if (!es.existsSync()) return; // sin ensamblar: lo hace tool/bootstrap.sh
    final una = RegExp(r'\{\s*\w+\s*,\s*(?:plural|select)\s*,\s*other\s*\{');
    for (final f in Directory('lib/l10n')
        .listSync()
        .whereType<File>()
        .where((f) => RegExp(r'app_[a-z]+\.arb$').hasMatch(f.path))) {
      if (f.path.endsWith('app_en.arb')) continue;
      final arb = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      for (final e in arb.entries) {
        final v = e.value;
        if (v is String) {
          expect(soloOther(v), v, reason: '${f.path} · ${e.key}');
          if (!una.hasMatch(v)) continue;
          // Si queda una cabecera así, es porque tiene más ramas.
          expect(v, contains(RegExp(r'\}\s*(?:=\d+|[a-z]\w*)\s*\{')),
              reason: '${f.path} · ${e.key}');
        }
      }
    }
  });
}
