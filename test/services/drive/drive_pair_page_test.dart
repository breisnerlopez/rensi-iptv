import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// La página `docs/vincular/` tiene sus pruebas en JavaScript; aquí se corren
/// con la suite para que no se queden atrás. Sin Node en la máquina se saltan.
void main() {
  final node = ['node', 'nodejs'].where((n) {
    try {
      return Process.runSync(n, ['--version']).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }).firstOrNull;

  test('las pruebas de la página pasan', () {
    final r = Process.runSync(node!, ['--test', 'docs/vincular/prueba/']);
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect('${r.stdout}', contains('fail 0'));
  }, skip: node == null ? 'no hay Node' : null);

  test('la página no lleva identificadores ni claves de Google', () {
    final key = RegExp(r'AIza[0-9A-Za-z_-]{20,}');
    final client = RegExp(r'\d{6,}-[a-z0-9]+\.apps\.googleusercontent\.com');
    final secret = RegExp(r'GOCSPX-[0-9A-Za-z_-]+');
    for (final f in Directory('docs/vincular')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => !f.path.contains('/prueba/'))) {
      final text = f.readAsStringSync();
      for (final re in [key, client, secret]) {
        expect(re.hasMatch(text), isFalse, reason: '${f.path}: ${re.pattern}');
      }
    }
  });
}
