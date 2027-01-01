// Retroceso en directo con el mando: cruceta, OK y ATRÁS.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';

import '../../../integration/harness.dart' show loadFonts;
import 'fake_controls_delegate.dart';

const ok = LogicalKeyboardKey.select;
const up = LogicalKeyboardKey.arrowUp;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const back = LogicalKeyboardKey.goBack;

Duration s(num v) => Duration(milliseconds: (v * 1000).round());

LiveShift shift({int behind = 0, int available = 1200}) => LiveShift(
      window: const Duration(minutes: 30),
      available: Duration(seconds: available),
      behind: Duration(seconds: behind),
      liveAt: DateTime(2027, 1, 1, 21, 30),
    );

void main() {
  setUpAll(loadFonts);

  Future<void> send(WidgetTester t, List<LogicalKeyboardKey> ks) async {
    for (final k in ks) {
      final p = k == back ? PhysicalKeyboardKey.escape : null;
      await t.sendKeyDownEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
      await t.sendKeyUpEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  void run(String name, LiveShift? initial,
      Future<void> Function(WidgetTester t, ControlsHarness h, FakeControlsDelegate d) body) {
    testWidgets(name, (t) async {
      final d = FakeControlsDelegate.live()..liveShift.value = initial;
      final h = await ControlsHarness.pump(t, d);
      await body(t, h, d);
      await h.close();
    });
  }

  run('apagado: IZQUIERDA y DERECHA siguen siendo lista y último canal', null,
      (t, h, d) async {
    await send(t, [left]);
    expect(h.c.layer, TvPlayerLayer.panel);
    expect(d.log.where((l) => l.startsWith('shiftTo')), isEmpty);
    expect(h.c.optionIds, isNot(contains('pause')));
  });

  run('IZQUIERDA retrocede: acumula pulsaciones y salta una vez', shift(),
      (t, h, d) async {
    await send(t, [left, left, left]);
    expect(h.c.layer, TvPlayerLayer.banner);
    expect(h.c.isShifting, isTrue);
    expect(h.c.shiftBehind, const Duration(seconds: 30));
    expect(find.byKey(const ValueKey('player_live_shift_bar')), findsOneWidget);
    expect(find.text('−00:30'), findsOneWidget);
    expect(d.log.where((l) => l.startsWith('shiftTo')), isEmpty);
    await t.pump(s(0.8));
    expect(d.log.where((l) => l.startsWith('shiftTo')), ['shiftTo:30']);
    expect(h.c.isShifting, isFalse);
  });

  run('la barra lleva la hora real: la más antigua, la del directo y la que se ve',
      shift(behind: 155), (t, h, d) async {
    await send(t, [left]);
    await t.pump(s(0.8));
    // 21:30 − 20 min guardados; viendo 21:30 − 2:45.
    expect(find.text('21:10'), findsOneWidget);
    expect(find.text('21:30'), findsWidgets);
    expect(find.text('21:27'), findsOneWidget);
    expect(find.text('−02:45'), findsOneWidget);
  });

  run('mantener pulsado acelera y no pasa de lo guardado', shift(available: 400),
      (t, h, d) async {
    await t.sendKeyDownEvent(left);
    for (var i = 0; i < 60; i++) {
      await t.sendKeyRepeatEvent(left);
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.sendKeyUpEvent(left);
    expect(h.c.shiftBehind, const Duration(seconds: 400));
    await t.pump(s(0.8));
    expect(d.log.last, 'shiftTo:400');
  });

  run('DERECHA adelanta hasta el directo; ya en él, lo dice', shift(behind: 25),
      (t, h, d) async {
    await send(t, [right, right]);
    expect(h.c.shiftBehind, const Duration(seconds: 5));
    await send(t, [right]);
    expect(h.c.shiftBehind, Duration.zero);
    await t.pump(s(0.8));
    expect(d.log.last, 'shiftTo:0');
    d.log.clear();
    await send(t, [right]);
    expect(find.text('Ya estás en directo'), findsOneWidget);
    expect(d.log.where((l) => l.startsWith('shiftTo')), isEmpty);
    await t.pump(s(4));
  });

  run('recién abierto el canal no hay a dónde retroceder', shift(available: 4),
      (t, h, d) async {
    await send(t, [left]);
    expect(find.text('Aún no hay nada guardado'), findsOneWidget);
    expect(h.c.isShifting, isFalse);
    await t.pump(s(4));
  });

  run('ATRÁS cancela el salto sin aplicarlo', shift(), (t, h, d) async {
    await send(t, [left, left, back]);
    expect(h.c.isShifting, isFalse);
    await t.pump(s(1));
    expect(d.log.where((l) => l.startsWith('shiftTo')), isEmpty);
  });

  run('OK abre las fichas con «Pausa» la primera; pausar y seguir no vuelve al directo',
      shift(), (t, h, d) async {
    await send(t, [ok]);
    expect(h.c.layer, TvPlayerLayer.options);
    expect(h.c.focusId, 'pause');
    expect(h.c.optionIds, isNot(contains('go_live')));
    await send(t, [ok]);
    expect(d.paused, isTrue);
    expect(find.text('Seguir'), findsOneWidget);
    // Cerradas las fichas, OK sigue donde se dejó.
    await send(t, [back]);
    d.log.clear();
    await send(t, [ok]);
    expect(d.paused, isFalse);
    expect(d.log, contains('play'));
    expect(d.log, isNot(contains('live')));
  });

  run('en pausa no sale el aviso de «Volver al directo» a los 30 s: se sigue donde se dejó',
      shift(), (t, h, d) async {
    await send(t, [ok, ok, back]);
    expect(d.paused, isTrue);
    expect(find.textContaining('OK para seguir'), findsNothing); // sin banner
    await t.pump(s(31));
    expect(h.c.prompt, TvPlayerPrompt.none);
  });

  run('por detrás del directo: marca fija en pantalla y «Volver al directo» la primera ficha',
      shift(behind: 155), (t, h, d) async {
    expect(find.byKey(const ValueKey('player_shift_mark')), findsOneWidget);
    expect(find.text('−02:35'), findsOneWidget);
    await send(t, [ok]);
    expect(h.c.focusId, 'go_live');
    expect(h.c.optionIds.take(2), ['go_live', 'pause']);
    d.log.clear();
    await send(t, [ok]);
    expect(d.log, contains('live'));
  });

  run('en directo no hay marca y el banner dice «EN VIVO»', shift(),
      (t, h, d) async {
    expect(find.byKey(const ValueKey('player_shift_mark')), findsNothing);
    await send(t, [left]);
    await send(t, [right]);
    expect(find.byKey(const ValueKey('player_live_shift_behind')), findsNothing);
    expect(find.text('EN VIVO'), findsWidgets);
    await t.pump(s(1));
  });

  run('ARRIBA y ABAJO siguen cambiando de canal', shift(), (t, h, d) async {
    await send(t, [up]);
    await t.pump(s(1));
    expect(d.log.any((l) => l.startsWith('index')), isTrue);
  });

  run('grabando: marca con la duración', null, (t, h, d) async {
    d.recordingSince = t.binding.clock.now().subtract(const Duration(seconds: 65));
    d.push();
    await t.pump();
    expect(find.byKey(const ValueKey('player_recording_mark')), findsOneWidget);
    expect(find.textContaining('REC 01:0'), findsOneWidget);
    d.recordingSince = null;
    d.push();
    await t.pump();
    expect(find.byKey(const ValueKey('player_recording_mark')), findsNothing);
  });
}
