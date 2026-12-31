import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The base texts, as they are before being merged.
void main() {
  Map<String, dynamic> read(File f) =>
      json.decode(f.readAsStringSync()) as Map<String, dynamic>;
  Set<String> placeholders(Object? text) => {
        for (final m in RegExp(r'\{(\w+)').allMatches('$text')) m[1]!,
      };

  final dir = Directory('lib/l10n/src/base');
  final english = read(File('${dir.path}/en.arb'));
  final keys = {for (final k in english.keys) if (!k.startsWith('@')) k};
  // Written with other scripts: there an English text is one left behind.
  const otherScript = {'ar', 'hi', 'ru', 'zh'};

  for (final file in dir.listSync().whereType<File>()) {
    final language = file.uri.pathSegments.last.split('.').first;
    if (!file.path.endsWith('.arb') || language == 'en') continue;

    test('$language has every text', () {
      final own = read(file);
      expect(keys.difference(own.keys.toSet()), isEmpty);
      for (final k in keys) {
        expect('${own[k]}'.trim(), isNotEmpty, reason: k);
        expect(
          placeholders(own[k]).containsAll(placeholders(english[k])
              .where((p) => '${english[k]}'.contains('{$p}'))),
          isTrue,
          reason: k,
        );
      }
      // Fast forward was "search", and a film's trailer one for a car.
      expect(own['trailer'], isNot(anyOf('Anhänger', 'Reboque')));
      if (otherScript.contains(language)) {
        for (final k in ['seek_gesture', 'play', 'import_file', 'trailer']) {
          expect(own[k], isNot(english[k]), reason: k);
        }
      }
    });
  }
}
