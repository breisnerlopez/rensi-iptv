// Comportamiento de los controles de TV a lo largo del tiempo: caducidad,
// ATRÁS por capas, foco inicial, salto acumulado, pistas y avisos.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';

import '../../../integration/harness.dart' show loadFonts;
import 'fake_controls_delegate.dart';

const ok = LogicalKeyboardKey.select;
const up = LogicalKeyboardKey.arrowUp;
const down = LogicalKeyboardKey.arrowDown;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const back = LogicalKeyboardKey.goBack;
const menu = LogicalKeyboardKey.contextMenu;

Duration s(num v) => Duration(milliseconds: (v * 1000).round());

void main() {
  setUpAll(loadFonts); // medidas reales: sin las fuentes todo «cabe» distinto

  Future<void> send(WidgetTester t, List<LogicalKeyboardKey> ks) async {
    for (final k in ks) {
      final p = k == back ? PhysicalKeyboardKey.escape : null;
      await t.sendKeyDownEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
      await t.sendKeyUpEvent(k, physicalKey: p);
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  void run(String name, FakeControlsDelegate Function() make,
      Future<void> Function(WidgetTester t, ControlsHarness h, FakeControlsDelegate d) body,
      {bool pauseInfo = false}) {
    testWidgets(name, (t) async {
      final d = make();
      final h = await ControlsHarness.pump(t, d, pauseInfo: pauseInfo);
      await body(t, h, d);
      await h.close();
    });
  }

  group('caducidad', () {
    run('el transporte se va a los 4 s sin tocar nada', FakeControlsDelegate.new,
        (t, h, d) async {
      await send(t, [up]);
      await t.pump(s(3.8));
      expect(h.c.layer, TvPlayerLayer.transport);
      await t.pump(s(0.3));
      expect(h.c.layer, TvPlayerLayer.none);
      await t.pump();
      expect(find.byKey(const ValueKey('player_layer_transport')), findsNothing);
    });

    run('navegando aguanta 8 s desde la última tecla', FakeControlsDelegate.new,
        (t, h, d) async {
      await send(t, [up, right]);
      await t.pump(s(7.8));
      expect(h.c.layer, TvPlayerLayer.transport);
      await t.pump(s(0.3));
      expect(h.c.layer, TvPlayerLayer.none);
    });

    run('en pausa no caduca', FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [ok]);
      expect(d.paused, isTrue);
      await t.pump(s(120));
      expect(h.c.layer, TvPlayerLayer.transport);
    });

    run('un selector no caduca hasta elegir; después, a los 4 s',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [down, ok]);
      await t.pump(s(60));
      expect(h.c.layer, TvPlayerLayer.panel);
      await send(t, [down, ok]);
      expect(d.audioId, '1');
      await t.pump(s(3.5));
      expect(h.c.layer, TvPlayerLayer.panel);
      await t.pump(s(0.7));
      expect(h.c.layer, TvPlayerLayer.none);
    });

    run('con «No ocultar» no caduca',
        () => FakeControlsDelegate(
            settings: const PlayerControlsSettings(
                menuDuration: PlayerMenuDuration.never)),
        (t, h, d) async {
      await send(t, [up]);
      await t.pump(s(300));
      expect(h.c.layer, TvPlayerLayer.transport);
    });

    run('con un servicio de accesibilidad no caduca', FakeControlsDelegate.new,
        (t, h, d) async {
      h.c.accessible = true;
      await send(t, [up]);
      await t.pump(s(300));
      expect(h.c.layer, TvPlayerLayer.transport);
    });

    run('pausa larga: sinopsis a los 8 s, atenuado a los 5 min; OK reanuda',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [ok]);
      await t.pump(s(8.1));
      expect(find.text('SINOPSIS'), findsOneWidget);
      await t.pump(const Duration(minutes: 5));
      expect(h.c.layer, TvPlayerLayer.dimmed);
      d.log.clear();
      await send(t, [ok]);
      expect(d.log, ['play']);
      expect(h.c.layer, TvPlayerLayer.transport);
    }, pauseInfo: true);
  });

  group('ATRÁS cierra una cosa cada vez', () {
    run('Más → Temporizador → Más → opciones → vídeo → salida',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [down, right, right, right, right, ok]);
      expect(h.c.panelKind, TvPanelKind.more);
      await send(t, [down, ok]);
      expect(h.c.panelKind, TvPanelKind.sleep);
      await send(t, [back]);
      expect(h.c.panelKind, TvPanelKind.more);
      expect(h.c.focusId, 'more_sleep');
      await send(t, [back]);
      expect((h.c.layer, h.c.focusId), (TvPlayerLayer.options, 'more'));
      expect(h.c.wantsBack, isTrue);
      await send(t, [back]);
      expect(h.c.layer, TvPlayerLayer.none);
      expect(h.c.wantsBack, isFalse);
      expect(h.c.handleBack(), isFalse); // ya manda la salida del reproductor
    });

    run('a mitad de un salto lo cancela y no salta', FakeControlsDelegate.new,
        (t, h, d) async {
      await send(t, [right, right, back]);
      await t.pump(s(2));
      expect(d.log.where((x) => x.startsWith('seek')), isEmpty);
      expect(h.c.displayPosition, const Duration(minutes: 10));
    });

    run('mantenido 0,8 s sale del reproductor', FakeControlsDelegate.new,
        (t, h, d) async {
      await send(t, [down, ok]);
      await t.sendKeyDownEvent(back, physicalKey: PhysicalKeyboardKey.escape);
      await t.pump(s(0.9));
      expect(d.log, contains('exit'));
      await t.sendKeyUpEvent(back, physicalKey: PhysicalKeyboardKey.escape);
    });

    run('el «atrás» de ruta de la misma pulsación se descarta una sola vez',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [down, back]);
      expect(h.c.consumeTrailingPop(), isTrue);
      expect(h.c.consumeTrailingPop(), isFalse);
    });

    run('dos ATRÁS seguidos: el segundo no se confunde con el eco del primero',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [down, back, back]);
      expect(h.c.consumeTrailingPop(), isFalse);
    });
  });

  group('foco inicial de cada selector: lo que está puesto', () {
    FakeControlsDelegate tuned() => FakeControlsDelegate.series()
      ..audioId = '2'
      ..subsId = '4'
      ..speed = 1.5
      ..fit = PlayerFit.cover
      ..push();
    final expected = {
      TvPanelKind.audio: 'audio_2',
      TvPanelKind.subtitles: 'subs_4',
      TvPanelKind.speed: 'speed_1.5',
      TvPanelKind.fit: 'fit_cover',
      TvPanelKind.episodes: 'item_1',
      TvPanelKind.more: 'more_info',
      TvPanelKind.sleep: 'sleep_off',
    };
    for (final MapEntry(key: kind, value: id) in expected.entries) {
      run(kind.name, tuned, (t, h, d) async {
        h.c.openPanel(kind);
        await t.pump(s(0.3));
        expect(h.c.focusId, id);
        expect(find.byKey(ValueKey('f:player:$id')), findsOneWidget);
      });
    }

    run('canales: el actual, a la vista aunque esté lejos',
        () => FakeControlsDelegate.live(count: 900, index: 640), (t, h, d) async {
      await send(t, [left]);
      await t.pump(s(0.3));
      final row = t.getRect(find.byKey(const ValueKey('f:player:item_640')));
      expect(row.top, greaterThan(24));
      expect(row.bottom, lessThan(516));
    });
  });

  group('salto', () {
    run('acumula y salta una vez, 700 ms después de la última',
        FakeControlsDelegate.new, (t, h, d) async {
      d.log.clear();
      await send(t, [right, right, right]);
      expect(find.byKey(const ValueKey('player_seek_bubble')), findsOneWidget);
      expect(h.c.displayPosition, const Duration(minutes: 10, seconds: 30));
      expect(d.log, isEmpty);
      await t.pump(s(0.75));
      expect(d.log, ['seek 630']);
      await t.pump(s(4.1));
      expect(h.c.layer, TvPlayerLayer.none);
    });

    run('en la línea de tiempo espera más y OK confirma', FakeControlsDelegate.new,
        (t, h, d) async {
      d.log.clear();
      await send(t, [up, up, left]);
      await t.pump(s(1.5));
      expect(d.log, isEmpty);
      await send(t, [ok]);
      expect(d.log, ['seek 590']);
    });

    run('mantener DERECHA acelera', FakeControlsDelegate.new, (t, h, d) async {
      d.log.clear();
      await t.sendKeyDownEvent(right);
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 50));
        await t.sendKeyRepeatEvent(right);
      }
      await t.sendKeyUpEvent(right);
      expect(h.c.seekOffset, greaterThan(const Duration(minutes: 5)));
      await t.pump(s(0.8));
      expect(d.log.length, 1);
    });

    run('un dígito enseña el porcentaje y solo salta con OK',
        FakeControlsDelegate.new, (t, h, d) async {
      d.log.clear();
      await send(t, [LogicalKeyboardKey.digit5]);
      expect(h.c.displayPosition, const Duration(minutes: 50));
      await t.pump(s(3.2));
      expect(d.log, isEmpty);
      await send(t, [LogicalKeyboardKey.digit5, ok]);
      expect(d.log, ['seek 3000']);
    });
  });

  group('pistas', () {
    run('elegir subtítulos los marca y la ficha lo dice', FakeControlsDelegate.new,
        (t, h, d) async {
      await send(t, [down, right, ok, down, ok]);
      expect(d.subsId, '3');
      await send(t, [back]);
      await t.pump(s(0.2));
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('f:player:opt:subs')),
              matching: find.text('Español')),
          findsOneWidget);
    });

    run('retardo y tamaño se ajustan con IZQUIERDA y DERECHA',
        FakeControlsDelegate.new, (t, h, d) async {
      h.c.openPanel(TvPanelKind.subtitles);
      await send(t, [up, right, right, left]);
      expect(d.subtitleDelay, const Duration(milliseconds: 50));
      final before = d.subtitleSize;
      await send(t, [up, right]);
      expect(d.subtitleSize, greaterThan(before));
    });

    run('sin pistas el selector lo dice y no se queda sin foco',
        () => FakeControlsDelegate(withTracks: false), (t, h, d) async {
      h.c.openPanel(TvPanelKind.subtitles);
      await t.pump(s(0.2));
      expect(h.c.focusId, isNotNull);
    });
  });

  group('siguiente episodio', () {
    const nearEnd = Duration(minutes: 49, seconds: 40);

    run('sale a 30 s del final y OK pasa ya', FakeControlsDelegate.series,
        (t, h, d) async {
      expect(d.log, ['auto true']);
      d.at(nearEnd);
      await t.pump(s(0.2));
      expect(find.byKey(const ValueKey('player_next_card')), findsOneWidget);
      expect(h.c.focusId, 'now');
      await send(t, [ok]);
      expect(d.log, contains('index 2'));
      expect(h.c.prompt, TvPlayerPrompt.none);
    });

    run('ATRÁS la descarta y el siguiente ya no arranca solo',
        FakeControlsDelegate.series, (t, h, d) async {
      d.at(nearEnd);
      await t.pump();
      await send(t, [back]);
      expect(d.log.last, 'auto false');
      d.at(nearEnd + s(2));
      await t.pump();
      expect(h.c.prompt, TvPlayerPrompt.none);
    });

    run('no sale en el último episodio ni en películas',
        () => FakeControlsDelegate.series(index: 5), (t, h, d) async {
      d.at(nearEnd);
      await t.pump();
      expect(h.c.prompt, TvPlayerPrompt.none);
    });

    run('tras tres episodios sin tocar nada pregunta «¿Sigues ahí?»',
        FakeControlsDelegate.series, (t, h, d) async {
      for (var i = 0; i < 3; i++) {
        d.autoAdvance();
        await t.pump();
      }
      expect(h.c.layer, TvPlayerLayer.stillThere);
      expect(d.paused, isTrue);
      await send(t, [ok]);
      expect(d.paused, isFalse);
      expect(h.c.layer, TvPlayerLayer.none);
    });

    run('una película no encadena con la siguiente y al acabar sale',
        FakeControlsDelegate.new, (t, h, d) async {
      expect(d.log, ['auto false']);
      d.finish();
      await t.pump(s(1.3));
      expect(d.log.last, 'exit');
    });

    run('un corte de red a mitad no cuenta como final', FakeControlsDelegate.new,
        (t, h, d) async {
      d.completed = true;
      d.push();
      await t.pump(s(5));
      expect(d.log, isNot(contains('exit')));
    });
  });

  group('directo', () {
    run('CH▲ repetido cambia de canal una vez, al destino', FakeControlsDelegate.live,
        (t, h, d) async {
      await send(t, [up, up, up]);
      expect(h.c.bannerIndex, 8);
      await t.pump(s(0.4));
      expect(d.log.where((x) => x.startsWith('index')), ['index 8']);
    });

    run('da la vuelta del último al primero',
        () => FakeControlsDelegate.live(count: 10, index: 9), (t, h, d) async {
      await send(t, [up]);
      await t.pump(s(0.4));
      expect(d.log, contains('index 0'));
    });

    run('CH▲/▼ invertidos por preferencia',
        () => FakeControlsDelegate.live(
            settings: const PlayerControlsSettings(zapInvert: true)),
        (t, h, d) async {
      await send(t, [up]);
      await t.pump(s(0.4));
      expect(d.log, contains('index 4'));
    });

    run('número de canal: enseña el nombre y sintoniza a los 2 s',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2]);
      expect(find.byKey(const ValueKey('player_number')), findsOneWidget);
      expect(find.text('Canal 12'), findsOneWidget);
      await t.pump(s(2.1));
      expect(d.log, contains('index 11'));
    });

    run('OK enseña lo que se emite ahora y después', () {
      final n = DateTime.now();
      return FakeControlsDelegate.live()
        ..programmes = [
          PlayerProgramme(title: 'Ahora mismo', start: n.subtract(s(600)), end: n.add(s(600))),
          PlayerProgramme(title: 'Luego', start: n.add(s(600)), end: n.add(s(1200))),
        ];
    }, (t, h, d) async {
      await send(t, [ok]);
      await t.pump(s(0.2));
      expect(find.text('Ahora mismo'), findsOneWidget);
      expect(find.textContaining('Luego'), findsOneWidget);
    });

    run('pasar rápido por la lista no pregunta la guía de cada canal',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [left]);
      await t.pump(s(0.6));
      d.log.clear();
      await send(t, [down, down, down, down]);
      await t.pump(s(0.6));
      expect(d.log.where((x) => x.startsWith('epg')), ['epg 9']);
    });
  });

  group('nada desborda', () {
    const long = 'Un título larguísimo que no cabe ni de lejos en la cabecera del reproductor de una tele';
    for (final lang in ['es', 'de', 'ar', 'ru', 'hi', 'fr']) {
      // Algunas cajas informan de menos dp que los 960 de referencia.
      for (final (scale, size) in const [
        (1.0, Size(960, 540)),
        (1.3, Size(960, 540)),
        (1.3, Size(800, 450)),
      ]) {
        testWidgets('$lang × $scale en ${size.width.round()} dp', (t) async {
          for (final d in [
            FakeControlsDelegate.series(),
            FakeControlsDelegate.live(count: 1200, index: 1100),
            FakeControlsDelegate(withTracks: false),
          ]) {
            d.audio = [
              ...d.audio,
              const PlayerTrack(id: '9', title: long, language: 'spa', codec: 'truehd', channels: 8),
            ];
            d.programmes = [
              PlayerProgramme(title: long, start: DateTime.now().subtract(s(60)), end: DateTime.now().add(s(600))),
              PlayerProgramme(title: long, start: DateTime.now().add(s(600)), end: DateTime.now().add(s(900))),
            ];
            d.push();
            final h = await ControlsHarness.pump(t, d,
                locale: Locale(lang), textScale: scale, size: size);
            Future<void> check(String what) async {
              await t.pump(s(0.2));
              expect(t.takeException(), isNull, reason: '$lang $scale $what');
            }

            await send(t, [ok]);
            await check('transporte');
            await send(t, [menu]);
            await check('opciones');
            for (final k in TvPanelKind.values) {
              h.c.reset();
              h.c.openPanel(k);
              await check('selector ${k.name}');
            }
            h.c.reset();
            if (d.snapshot.value.isEpisode) {
              d.at(const Duration(minutes: 49, seconds: 45));
              await check('siguiente episodio');
              for (var i = 0; i < 3; i++) {
                d.autoAdvance();
              }
              await check('¿sigues ahí?');
            }
            await h.close();
          }
        });
      }
    }
  });
}
