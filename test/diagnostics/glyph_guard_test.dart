import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/glyph_guard.dart';

void main() {
  late int probes, heals;
  late bool busy;
  late List<List<String>> answers;

  GlyphGuard guard() => GlyphGuard(
        busy: () => busy,
        probe: () async => answers[probes++ % answers.length],
        heal: () async {
          heals++;
          return true;
        },
      )..start();

  setUp(() {
    probes = heals = 0;
    busy = false;
    answers = [const []];
  });

  testWidgets('texto sano: mira una vez y no toca nada', (t) async {
    final g = guard();
    await t.pump(GlyphGuard.settle);
    await t.pump(const Duration(minutes: 5));
    expect((probes, heals), (1, 0));
    g.schedule(); // vuelve a la app
    await t.pump(GlyphGuard.settle);
    expect((probes, heals), (2, 0));
    g.dispose();
  });

  testWidgets('letras rotas: recrea la superficie y comprueba', (t) async {
    answers = [
      ['bodyStrong:c'],
      const []
    ];
    final g = guard();
    await t.pump(GlyphGuard.settle);
    await t.pump(const Duration(minutes: 5));
    expect((probes, heals), (2, 1));
    g.dispose();
  });

  testWidgets('si no se curan, no parpadea sin fin', (t) async {
    answers = [
      ['bodyStrong:c']
    ];
    final g = guard();
    for (var i = 0; i < 6; i++) {
      g.schedule();
      await t.pump(GlyphGuard.settle);
      await t.pump();
    }
    expect(heals, GlyphGuard.maxHeals);
    g.dispose();
  });

  testWidgets('con vídeo o usando el mando, espera', (t) async {
    answers = [
      ['bodyStrong:c'],
      const []
    ];
    busy = true;
    final g = guard();
    await t.pump(const Duration(minutes: 1));
    expect(probes, 0);
    busy = false;
    for (var i = 0; i < 10; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(seconds: 1));
    }
    expect(probes, 0);
    await t.pump(GlyphGuard.retry * 2);
    await t.pump();
    expect(heals, 1);
    g.dispose();
  });

  testWidgets('cerrada, no mira', (t) async {
    guard().dispose();
    await t.pump(const Duration(minutes: 1));
    expect(probes, 0);
  });
}
