// Retroceso en directo con el mando: cruceta, OK y ATRÁS.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/help/remote_hints.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_key_map.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_transport.dart'
    show clockLabel;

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
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RemoteHints.instance.reset();
  });

  Future<void> send(WidgetTester t, List<LogicalKeyboardKey> ks) async {
    for (final k in ks) {
      final p = k == back ? PhysicalKeyboardKey.escape : null;
      await t.sendKeyDownEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
      await t.sendKeyUpEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  final bar = find.byKey(const ValueKey('player_live_shift_bar'));
  Finder inBar(String text) =>
      find.descendant(of: bar, matching: find.text(text));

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
    // 21:30 − 20 min guardados; viendo 21:30 − 2:45. Se mira DENTRO de la
    // barra: el rótulo lleva además el reloj de verdad de la máquina, y si la
    // suite corre a las 21:10 o a las 21:27 esa hora está dos veces en
    // pantalla.
    expect(inBar('21:10'), findsOneWidget);
    expect(find.text('21:30'), findsWidgets);
    expect(inBar('21:27'), findsOneWidget);
    expect(find.text('−02:45'), findsOneWidget);
  });

  // El minuto «malo», a propósito: la hora más antigua (o la que se ve) de la
  // barra es la misma que marca el reloj del rótulo. La barra lleva la suya
  // una sola vez; en pantalla esa hora está dos veces.
  for (final (what, ahead) in [
    ('la más antigua', const Duration(minutes: 20)),
    ('la que se ve', const Duration(seconds: 155)),
  ]) {
    testWidgets('la barra lleva su hora aunque el reloj del rótulo marque la '
        'misma ($what)', (t) async {
      // A mitad de minuto, para que no cambie mientras se mira.
      final wall = DateTime.now();
      final mid = DateTime(
          wall.year, wall.month, wall.day, wall.hour, wall.minute, 30);
      final d = FakeControlsDelegate.live()
        ..liveShift.value = LiveShift(
          window: const Duration(minutes: 30),
          available: const Duration(seconds: 1200),
          behind: const Duration(seconds: 155),
          liveAt: mid.add(ahead),
        );
      final h = await ControlsHarness.pump(t, d);
      await send(t, [left]);
      await t.pump(s(0.8));
      final same = clockLabel(t.element(bar), mid);
      expect(inBar(same), findsOneWidget, reason: 'una vez en la barra');
      // Si el minuto no ha cambiado desde `wall`, también la lleva el reloj.
      final onScreen = find.text(same).evaluate().length;
      if (DateTime.now().minute == wall.minute) {
        expect(onScreen, 2, reason: 'la de la barra y la del reloj');
      } else {
        expect(onScreen, greaterThanOrEqualTo(1));
      }
      await h.close();
    });
  }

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

  // --- Encendido de fábrica: teclas, ATRÁS y leyenda --------------------------

  LiveShift memory({int behind = 0, int available = 40}) => LiveShift(
        window: const Duration(seconds: 90),
        available: Duration(seconds: available),
        behind: Duration(seconds: behind),
        liveAt: DateTime(2027, 1, 1, 21, 30),
        inMemory: true,
      );

  testWidgets('encendido y aún sin nada guardado: IZQUIERDA y DERECHA ya son '
      'del retroceso (no abren la lista ni el último canal)', (t) async {
    final d = FakeControlsDelegate.live()..shiftEnabled = true;
    final h = await ControlsHarness.pump(t, d);
    await send(t, [left]);
    expect(h.c.layer, isNot(TvPlayerLayer.panel));
    expect(find.text('Aún no hay nada guardado'), findsOneWidget);
    await t.pump(s(4));
    await send(t, [right]);
    expect(find.text('Ya estás en directo'), findsOneWidget);
    expect(d.log.where((l) => l.startsWith('goto')), isEmpty);
    await t.pump(s(4));
    // La lista sigue en OK › Canales y en la tecla GUÍA.
    expect(h.c.optionIds, contains('channels'));
    await t.sendKeyDownEvent(LogicalKeyboardKey.guide,
        physicalKey: PhysicalKeyboardKey.f1);
    await t.pump(const Duration(milliseconds: 20));
    await t.sendKeyUpEvent(LogicalKeyboardKey.guide,
        physicalKey: PhysicalKeyboardKey.f1);
    await t.pump(const Duration(milliseconds: 20));
    expect(h.c.layer, TvPlayerLayer.panel);
    await h.close();
  });

  testWidgets('si el usuario puso OTRA cosa en IZQUIERDA desde «Mando», manda '
      'lo que eligió', (t) async {
    final before = TvPlayerController.keyResolver;
    addTearDown(() => TvPlayerController.keyResolver = before);
    TvPlayerController.keyResolver = (context, key) =>
        key == left
            ? const PlayerKeyBinding(PlayerAction.streamInfo)
            : defaultPlayerKeyResolver(context, key);
    final d = FakeControlsDelegate.live()..liveShift.value = shift();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [left]);
    expect(h.c.isShifting, isFalse);
    expect(h.c.layer, TvPlayerLayer.panel);
    await send(t, [back]);
    // DERECHA, que sigue de fábrica, es del retroceso.
    await send(t, [right]);
    expect(find.text('Ya estás en directo'), findsOneWidget);
    await t.pump(s(4));
    await h.close();
  });

  Future<void> focusChip(WidgetTester t, ControlsHarness h, String id) async {
    for (var i = 0; i < h.c.optionIds.length && h.c.focusId != id; i++) {
      await send(t, [right]);
    }
    expect(h.c.focusId, id);
  }

  testWidgets('«Último canal» pasa a las fichas de OK (junto a «Canales»): '
      'sin canal anterior lo dice y no cierra; con él, va y vuelve',
      (t) async {
    final d = FakeControlsDelegate.live()..liveShift.value = shift();
    final h = await ControlsHarness.pump(t, d);
    final ids = h.c.optionIds;
    expect(ids.indexOf('last_channel'), ids.indexOf('channels') + 1);
    final chip = find.byKey(const ValueKey('f:player:opt:last_channel'));
    await send(t, [ok]);
    // Rótulo corto y, debajo, a dónde vuelve: aún a ningún sitio.
    expect(find.descendant(of: chip, matching: find.text('Anterior')),
        findsOneWidget);
    expect(find.descendant(of: chip, matching: find.text('—')), findsOneWidget);
    await focusChip(t, h, 'last_channel');
    d.log.clear();
    await send(t, [ok]);
    await t.pump();
    expect(find.text('Aún no has visto otro canal'), findsOneWidget);
    expect(h.c.layer, TvPlayerLayer.options, reason: 'las fichas siguen');
    expect(d.log.where((l) => l.startsWith('index')), isEmpty);
    await t.pump(s(4));

    // Ya se vio otro canal: la ficha dice cuál y OK va a él, a la primera.
    final from = d.snapshot.value.queueIndex;
    final to = from == 2 ? 3 : 2;
    d.previousIndex = to;
    d.push();
    await t.pump();
    final title = d.queueEntryAt(to)!.title;
    expect(find.descendant(of: chip, matching: find.textContaining(title.substring(0, 5))),
        findsOneWidget);
    expect(h.c.focusId, 'last_channel');
    d.log.clear();
    await send(t, [ok]);
    await t.pump(s(1));
    expect(d.log, contains('index $to'));
    expect(h.c.layer, isNot(TvPlayerLayer.options));
    expect(d.snapshot.value.queueIndex, to);
    // Y de vuelta, otra vez a la primera.
    d.previousIndex = from;
    d.push();
    await t.pump(s(8));
    await send(t, [ok]);
    await focusChip(t, h, 'last_channel');
    d.log.clear();
    await send(t, [ok]);
    await t.pump(s(1));
    expect(d.log, contains('index $from'));
    // Una tecla con «último canal» puesto a mano en «Mando» sigue yendo.
    d.previousIndex = to;
    d.push();
    await t.pump(s(8));
    d.log.clear();
    h.c.run(PlayerAction.lastChannel);
    await t.pump(s(1));
    expect(d.log, contains('index $to'));
    await t.pump(s(8));
    await h.close();
  });

  for (final (lang, full) in [
    for (final full in [false, true])
      for (final lang in ['es', 'en', 'fr', 'de', 'pt', 'ru', 'tr', 'ar', 'hi', 'zh'])
        (lang, full),
  ]) {
    // [full]: además se puede grabar y se va por detrás del directo (la fila
    // más larga que puede salir: diez fichas).
    testWidgets('las ${full ? 'diez' : 'ocho'} fichas del directo caben sin '
        'cortar su rótulo ($lang, 960 dp)', (t) async {
      final d = FakeControlsDelegate.live()
        ..liveShift.value = full ? shift(behind: 90) : shift();
      if (full) {
        d.canRecord = true;
        d.push();
      }
      final h = await ControlsHarness.pump(t, d, locale: Locale(lang));
      await send(t, [ok]);
      expect(h.c.layer, TvPlayerLayer.options);
      expect(h.c.optionIds, hasLength(full ? 10 : 8),
          reason: '${h.c.optionIds}');
      expect(h.c.optionIds, contains('last_channel'));
      expect(t.takeException(), isNull);
      final cut = <String>[];
      for (final id in h.c.optionIds) {
        // Con el mando hasta ella: la que tiene el foco se ve entera.
        for (var i = 0; i < 12 && h.c.focusId != id; i++) {
          await send(t, [right]);
        }
        expect(h.c.focusId, id);
        await t.pump();
        await t.pump();
        final chip = find.byKey(ValueKey('f:player:opt:$id'));
        expect(chip, findsOneWidget);
        // Entera dentro de la pantalla.
        final r = t.getRect(chip);
        expect(r.left >= 0 && r.right <= 960, isTrue, reason: '$id en $lang: $r');
        for (final e in find
            .descendant(of: chip, matching: find.byType(RichText))
            .evaluate()) {
          final p = e.renderObject! as RenderParagraph;
          if (p.didExceedMaxLines) cut.add('$id: ${p.text.toPlainText()}');
        }
        // El rótulo puede encoger para caber, pero sigue siendo legible.
        final name = find.byKey(ValueKey('f:player:opt:$id:name'));
        final box = t.getSize(name);
        final text = t.getSize(
            find.descendant(of: name, matching: find.byType(RichText)));
        // (getSize del hijo es su tamaño sin escalar.)
        if (text.width > 0 && box.width / text.width < 0.75) {
          cut.add('$id: encoge a ${(box.width / text.width).toStringAsFixed(2)}');
        }
      }
      expect(cut, isEmpty, reason: 'rótulos cortados en $lang');
      await h.close();
    });
  }

  run('apagado: no hay ficha «Último canal» (DERECHA lo sigue haciendo)', null,
      (t, h, d) async {
    expect(h.c.optionIds, isNot(contains('last_channel')));
  });

  run('ATRÁS por detrás del directo: la primera vuelve al directo (con su '
      'banner) y solo la siguiente sale', shift(behind: 155), (t, h, d) async {
    expect(h.c.layer, TvPlayerLayer.none);
    expect(h.c.handleBack(), isTrue, reason: 'no sale del canal');
    await t.pump();
    expect(d.log, contains('live'));
    expect(h.c.layer, TvPlayerLayer.banner);
    expect(find.text('EN VIVO'), findsWidgets);
    // Primero cierra el banner, como siempre; después sale.
    expect(h.c.handleBack(), isTrue);
    expect(h.c.layer, TvPlayerLayer.none);
    expect(h.c.handleBack(), isFalse, reason: 'ahora sí: sale');
    expect(d.log.where((l) => l == 'live').length, 1);
  });

  run('ATRÁS con el mando por detrás del directo no sale del canal',
      shift(behind: 40), (t, h, d) async {
    await send(t, [back]);
    expect(d.log, contains('live'));
    expect(d.log, isNot(contains('exit')));
  });

  run('ATRÁS en directo sale como siempre', shift(), (t, h, d) async {
    expect(h.c.handleBack(), isFalse);
    expect(d.log, isNot(contains('live')));
  });

  run('ATRÁS en pausa por detrás del directo: vuelve al directo y sigue',
      shift(), (t, h, d) async {
    await send(t, [ok, ok, back]); // pausa y cierra las fichas
    expect(d.paused, isTrue);
    d.liveShift.value = shift(behind: 50);
    await t.pump();
    expect(h.c.handleBack(), isTrue);
    expect(d.log, contains('live'));
    expect(d.paused, isFalse);
  });

  run('las tres primeras veces el banner dice dónde quedó la lista y qué '
      'hace ATRÁS; después no', shift(), (t, h, d) async {
    const hint = ValueKey('player_shift_first_hint');
    for (var i = 0; i < 3; i++) {
      await send(t, [left]); // enseña el banner
      await t.pump();
      await t.pump();
      expect(find.byKey(hint), findsOneWidget, reason: 'vez ${i + 1}');
      expect(find.textContaining('la lista de canales y el último canal'), findsOneWidget);
      await t.pump(s(8)); // el banner se va solo
      expect(find.byKey(hint), findsNothing);
    }
    await send(t, [left]);
    await t.pump();
    await t.pump();
    expect(find.byKey(hint), findsNothing);
    await t.pump(s(8));
  });

  run('sin sitio (en memoria): se retrocede lo último, pero la pausa es la de '
      'siempre', memory(), (t, h, d) async {
    // Sin ficha de «Pausa»: lo guardado no aguanta un canal parado.
    expect(h.c.optionIds, isNot(contains('pause')));
    expect(h.c.optionIds, isNot(contains('go_live')));
    await send(t, [left, left]);
    expect(h.c.shiftBehind, const Duration(seconds: 20));
    await t.pump(s(0.8));
    expect(d.log.last, 'shiftTo:20');
    // No pasa de lo que hay.
    await send(t, [left, left, left]);
    expect(h.c.shiftBehind, const Duration(seconds: 40));
    await t.pump(s(0.8));
    // Por detrás: «Volver al directo» y ATRÁS vuelve.
    await t.pump(s(8)); // el banner se va solo
    expect(h.c.layer, TvPlayerLayer.none);
    expect(h.c.optionIds.first, 'go_live');
    expect(find.byKey(const ValueKey('player_shift_mark')), findsOneWidget);
    expect(h.c.handleBack(), isTrue);
    expect(d.log, contains('live'));
  });

  run('sin sitio (en memoria), en pausa: OK vuelve al directo, como sin '
      'retroceso', memory(), (t, h, d) async {
    d.pause();
    await t.pump();
    expect(h.c.optionIds.first, 'go_live');
    d.log.clear();
    await send(t, [ok]);
    expect(d.log, contains('live'));
    expect(d.log, isNot(contains('play')));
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
