// Ensambla lib/l10n/app_<idioma>.arb a partir de los fragmentos
// lib/l10n/src/<flujo>/<idioma>.arb. Uso: dart tool/l10n_merge.dart
//
// - El fragmento `base` contiene los textos históricos y define los idiomas.
// - Cada flujo de trabajo escribe SOLO en su carpeta; `en.arb` es obligatorio
//   en cada fragmento; si falta un idioma o una clave, se usa el texto inglés.
// - Una clave repetida en dos fragmentos es un error.
// Sin dependencias: se puede ejecutar antes de `flutter pub get`.
import 'dart:convert';
import 'dart:io';

void main() {
  final src = Directory('lib/l10n/src');
  final base = Directory('${src.path}/base');
  if (!base.existsSync()) {
    stderr.writeln('l10n_merge: falta ${base.path}');
    exit(2);
  }
  final langs = base
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.arb'))
      .map((f) => f.uri.pathSegments.last.replaceAll('.arb', ''))
      .toList()
    ..sort();
  final fragments = src
      .listSync()
      .whereType<Directory>()
      .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
      .where((n) => n != 'base')
      .toList()
    ..sort();
  var errors = 0;
  Map<String, dynamic> read(String frag, String lang) {
    final f = File('${src.path}/$frag/$lang.arb');
    if (!f.existsSync()) return <String, dynamic>{};
    try {
      return Map<String, dynamic>.from(jsonDecode(f.readAsStringSync()) as Map);
    } catch (e) {
      stderr.writeln('l10n_merge: JSON inválido en ${f.path}: $e');
      errors++;
      return <String, dynamic>{};
    }
  }

  final owner = <String, String>{};
  for (final k in read('base', 'en').keys) {
    owner[k] = 'base';
  }
  for (final frag in fragments) {
    final en = read(frag, 'en');
    if (en.isEmpty) {
      stderr.writeln('l10n_merge: el fragmento "$frag" no tiene en.arb');
      errors++;
    }
    for (final k in en.keys) {
      if (k == '@@locale') continue;
      final prev = owner[k];
      if (prev != null) {
        stderr.writeln('l10n_merge: clave "$k" repetida en "$prev" y "$frag"');
        errors++;
      }
      owner[k] = frag;
    }
  }
  if (errors > 0) exit(1);
  const encoder = JsonEncoder.withIndent('  ');
  for (final lang in langs) {
    final out = <String, dynamic>{...read('base', lang)};
    for (final frag in fragments) {
      final en = read(frag, 'en');
      final tr = read(frag, lang);
      for (final e in en.entries) {
        if (e.key == '@@locale') continue;
        if (e.key.startsWith('@')) {
          // Metadatos (marcadores de posición): solo en la plantilla inglesa.
          if (lang == 'en') out[e.key] = e.value;
          continue;
        }
        out[e.key] = tr[e.key] ?? e.value;
      }
    }
    // Un `select` o `plural` que en este idioma solo tiene la rama `other`
    // dice siempre lo mismo: se deja en su texto. Cada uno cuesta código en
    // los 10 idiomas («a la 1:05» solo cambia en español y portugués). La
    // plantilla inglesa no se toca: de ella salen los parámetros.
    if (lang != 'en') {
      for (final e in out.entries.toList()) {
        final v = e.value;
        if (v is String && !e.key.startsWith('@')) out[e.key] = soloOther(v);
      }
    }
    final f = File('lib/l10n/app_$lang.arb');
    final text = '${encoder.convert(out)}\n';
    if (!f.existsSync() || f.readAsStringSync() != text) f.writeAsStringSync(text);
  }
  stdout.writeln('l10n_merge: ${langs.length} idiomas, ${fragments.length + 1} fragmentos, ${owner.length} claves');
}

final _cabecera = RegExp(r'\{\s*[A-Za-z_]\w*\s*,\s*(?:plural|select)\s*,\s*other\s*\{');

/// [text] sin los `{x, select, other{…}}` y `{x, plural, other{…}}` de una
/// sola rama: queda lo de dentro. Lo que tenga más ramas no se toca.
String soloOther(String text) {
  var from = 0;
  while (true) {
    final m = _cabecera.allMatches(text, from).firstOrNull;
    if (m == null) return text;
    // Cierre de la rama `other` y, justo después, el del marcador entero.
    var depth = 1, i = m.end;
    while (i < text.length && depth > 0) {
      if (text[i] == '{') depth++;
      if (text[i] == '}') depth--;
      i++;
    }
    final rest = text.substring(i);
    final close = RegExp(r'^\s*\}').firstMatch(rest);
    if (depth != 0 || close == null) {
      from = m.end; // tiene más ramas (o está mal cerrado): se deja
      continue;
    }
    text = text.substring(0, m.start) +
        text.substring(m.end, i - 1) +
        rest.substring(close.end);
    from = m.start;
  }
}
