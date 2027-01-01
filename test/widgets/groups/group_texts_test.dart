import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Los textos de contenido del grupo (`grp_*`): completos en los diez idiomas,
/// sin ninguno que se haya quedado en el inglés de reserva, con los textos
/// exactos del alcance de producción, y sin claves muertas.
void main() {
  const langs = ['en', 'es', 'de', 'fr', 'pt', 'ru', 'tr', 'hi', 'ar', 'zh'];
  final dir = Directory('lib/l10n/src/grupos_contenido');

  Map<String, String> read(String lang) => {
        for (final e in (jsonDecode(
                    File('${dir.path}/$lang.arb').readAsStringSync())
                as Map<String, dynamic>)
            .entries)
          if (!e.key.startsWith('@')) e.key: '${e.value}',
      };

  test('los diez idiomas tienen todas las claves, y todas son grp_*', () {
    final en = read('en');
    expect(en.keys.every((k) => k.startsWith('grp_')), isTrue);
    for (final lang in langs) {
      final t = read(lang);
      expect(t.keys.toSet(), en.keys.toSet(), reason: lang);
      for (final e in t.entries) {
        expect(e.value.trim(), isNotEmpty, reason: '$lang ${e.key}');
      }
    }
  });

  test('ninguna traducción se quedó en inglés', () {
    final en = read('en');
    // Iguales de verdad en ese idioma.
    const same = {
      'fr:grp_lista_movie',
      'de:grp_lista_movie',
      'tr:grp_lista_movie',
    };
    final found = <String>[];
    for (final lang in langs.skip(1)) {
      final t = read(lang);
      for (final k in en.keys) {
        if (same.contains(k) || same.contains('$lang:$k')) continue;
        if (t[k] == en[k]) found.add('$lang $k: ${t[k]}');
      }
    }
    expect(found, isEmpty, reason: found.join('\n'));
  });

  test('los textos del alcance de producción, tal cual', () {
    final es = read('es');
    expect(es['grp_fila_title'], 'De tu grupo');
    expect(es['grp_fila_by'], 'Lo recomienda {name}');
    expect(es['grp_fila_missing'], 'No está en tu proveedor ({n})');
    expect(es['grp_rec_action'], 'Recomendar al grupo');
    expect(es['grp_act_follow'], 'Seguir donde lo dejó {name}');
    expect(es['grp_rec_pending'],
        'Se enviará cuando vuelva la conexión con el grupo');
    expect(
        es['grp_estado_quota'],
        'Se alcanzó el límite de hoy. Tu grupo se pondrá al día hacia las '
        '{hora}; no se pierde nada.');
    expect(es['grp_estado_offline'], 'Sin conexión · datos de {when}');
    expect(es['grp_fin_expelled'], 'Ya no estás en este grupo.');
    expect(es['grp_fin_gone'], 'Este grupo se ha borrado.');
    expect(es['grp_lista_title'], 'Lista del grupo');
    expect(es['grp_lista_seen'], 'La vi');
    expect(es['grp_lista_joining'], 'Me apunto');
  });

  test('en pantalla no se nombra el servicio ni el cifrado', () {
    for (final lang in langs) {
      for (final e in read(lang).entries) {
        expect(
            RegExp('firebase|firestore|cifrad|encrypt', caseSensitive: false)
                .hasMatch(e.value),
            isFalse,
            reason: '$lang ${e.key}: ${e.value}');
      }
    }
  });

  test('los plurales están en los idiomas que los necesitan', () {
    for (final k in ['grp_hace_d', 'grp_act_devices', 'grp_lista_none_body']) {
      expect(read('ru')[k], allOf(contains('few{'), contains('many{')),
          reason: k);
      expect(read('ar')[k], allOf(contains('=2{'), contains('few{')),
          reason: k);
      for (final lang in langs) {
        expect(read(lang)[k], contains('other{'), reason: '$lang $k');
      }
    }
  });

  test('ninguna clave muerta: todas se usan en lib/', () {
    final code = StringBuffer();
    for (final d in ['lib/widgets/groups', 'lib/screens/groups_content',
        'lib/navigation/home', 'lib/screens/detail', 'lib/redesign']) {
      for (final f in Directory(d)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        code.write(f.readAsStringSync());
      }
    }
    final all = code.toString();
    final dead = [
      for (final k in read('en').keys)
        if (!RegExp('\\b$k\\b').hasMatch(all)) k,
    ];
    expect(dead, isEmpty, reason: 'sin uso: ${dead.join(', ')}');
  });
}
