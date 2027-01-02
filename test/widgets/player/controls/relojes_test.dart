// «Relojes del reproductor» en la capa de TV: hora de fin al pausar (con su
// único temporizador), velocidad y apagado con horas de reloj, y siguiente
// episodio con duración y hora. Apagado = exactamente como antes.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/widgets/player/controls/pause_clock.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';

import '../../../integration/harness.dart' show loadFonts;
import 'fake_controls_delegate.dart';

const ok = LogicalKeyboardKey.select;
const up = LogicalKeyboardKey.arrowUp;
const back = LogicalKeyboardKey.goBack;
const _min = Duration(minutes: 1);
const _ends = ValueKey('player_ends_at');
const _next = ValueKey('player_next_clock');

/// Serie con la duración de cada episodio conocida (o no).
FakeControlsDelegate _serie({Duration? cada = const Duration(minutes: 43)}) =>
    FakeControlsDelegate(
      kind: PlayerContentKind.episode,
      index: 1,
      duration: const Duration(minutes: 50),
      queue: [
        for (var i = 0; i < 4; i++)
          PlayerQueueEntry(
              index: i,
              title: 'Capítulo ${i + 1}',
              season: 1,
              episode: i + 1,
              duration: cada),
      ],
    );

void main() {
  setUpAll(loadFonts);
  setUp(() => PauseClock.alive = 0);
  tearDown(() => AlmaSwitches.debugSet(AlmaSwitches.off));

  void detalles(bool on) =>
      AlmaSwitches.debugSet(AlmaSwitches(detalles: on));

  Future<void> send(WidgetTester t, List<LogicalKeyboardKey> ks) async {
    for (final k in ks) {
      final p = k == back ? PhysicalKeyboardKey.escape : null;
      await t.sendKeyDownEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
      await t.sendKeyUpEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  String text(WidgetTester t, Key key) =>
      t.widget<Text>(find.descendant(
              of: find.byKey(key), matching: find.byType(Text))
          .first)
          .data!;

  /// La hora que el reloj de la prueba dará dentro de [d], como la pinta `es`.
  String hora(WidgetTester t, Duration d) {
    final at = t.binding.clock.now().add(d).toLocal(); // como la fachada
    return '${at.hour}:${at.minute.toString().padLeft(2, '0')}';
  }

  group('apagado: como antes', () {
    testWidgets('cabecera de siempre, sin temporizador ni horas en los menús',
        (t) async {
      detalles(false);
      final d = _serie();
      final h = await ControlsHarness.pump(t, d);
      await send(t, [ok]); // pausa y abre el transporte
      expect(d.paused, isTrue);
      expect(find.byKey(_ends), findsNothing);
      expect(find.byType(AlmaVisible), findsNothing);
      // La hora de fin que ya existía se muestra siempre.
      expect(find.textContaining('Termina a las'), findsOneWidget);
      expect(find.textContaining('Si sigues ahora'), findsNothing);
      expect(PauseClock.alive, 0);
      expect(find.byType(PauseClock), findsNothing);
      for (final kind in [TvPanelKind.speed, TvPanelKind.sleep]) {
        expect(buildTvPanel(kind, h.c).rows.every((r) => r.detail.isEmpty),
            isTrue, reason: '$kind');
      }
      d.at(const Duration(minutes: 49, seconds: 40));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('player_next_card')), findsOneWidget);
      expect(find.byKey(_next), findsNothing);
      await h.close();
    });
  });

  group('hora de fin', () {
    testWidgets('reproduciendo: la de la fachada, con la velocidad',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate(); // min 10 de 100
      final h = await ControlsHarness.pump(t, d);
      await send(t, [up]);
      expect(text(t, _ends), 'Termina a las ${hora(t, _min * 90)}');
      d.setSpeed(1.5);
      await t.pump();
      expect(text(t, _ends), 'Termina a las ${hora(t, _min * 60)}');
      expect(PauseClock.alive, 0, reason: 'sin pausa no hay temporizador');
      await h.close();
    });

    testWidgets(
        'al pausar: «si sigues ahora…», un tic por minuto, y nada al reanudar',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      expect(PauseClock.alive, 0);
      await send(t, [ok]);
      expect(d.paused, isTrue);
      expect(h.c.layer, TvPlayerLayer.transport);
      expect(find.byType(PauseClock), findsOneWidget);
      expect(PauseClock.alive, 1);
      final antes = text(t, _ends);
      expect(antes, 'Si sigues ahora, acabas a las ${hora(t, _min * 90)}');

      // Tres minutos en pausa: la hora se mueve sola, y sigue habiendo UNO.
      var avisos = 0;
      h.c.addListener(() => avisos++);
      await t.pump(_min * 3);
      await t.pump();
      expect(avisos, 3, reason: 'un repintado por minuto, no más');
      expect(PauseClock.alive, 1);
      expect(h.c.layer, TvPlayerLayer.transport);
      expect(text(t, _ends),
          'Si sigues ahora, acabas a las ${hora(t, _min * 90)}');
      expect(text(t, _ends), isNot(antes));

      // Reanudar lo cancela.
      await send(t, [ok]);
      expect(d.paused, isFalse);
      expect(find.byType(PauseClock), findsNothing);
      expect(PauseClock.alive, 0);
      expect(text(t, _ends), startsWith('Termina a las'));
      await h.close();
      expect(PauseClock.alive, 0);
    });

    testWidgets('en pausa sin controles a la vista no hay temporizador',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      await send(t, [ok]);
      expect(PauseClock.alive, 1);
      await send(t, [back]); // cierra el transporte; sigue en pausa
      expect(d.paused, isTrue);
      expect(h.c.layer, TvPlayerLayer.none);
      expect(PauseClock.alive, 0);
      await h.close();
    });

    testWidgets('salir en pausa no deja nada vivo', (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      await send(t, [ok]);
      expect(PauseClock.alive, 1);
      await h.close(); // desmonta: si quedara un temporizador, la prueba falla
      expect(PauseClock.alive, 0);
    });

    testWidgets('en directo, nunca', (t) async {
      detalles(true);
      final d = FakeControlsDelegate.live();
      final h = await ControlsHarness.pump(t, d);
      await send(t, [ok]);
      d.pause();
      await t.pump();
      expect(find.byKey(_ends), findsNothing);
      expect(find.byType(PauseClock), findsNothing);
      expect(h.c.clock, isNull);
      expect(
          buildTvPanel(TvPanelKind.sleep, h.c)
              .rows
              .every((r) => r.detail.isEmpty),
          isTrue);
      await h.close();
    });

    testWidgets('sin duración conocida no dice nada', (t) async {
      detalles(true);
      final d = FakeControlsDelegate(duration: Duration.zero);
      final h = await ControlsHarness.pump(t, d);
      await send(t, [ok]);
      expect(find.byKey(_ends), findsNothing);
      expect(find.textContaining('Termina'), findsNothing);
      expect(
          buildTvPanel(TvPanelKind.speed, h.c)
              .rows
              .every((r) => r.detail.isEmpty),
          isTrue);
      await h.close();
    });
  });

  testWidgets('el bloqueo de la app no calla las horas (no nombran nada)',
      (t) async {
    detalles(true);
    AppLock.set(true);
    addTearDown(() => AppLock.set(false));
    final d = FakeControlsDelegate();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(text(t, _ends),
        'Si sigues ahora, acabas a las ${hora(t, _min * 90)}');
    expect(PauseClock.alive, 1);
    expect(buildTvPanel(TvPanelKind.sleep, h.c).rows.last.detail, isNotEmpty);
    await h.close();
  });

  group('el tic de pausa', () {
    test('lo que falta hasta el cambio de minuto', () {
      expect(PauseClock.untilNextMinute(DateTime(2027, 1, 5, 22, 0, 0)),
          const Duration(minutes: 1));
      expect(PauseClock.untilNextMinute(DateTime(2027, 1, 5, 22, 0, 40)),
          const Duration(seconds: 20));
      expect(PauseClock.untilNextMinute(DateTime(2027, 1, 5, 23, 59, 59, 500)),
          const Duration(milliseconds: 500));
    });

    testWidgets('salta al cambiar el minuto, no 60 s después de pausar',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      // A mitad de minuto.
      final into = t.binding.clock.now().second;
      await t.pump(Duration(seconds: (60 + 40 - into) % 60));
      await send(t, [ok]);
      expect(PauseClock.alive, 1);
      var avisos = 0;
      h.c.addListener(() => avisos++);
      final falta = PauseClock.untilNextMinute(t.binding.clock.now());
      expect(falta, lessThan(const Duration(seconds: 21)));
      await t.pump(falta - const Duration(milliseconds: 50));
      expect(avisos, 0);
      await t.pump(const Duration(milliseconds: 60));
      expect(avisos, 1, reason: 'al empezar el minuto siguiente');
      expect(t.binding.clock.now().second, 0);
      await t.pump(_min);
      expect(avisos, 2);
      expect(PauseClock.alive, 1);
      await h.close();
      expect(PauseClock.alive, 0);
    });

    testWidgets('con la app detrás del lanzador se corta; al volver, sigue',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      await send(t, [ok]);
      expect(PauseClock.alive, 1);
      final antes = text(t, _ends);
      h.c.inBackground = true;
      await t.pump();
      expect(PauseClock.alive, 0);
      await t.pump(_min * 2);
      h.c.inBackground = false;
      await t.pump();
      expect(PauseClock.alive, 1);
      expect(text(t, _ends), isNot(antes), reason: 'al volver se recalcula');
      expect(text(t, _ends),
          'Si sigues ahora, acabas a las ${hora(t, _min * 90)}');
      await h.close();
    });
  });

  group('menús con horas de reloj', () {
    testWidgets(
        'reproduciendo con el menú abierto no hay temporizador: las horas se '
        'recalculan al mover el foco', (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      h.c.openPanel(TvPanelKind.sleep);
      await t.pump(const Duration(milliseconds: 300));
      String fila() =>
          h.c.panel!.rows.firstWhere((r) => r.id == 'sleep_30').detail;
      final antes = fila();
      await t.pump(_min * 3);
      expect(PauseClock.alive, 0);
      expect(h.c.layer, TvPlayerLayer.panel);
      expect(fila(), antes, reason: 'sin tocar nada no se trabaja');
      await send(t, [LogicalKeyboardKey.arrowDown]);
      expect(fila(), isNot(antes));
      expect(fila(), 'Se apaga a las ${hora(t, _min * 30)}');
      expect(find.text(fila()), findsOneWidget);
      await h.close();
    });

    testWidgets('velocidad: cada fila dice a qué hora acabas', (t) async {
      detalles(true);
      final d = FakeControlsDelegate(); // quedan 90 min
      final h = await ControlsHarness.pump(t, d);
      h.c.openPanel(TvPanelKind.speed);
      await t.pump(const Duration(milliseconds: 300));
      final rows = {
        for (final r in h.c.panel!.rows) r.id: r.detail,
      };
      expect(rows['speed_1.0'], 'Acabas a las ${hora(t, _min * 90)}');
      expect(rows['speed_1.5'], 'Acabas a las ${hora(t, _min * 60)}');
      expect(rows['speed_2.0'], 'Acabas a las ${hora(t, _min * 45)}');
      expect(find.text(rows['speed_1.5']!), findsOneWidget);
      // El foco sigue en la velocidad activa y OK la cambia como siempre.
      expect(h.c.focusId, 'speed_1.0');
      await send(t, [LogicalKeyboardKey.arrowDown, ok]);
      expect(d.log, contains('speed 1.25'));
      await h.close();
    });

    testWidgets('apagado: «se apaga a las…» y la hora del final del vídeo',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      h.c.openPanel(TvPanelKind.sleep);
      await t.pump(const Duration(milliseconds: 300));
      final rows = {for (final r in h.c.panel!.rows) r.id: r.detail};
      expect(rows['sleep_off'], '');
      expect(rows['sleep_30'], 'Se apaga a las ${hora(t, _min * 30)}');
      expect(rows['sleep_120'], 'Se apaga a las ${hora(t, _min * 120)}');
      expect(rows['sleep_end'], hora(t, _min * 90));
      expect(find.text(rows['sleep_30']!), findsOneWidget);
      await h.close();
    });

    testWidgets('en pausa con el menú abierto, las horas se refrescan',
        (t) async {
      detalles(true);
      final d = FakeControlsDelegate();
      final h = await ControlsHarness.pump(t, d);
      d.pause();
      await t.pump();
      h.c.openPanel(TvPanelKind.speed);
      await t.pump(const Duration(milliseconds: 300));
      expect(PauseClock.alive, 1);
      final antes = h.c.panel!.rows.first.detail;
      await t.pump(_min * 2);
      await t.pump();
      expect(h.c.panel!.rows.first.detail, isNot(antes));
      // Un menú sin horas no necesita temporizador.
      h.c.openPanel(TvPanelKind.audio);
      await t.pump(const Duration(milliseconds: 300));
      expect(PauseClock.alive, 0);
      await h.close();
    });
  });

  group('siguiente episodio', () {
    Future<ControlsHarness> cartel(WidgetTester t, FakeControlsDelegate d,
        {Locale locale = const Locale('es'), double textScale = 1}) async {
      final h = await ControlsHarness.pump(t, d,
          locale: locale, textScale: textScale);
      d.at(const Duration(minutes: 49, seconds: 40));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('player_next_card')), findsOneWidget);
      return h;
    }

    testWidgets('con duración: «Siguiente: 43 min · acabarías a las…»',
        (t) async {
      detalles(true);
      final h = await cartel(t, _serie());
      expect(
          t.widget<Text>(find.byKey(_next)).data,
          'Siguiente: 43 min · acabarías a las '
          '${hora(t, _min * 43 + const Duration(seconds: 20))}');
      // El foco del cartel no cambia.
      expect(h.c.focusId, 'now');
      await h.close();
    });

    testWidgets('sin duración del siguiente: el cartel de siempre', (t) async {
      detalles(true);
      final h = await cartel(t, _serie(cada: null));
      expect(find.byKey(_next), findsNothing);
      await h.close();
    });
  });

  group('cabe en los 10 idiomas, en 12 h y con letra grande', () {
    for (final l in AppLocalizations.supportedLocales) {
      testWidgets('$l', (t) async {
        detalles(true);
        // 23:50 + 90 min: también la variante «mañana», la más larga.
        final d = _serie();
        final h =
            await ControlsHarness.pump(t, d, locale: l, textScale: 1.3);
        await send(t, [ok]);
        expect(find.byKey(_ends), findsOneWidget);
        expect(t.takeException(), isNull, reason: 'cabecera en pausa');
        d.at(const Duration(minutes: 49, seconds: 40));
        await t.pump(const Duration(milliseconds: 200));
        expect(find.byKey(_next), findsOneWidget);
        expect(t.takeException(), isNull, reason: 'cartel');
        for (final kind in [TvPanelKind.speed, TvPanelKind.sleep]) {
          h.c.openPanel(kind);
          await t.pump(const Duration(milliseconds: 300));
          expect(h.c.panel!.rows.last.detail, isNotEmpty);
          expect(t.takeException(), isNull, reason: '$kind');
          await send(t, [back]);
        }
        await h.close();
      });
    }
  });

  group('la cabecera no cambia de alto al pausar', () {
    for (final l in AppLocalizations.supportedLocales) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('$l ×$scale', (t) async {
          detalles(true);
          // Quedan 24 h justas: siempre «mañana», la variante más larga.
          final d = FakeControlsDelegate(
              position: Duration.zero, duration: const Duration(hours: 24));
          final h =
              await ControlsHarness.pump(t, d, locale: l, textScale: scale);
          await send(t, [up]);
          RenderParagraph frase() => t.renderObject<RenderParagraph>(
              find.descendant(
                  of: find.byKey(_ends), matching: find.byType(RichText)));
          final alto = frase().size.height;
          expect(frase().didExceedMaxLines, isFalse);
          await send(t, [ok]);
          expect(d.paused, isTrue);
          expect(frase().didExceedMaxLines, isFalse,
              reason: frase().text.toPlainText());
          expect(frase().size.height, alto);
          expect(t.takeException(), isNull);
          await h.close();
        });
      }
    }
  });

  testWidgets('accesible: la frase de pausa se lee y la fila del menú lleva su hora',
      (t) async {
    detalles(true);
    final handle = t.ensureSemantics();
    final d = FakeControlsDelegate();
    final h = await ControlsHarness.pump(t, d);
    await send(t, [ok]);
    expect(find.bySemanticsLabel(RegExp('Si sigues ahora, acabas a las')),
        findsOneWidget);
    h.c.openPanel(TvPanelKind.speed);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    // La hora forma parte de la etiqueta de su fila: no se lee suelta.
    expect(t.getSemantics(find.text('1.5×')).label,
        matches(RegExp(r'^1\.5×\nAcabas a las? \d')));
    handle.dispose();
    await h.close();
  });
}
