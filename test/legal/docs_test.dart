import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Lo que se publica en el repositorio no puede quedarse atrás.
void main() {
  final docs = [
    for (final f in ['README.md', 'README.en.md', 'CONTRIBUTING.md', 'PRIVACY_POLICY.md'])
      File(f),
    ...Directory('docs/ayuda').listSync().whereType<File>(),
  ];

  test('el README no cita una versión distinta de la de pubspec', () {
    final version = RegExp(r'^version: ([\d.]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())![1];
    for (final f in docs.take(2)) {
      // Con «v» o tras «versión»: así se citan las de Rensi.
      for (final m in RegExp(r'(?:\bv|(?:versión|version)[ -])(\d+\.\d+\.\d+)')
          .allMatches(f.readAsStringSync())) {
        expect(m[1], version, reason: f.path);
      }
    }
  });

  test('los enlaces internos existen', () {
    for (final f in docs) {
      final text = f.readAsStringSync();
      for (final m in RegExp(r'(?:\]\(|src=")([^)"#\s]+)').allMatches(text)) {
        final link = m[1]!;
        if (link.startsWith('http')) continue;
        expect(File('${f.parent.path}/$link').existsSync(), isTrue,
            reason: '${f.path} → $link');
      }
    }
  });

  test('avisos obligatorios', () {
    for (final f in docs.take(2)) {
      final text = f.readAsStringSync();
      expect(text, contains(RegExp('no incluye contenido|not include any content')));
      expect(text, contains('TMDB'));
      expect(text, contains(RegExp('traducción automática|machine translated')));
      expect(text, contains(RegExp('([0-9A-F]{2}:){31}[0-9A-F]{2}')));
    }
  });
}
