// «Grabar» en las fichas del directo, con el mando: foco, OK y ATRÁS.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';

import '../../../integration/harness.dart' show loadFonts;
import 'fake_controls_delegate.dart';

const ok = LogicalKeyboardKey.select;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const back = LogicalKeyboardKey.goBack;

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

  /// Hasta la ficha [id] con DERECHA, desde donde esté el foco.
  Future<void> goTo(WidgetTester t, ControlsHarness h, String id) async {
    for (var i = 0; i < 12 && h.c.focusId != id; i++) {
      await send(t, [right]);
    }
    expect(h.c.focusId, id);
  }

  final chip = find.byKey(const ValueKey('f:player:opt:record'));
  final mark = find.byKey(const ValueKey('player_recording_mark'));

  testWidgets('si el canal no se puede grabar (HLS, sin relevo): no hay ficha',
      (t) async {
    final d = FakeControlsDelegate.live();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(h.c.layer, TvPlayerLayer.options);
    expect(h.c.optionIds, isNot(contains('record')));
    expect(chip, findsNothing);
    await h.close();
  });

  testWidgets('la app graba pero este canal no: la ficha sale apagada («No '
      'disponible»), tiene foco, y OK dice por qué sin cerrar las fichas',
      (t) async {
    final d = FakeControlsDelegate.live()
      ..recordBlocked = true
      ..push();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(h.c.optionIds, contains('record'));
    await goTo(t, h, 'record');
    expect(find.descendant(of: chip, matching: find.text('Grabar')),
        findsOneWidget);
    expect(find.descendant(of: chip, matching: find.text('No disponible')),
        findsOneWidget);
    expect(t.getSemantics(chip).label, contains('No disponible'));
    d.log.clear();
    await send(t, [ok]);
    await t.pump();
    expect(d.log.where((l) => l.contains('record')), isEmpty,
        reason: 'no intenta grabar');
    expect(find.textContaining('Este canal no se puede grabar'), findsOneWidget);
    expect(h.c.layer, TvPlayerLayer.options);
    expect(mark, findsNothing);
    await t.pump(const Duration(seconds: 8));
    await h.close();
  });

  testWidgets('mientras se guarda la anterior la ficha dice «Guardando…» y '
      'OK no para ni empieza nada: pide esperar', (t) async {
    final d = FakeControlsDelegate.live()
      ..canRecord = true
      ..recordSaving = true
      ..push();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    await goTo(t, h, 'record');
    expect(find.descendant(of: chip, matching: find.text('Guardando…')),
        findsOneWidget);
    d.log.clear();
    await send(t, [ok]);
    await t.pump();
    expect(d.log.where((l) => l == 'record'), isEmpty);
    expect(find.textContaining('se está guardando la grabación anterior'),
        findsOneWidget);
    // Acaba de guardar: vuelve «Empezar».
    d.recordSaving = false;
    d.push();
    await t.pump();
    expect(find.descendant(of: chip, matching: find.text('Empezar')),
        findsOneWidget);
    await t.pump(const Duration(seconds: 8));
    await h.close();
  });

  testWidgets('OK abre las fichas; DERECHA llega a «Grabar»; OK empieza y '
      'sale la marca REC con su duración; OK otra vez para', (t) async {
    final d = FakeControlsDelegate.live()
      ..canRecord = true
      ..push();
    d.recordingClock = () => t.binding.clock.now();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(h.c.optionIds, contains('record'));
    expect(chip, findsOneWidget);
    // Está en las fichas, no escondida en «Más», y antes que ella.
    expect(h.c.optionIds.indexOf('record'),
        lessThan(h.c.optionIds.indexOf('more')));
    await goTo(t, h, 'record');
    expect(find.descendant(of: chip, matching: find.text('Grabar')),
        findsOneWidget);
    expect(find.descendant(of: chip, matching: find.text('Empezar')),
        findsOneWidget);
    expect(mark, findsNothing);

    await send(t, [ok]);
    expect(d.log.where((l) => l == 'record'), hasLength(1));
    expect(h.c.layer, TvPlayerLayer.options, reason: 'las fichas siguen');
    expect(h.c.focusId, 'record', reason: 'y el foco no se mueve');
    expect(find.descendant(of: chip, matching: find.text('Parar')),
        findsOneWidget);
    expect(mark, findsOneWidget);
    expect(find.descendant(of: mark, matching: find.text('REC 00:00')),
        findsOneWidget);
    // Quien no ve la pantalla oye palabras, no «REC 00:00».
    final spoken = find.ancestor(of: mark, matching: find.byType(Semantics)).first;
    String said() => t.getSemantics(spoken).label;
    // (El lector junta lo que hay en pantalla; la marca es una de sus líneas.)
    expect(said().split('\n'), contains('Grabando'));
    expect(said(), isNot(contains('REC')));
    // La duración corre.
    await t.pump(const Duration(seconds: 65));
    expect(find.descendant(of: mark, matching: find.text('REC 01:05')),
        findsOneWidget);
    expect(said().split('\n'), contains('Grabando, 1 minuto'));
    await t.pump(const Duration(seconds: 120));
    expect(said().split('\n'), contains('Grabando, 3 minutos'));
    expect(said(), isNot(contains('REC')));

    // Las fichas se fueron solas; la marca sigue. OK las vuelve a abrir.
    if (h.c.layer != TvPlayerLayer.options) await send(t, [ok]);
    await goTo(t, h, 'record');
    await send(t, [ok]);
    expect(d.log.where((l) => l == 'record'), hasLength(2));
    expect(mark, findsNothing);
    expect(find.descendant(of: chip, matching: find.text('Empezar')),
        findsOneWidget);
    await h.close();
  });

  testWidgets('ATRÁS cierra las fichas y NO para la grabación; la marca REC '
      'se queda con la pantalla limpia', (t) async {
    final d = FakeControlsDelegate.live()
      ..canRecord = true
      ..push();
    d.recordingClock = () => t.binding.clock.now();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    await goTo(t, h, 'record');
    await send(t, [ok]);
    expect(mark, findsOneWidget);
    await send(t, [back]);
    expect(h.c.layer, isNot(TvPlayerLayer.options));
    expect(d.log.where((l) => l == 'record'), hasLength(1));
    expect(d.recordingSince, isNotNull);
    expect(mark, findsOneWidget);
    await t.pump(const Duration(seconds: 12));
    expect(mark, findsOneWidget, reason: 'sin controles, sigue a la vista');
    await h.close();
  });

  testWidgets('la grabación se para sola (aviso del reproductor): la ficha '
      'vuelve a «Empezar» y la marca se va', (t) async {
    final d = FakeControlsDelegate.live()
      ..canRecord = true
      ..push();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    await goTo(t, h, 'record');
    await send(t, [ok]);
    expect(mark, findsOneWidget);
    d
      ..recordingSince = null
      ..push();
    await t.pump();
    expect(mark, findsNothing);
    expect(find.descendant(of: chip, matching: find.text('Empezar')),
        findsOneWidget);
    // El canal deja de ir por el relevo: la ficha desaparece y el foco cae en
    // otra que exista.
    d
      ..canRecord = false
      ..push();
    await t.pump();
    expect(chip, findsNothing);
    expect(h.c.optionIds, contains(h.c.focusId));
    await h.close();
  });

  testWidgets('compuerta apagada: la fila de fichas es la de siempre (sin '
      'desplazamiento, fichas flexibles del ancho de siempre)', (t) async {
    RecordingGate.debugOverride = false;
    addTearDown(() => RecordingGate.debugOverride = null);
    final d = FakeControlsDelegate.live()..push();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(find.byKey(const ValueKey('f:player:opts:scroll')), findsNothing);
    expect(chip, findsNothing);
    final pause = find.byKey(const ValueKey('f:player:opt:audio'));
    expect(pause, findsOneWidget);
    expect(find.ancestor(of: pause, matching: find.byType(Flexible)),
        findsWidgets);
    expect(t.getSize(pause).width, PlayerTokens.chipWidth);
    await h.close();

    // Encendida: la fila nueva (se desplaza si no caben).
    RecordingGate.debugOverride = true;
    final h2 = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(find.byKey(const ValueKey('f:player:opts:scroll')), findsOneWidget);
    await h2.close();
  });
}
