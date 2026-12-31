import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Trinquete de literales: fuera de `lib/design/` no se escriben colores,
/// tamaños de letra, radios ni iconos a mano. Lo que ya existía está contado en
/// `literal_baseline.json`, por archivo, y solo puede BAJAR; un archivo nuevo
/// empieza en cero. También vigila `copyWith(fontWeight:)` y las animaciones
/// caras.
///
/// Tras limpiar un archivo, baja su cuenta con:
///   UPDATE_LITERALS=1 flutter test test/design/literals_test.dart
/// (nunca sube nada: si hay de más, falla igual). Solo el integrador, al fusionar
/// ramas que partieron de otra línea base: UPDATE_LITERALS=rebase.
const _baseline = 'test/design/literal_baseline.json';

final Map<String, RegExp> _rules = {
  'color': RegExp(r'\bColor\(0x|\bColor\.from(?:ARGB|RGBO)\(|'
      r'\bColors\.(?!transparent\b)'),
  'fontSize': RegExp(r'\bfontSize:\s*[0-9]'),
  'radio': RegExp(r'\b(?:BorderRadius|Radius)\.circular\(\s*[0-9]'),
  'icono': RegExp(r'(?<!\w)Icons\.'),
  // En las fuentes variables no cambia el dibujo: `estilo.weight(700)`.
  'peso': RegExp(r'\.copyWith\((?:[^()]|\([^()]*\))*\bfontWeight:'),
  // Caras en una TV modesta: el foco de Rensi solo repinta.
  'animación': RegExp(r'\b(?:AnimatedContainer|AnimatedScale|BackdropFilter)\(|'
      r'\bImageFilter\.blur\('),
};

Map<String, Map<String, int>> _scan() {
  final out = <String, Map<String, int>>{};
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .map((f) => f.path)
      .where((p) => p.endsWith('.dart') && !p.endsWith('.g.dart'))
      .where((p) => !p.startsWith('lib/design/') && !p.startsWith('lib/l10n/'))
      .toList()
    ..sort();
  for (final path in files) {
    final source = File(path)
        .readAsLinesSync()
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    final counts = {
      for (final MapEntry(key: k, value: re) in _rules.entries)
        if (re.allMatches(source).isNotEmpty) k: re.allMatches(source).length,
    };
    if (counts.isNotEmpty) out[path] = counts;
  }
  return out;
}

void main() {
  test('no aparecen literales de diseño nuevos fuera de lib/design/', () {
    final now = _scan();
    final file = File(_baseline);
    final base = file.existsSync()
        ? (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as Map).cast<String, int>()))
        : Map.of(now);

    if (Platform.environment['UPDATE_LITERALS'] == 'rebase') {
      base
        ..clear()
        ..addAll(now);
    }
    final worse = <String>[];
    for (final MapEntry(key: path, value: counts) in now.entries) {
      for (final MapEntry(key: rule, value: n) in counts.entries) {
        final was = base[path]?[rule] ?? 0;
        if (n > was) worse.add('$path · $rule: $was → $n');
      }
    }
    expect(worse, isEmpty,
        reason: 'usa RensiColors / RensiType / RensiRadius / RensiIcons '
            '(import package:rensi_iptv/design/design.dart):\n'
            '${worse.join('\n')}');

    // La cuenta también tiene que BAJAR cuando se limpia: si no, se podría volver
    // a ensuciar hasta la cifra antigua.
    if (!Platform.environment.containsKey('UPDATE_LITERALS')) {
      final stale = [
        for (final MapEntry(key: path, value: counts) in base.entries)
          for (final MapEntry(key: rule, value: was) in counts.entries)
            if ((now[path]?[rule] ?? 0) < was)
              '$path · $rule: $was → ${now[path]?[rule] ?? 0}',
      ];
      expect(stale, isEmpty,
          reason: '¡bien, hay menos literales! Apúntalo con '
              'UPDATE_LITERALS=1 flutter test test/design/literals_test.dart:\n'
              '${stale.join('\n')}');
    }

    if (!file.existsSync() ||
        Platform.environment.containsKey('UPDATE_LITERALS')) {
      file.writeAsStringSync(
          '${const JsonEncoder.withIndent(' ').convert(now)}\n');
    }
  });

  test('el detector reconoce lo que prohíbe', () {
    expect(_rules['color']!.hasMatch('color: Colors.white70'), isTrue);
    expect(_rules['color']!.hasMatch('color: const Color(0xFF0B0B0D)'), isTrue);
    expect(_rules['color']!.hasMatch('color: Colors.transparent'), isFalse);
    expect(_rules['color']!.hasMatch('RensiColors.of(context)'), isFalse);
    expect(_rules['fontSize']!.hasMatch('fontSize: 14'), isTrue);
    expect(_rules['fontSize']!.hasMatch('fontSize: t.body.fontSize'), isFalse);
    expect(_rules['radio']!.hasMatch('BorderRadius.circular(12)'), isTrue);
    expect(_rules['icono']!.hasMatch('Icon(Icons.add)'), isTrue);
    expect(_rules['icono']!.hasMatch('RensiIcons.add'), isFalse);
    expect(
        _rules['peso']!.hasMatch(
            't.body.copyWith(color: c.of(x), fontWeight: FontWeight.w700)'),
        isTrue);
    expect(_rules['peso']!.hasMatch('t.body.weight(700).copyWith(color: x)'),
        isFalse);
    expect(_rules['peso']!.hasMatch('TextStyle(fontWeight: FontWeight.w700)'),
        isFalse);
    expect(_rules['animación']!.hasMatch('AnimatedScale(scale: 1)'), isTrue);
  });

  test('sin animaciones caras en el sistema de diseño', () {
    final banned = RegExp(
        r'\b(?:AnimatedContainer|AnimatedScale|BackdropFilter|ImageFilter\.blur)\(');
    final offenders = [
      for (final f in Directory('lib/design')
          .listSync(recursive: true)
          .whereType<File>())
        if (banned.hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(offenders, isEmpty);
  });
}
