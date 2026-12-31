import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/glyph_guard.dart';

void main() {
  late int probes, heals;
  late bool busy;
  late List<List<String>> answers;
  const sick = ['bodyStrong:c'];

  Future<GlyphGuard> guard(WidgetTester t) async {
    final g = GlyphGuard(
      busy: () => busy,
      probe: () async =>
          answers.length > 1 ? answers.removeAt(0) : answers.single,
      heal: () async {
        heals++;
        return true;
      },
      onProbe: () => probes++,
    )..start();
    await t.pumpWidget(const SizedBox());
    return g;
  }

  setUp(() {
    probes = heals = 0;
    busy = false;
    answers = [const []];
  });

  testWidgets('texto sano: mira dos veces por superficie y no toca nada',
      (t) async {
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    expect(probes, 1);
    await t.pump(const Duration(minutes: 5));
    expect((probes, heals), (2, 0));
    g.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await t.pump(GlyphGuard.first);
    await t.pump(const Duration(minutes: 5));
    expect((probes, heals), (4, 0));
    g.dispose();
  });

  testWidgets('rotas en la bienvenida: las cura en el primer segundo, aunque se '
      'esté usando el mando', (t) async {
    answers = [sick, const []];
    final g = await guard(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump(GlyphGuard.first);
    await t.pump();
    expect(heals, 1);
    await t.pump(const Duration(minutes: 5));
    expect(heals, 1);
    g.dispose();
  });

  testWidgets('se rompen después: la segunda mirada espera a que se suelte el mando',
      (t) async {
    answers = [const [], sick, const []];
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    for (var i = 0; i < 10; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(seconds: 1));
    }
    expect((probes, heals), (1, 0));
    await t.pump(GlyphGuard.retry * 2);
    await t.pump();
    expect(heals, 1);
    g.dispose();
  });

  testWidgets('si no se curan, no parpadea sin fin', (t) async {
    answers = [sick];
    final g = await guard(t);
    for (var i = 0; i < 6; i++) {
      g.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await t.pump(GlyphGuard.first);
      await t.pump(GlyphGuard.settle);
      await t.pump();
    }
    expect(heals, GlyphGuard.maxHeals);
    g.dispose();
  });

  testWidgets('con vídeo, nunca', (t) async {
    answers = [sick, const []];
    busy = true;
    final g = await guard(t);
    await t.pump(const Duration(minutes: 1));
    expect(probes, 0);
    busy = false;
    await t.pump(GlyphGuard.retry);
    await t.pump();
    expect(heals, 1);
    g.dispose();
  });

  testWidgets('cerrada, no mira', (t) async {
    (await guard(t)).dispose();
    await t.pump(const Duration(minutes: 1));
    expect(probes, 0);
  });

  testWidgets('avisa de lo detectado y de lo curado, con las letras', (t) async {
    final log = <String>[];
    final before = debugPrint;
    debugPrint = (m, {wrapWidth}) => log.add(m!.replaceAll(RegExp(r'ms=\d+'), 'ms'));
    answers = [sick, const [], const []];
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump();
    debugPrint = before;
    expect(log, [
      'RENSI_LETRAS detectado n=1 letras=bodyStrong:c ms',
      'RENSI_LETRAS curado ms',
    ]);
    g.dispose();
  });

  testWidgets('sin nada que mirar no pide ni un cuadro', (t) async {
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump(GlyphGuard.settle);
    expect(probes, 2);
    expect(t.binding.hasScheduledFrame, isFalse);
    g.dispose();
  });
}
