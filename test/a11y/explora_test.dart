import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'screen_walk.dart';
void main() {
  for (final n in walkedScreens.keys) {
    for (final (l, s) in [('es', 1.3), ('ar', 1.0)]) {
      testWidgets('$n $l $s', (t) async {
        final w = await walkScreen(t, n, locale: Locale(l), textScale: s);
        // ignore: avoid_print
        print('@@ $n $l $s visitados=${w.visited.length}\n@@   desb=${w.overflows}\n@@   err=${w.errors}\n@@   sin=${w.unlabelled}');
      }, timeout: const Timeout(Duration(seconds: 90)));
    }
  }
}
