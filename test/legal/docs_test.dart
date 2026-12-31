import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/about/about_screen.dart';

/// Lo que se publica en el repositorio no puede quedarse atrás.
void main() {
  final docs = [
    for (final f in [
      'README.md',
      'README.en.md',
      'CONTRIBUTING.md',
      'PRIVACY.md',
      'PRIVACY_POLICY.md',
      'docs/PRIVACIDAD.md',
    ])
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

  test('TMDB y Trakt: el aviso literal, donde lo buscan', () {
    for (final f in [
      'README.md',
      'README.en.md',
      'PRIVACY.md',
      'docs/PRIVACIDAD.md',
      'NOTICE',
    ]) {
      final text =
          File(f).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
      expect(text, contains(RensiNotices.tmdb), reason: f);
      expect(text, contains(RensiNotices.trakt), reason: f);
    }
  });

  test('las dos políticas tienen los mismos apartados y la misma fecha', () {
    final en = File('PRIVACY.md').readAsStringSync();
    final es = File('docs/PRIVACIDAD.md').readAsStringSync();
    List<int> shape(String s) => [
          for (final m in RegExp(r'^(#+) ', multiLine: true).allMatches(s))
            m[1]!.length,
        ];
    expect(shape(es), shape(en));
    String day(String s) => RegExp(r'(\d+) (?:de )?\w+ (?:de )?(20\d\d)')
        .firstMatch(s)!
        .groups([1, 2]).join('-');
    expect(day(es), day(en));
  });
}
