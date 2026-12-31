import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/rensi_display.dart';
import 'package:rensi_iptv/diagnostics/glyph_guard.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

void main() {
  late int probes, heals;
  late List<String> steps;
  late bool busy;
  late List<List<String>> answers;
  const sick = ['bodyStrong:c'];

  Future<GlyphGuard> guard(WidgetTester t, {bool onlyWarn = false}) async {
    final g = GlyphGuard(
      busy: () => busy,
      probe: (_) async {
        steps.add('mira');
        return GlyphLook(
            answers.length > 1 ? answers.removeAt(0) : answers.single, 'ms=1');
      },
      calm: () async => steps.add('quieta'),
      heal: () async {
        steps.add('recrea');
        heals++;
        return true;
      },
      onProbe: () => probes++,
      onlyWarn: onlyWarn,
    )..start();
    await t.pumpWidget(const SizedBox());
    return g;
  }

  setUp(() {
    probes = heals = 0;
    steps = [];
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

  testWidgets('si no se curan, parpadea dos veces como mucho', (t) async {
    answers = [sick];
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump();
    expect(heals, 1);
    for (var i = 0; i < 6; i++) {
      await t.pump(GlyphGuard.healEvery);
      g.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await t.pump(GlyphGuard.first);
      await t.pump(GlyphGuard.settle);
      await t.pump();
    }
    expect(heals, GlyphGuard.maxHeals);
    g.dispose();
  });

  testWidgets('curadas y rotas otra vez: el segundo parpadeo espera', (t) async {
    answers = [sick, const [], sick];
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump(GlyphGuard.settle);
    await t.pump();
    expect(heals, 1);
    await t.pump(GlyphGuard.healEvery);
    g.lookSoon();
    await t.pump(GlyphGuard.settle);
    await t.pump();
    expect(heals, 2);
    g.dispose();
  });

  testWidgets('si la superficie nueva también pierde letras, lo intenta otra vez '
      'enseguida; y siempre mira con la pantalla quieta', (t) async {
    answers = [sick, sick, sick, const []];
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump();
    expect(steps, ['quieta', 'mira', 'recrea', 'quieta', 'mira']);
    await t.pump(GlyphGuard.retry);
    await t.pump();
    expect(steps.skip(5), ['quieta', 'mira', 'recrea', 'quieta', 'mira']);
    await t.pump(const Duration(minutes: 5));
    expect(heals, 2);
    g.dispose();
  });

  testWidgets('el segundo parpadeo espera a que se suelte el mando', (t) async {
    answers = [sick];
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump();
    expect(heals, 1);
    for (var i = 0; i < 20; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(seconds: 1));
    }
    expect(heals, 1);
    await t.pump(GlyphGuard.quiet);
    await t.pump(GlyphGuard.retry);
    await t.pump();
    expect(heals, 2);
    g.dispose();
  });

  testWidgets('la pantalla quieta: espera a que deje de pintar, con un límite',
      (t) async {
    final spin = AnimationController(vsync: t, duration: const Duration(seconds: 1));
    var done = false;
    Future<void> wait() async {
      done = false;
      unawaited(GlyphGuard.stillScreen().then((_) => done = true));
    }

    await wait();
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect(done, isFalse);
    await t.pump(const Duration(milliseconds: 50));
    expect(done, isTrue);

    spin.repeat();
    await wait();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(done, isFalse, reason: 'sigue pintando');
    spin.stop();
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(done, isTrue);
    spin.dispose();
  });

  testWidgets('se rompen más tarde: mira al cargar una lista, al volver a Inicio '
      '(una vez por minuto) y al cambiar el tamaño del texto', (t) async {
    addTearDown(() => RensiDisplay.instance.debugSet());
    final g = await guard(t);
    await t.pump(GlyphGuard.first);
    await t.pump(GlyphGuard.settle);
    expect(probes, 2);

    g.lookSoon();
    await t.pump(GlyphGuard.settle);
    expect(probes, 3);

    for (var i = 0; i < 4; i++) {
      g.backHome();
      await t.pump(const Duration(seconds: 10));
    }
    expect(probes, 4);
    await t.pump(GlyphGuard.homeEvery);
    g.backHome();
    await t.pump(GlyphGuard.settle);
    expect(probes, 5);

    answers = [sick, const []];
    RensiDisplay.instance.debugSet(tvTextScale: 1.15);
    await t.pump(GlyphGuard.settle);
    await t.pump();
    expect((probes, heals), (6, 1));
    g.dispose();
  });

  testWidgets('en solo aviso no recrea nada', (t) async {
    answers = [sick];
    final g = await guard(t, onlyWarn: true);
    await t.pump(GlyphGuard.first);
    await t.pump(GlyphGuard.settle);
    expect((probes, heals), (2, 0));
    g.dispose();
  });

  test('solo en TV con chip MediaTek', () {
    DeviceVideoFacts facts({bool tv = true, String platform = 'mt9689'}) =>
        DeviceVideoFacts(isTelevision: tv, platform: platform, hardware: platform);
    bool on(DeviceVideoFacts? f, {bool tv = true}) =>
        GlyphGuard.affects(f, television: tv);
    expect(on(facts()), isTrue);
    expect(on(facts(platform: 'amlogic')), isFalse);
    expect(on(facts(tv: false), tv: false), isFalse);
    expect(on(facts(), tv: false), isFalse);
    expect(on(null), isFalse);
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
