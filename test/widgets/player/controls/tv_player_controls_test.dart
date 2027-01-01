// Comportamiento de los controles de TV a lo largo del tiempo: caducidad,
// ATRÁS por capas, foco inicial, salto acumulado, pistas y avisos.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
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

    run('las opciones dan 8 s para leerlas desde que se abren',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [down]);
      await t.pump(s(7.8));
      expect(h.c.layer, TvPlayerLayer.options);
      await t.pump(s(0.3));
      expect(h.c.layer, TvPlayerLayer.none);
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

    run('mantenido 0,45 s sale del reproductor', FakeControlsDelegate.new,
        (t, h, d) async {
      await send(t, [down, ok]);
      await t.sendKeyDownEvent(back, physicalKey: PhysicalKeyboardKey.escape);
      await t.pump(s(0.4));
      expect(d.log, isNot(contains('exit')));
      await t.pump(s(0.1));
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

    run('«Automático» solo dice qué pista suena cuando está puesto',
        FakeControlsDelegate.new, (t, h, d) async {
      String detail() => h.c.panel!.rows.first.detail;
      h.c.openPanel(TvPanelKind.audio);
      expect(detail(), 'Español');
      d.selectAudio('2');
      expect(detail(), '');
    });

    run('la cabecera dice los fotogramas por segundo',
        () => FakeControlsDelegate()
          ..videoFps = 25
          ..push(), (t, h, d) async {
      await send(t, [up]);
      expect(find.text('25 FPS'), findsOneWidget);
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

  group('subtítulos en línea', () {
    FakeControlsDelegate withSearch() => FakeControlsDelegate()
      ..onlineSubtitles = FakeOnlineSubtitles(const [
        OnlineSubtitle(fileId: 7, language: 'es', release: 'WEB-DL', saved: true),
        OnlineSubtitle(fileId: 8, language: 'en', aiTranslated: true),
      ]);

    run('sin clave no aparece', FakeControlsDelegate.new, (t, h, d) async {
      h.c.openPanel(TvPanelKind.subtitles);
      expect(h.c.panel!.rows.where((r) => r.id == 'subs_online'), isEmpty);
    });

    run('buscar y aplicar en ocho pulsaciones o menos',
        () => withSearch()
          ..subs = const [PlayerTrack(id: 'auto'), PlayerTrack(id: 'no')]
          ..push(), (t, h, d) async {
      // ABAJO, DERECHA, OK · ABAJO, OK · (buscando) · OK
      const keys = [down, right, ok, down, ok];
      await send(t, keys);
      expect(h.c.panelKind, TvPanelKind.onlineSubs);
      expect(find.text('Buscando…'), findsOneWidget);
      await t.pump(s(0.4));
      expect(h.c.focusId, 'online_7');
      expect(find.text('5 descargas al día'), findsOneWidget);
      expect(find.text('Guardado · WEB-DL'), findsOneWidget);
      await send(t, [down, ok]);
      expect(find.text('Descargando…'), findsOneWidget);
      await t.pump(s(0.4));
      expect(d.log, contains('subdata'));
      expect(h.c.layer, TvPlayerLayer.none);
      expect(h.c.toast!.text, contains('Quedan 4 descargas'));
      expect(keys.length + 1, lessThanOrEqualTo(8));
      await t.pump(s(3));
    });

    run('sin resultados, sin red y sin cupo lo dice', withSearch, (t, h, d) async {
      final online = d.onlineSubtitles! as FakeOnlineSubtitles;
      online.results = const [];
      h.c.openOnlineSubtitles();
      await t.pump(s(0.4));
      expect(find.text('No hay subtítulos para este título'), findsOneWidget);
      h.c.reset();
      online.error = OnlineSubtitlesError.network;
      h.c.openOnlineSubtitles();
      await t.pump(s(0.4));
      expect(find.textContaining('No se pudo conectar'), findsOneWidget);
      h.c.reset();
      online.error = OnlineSubtitlesError.quota;
      h.c.pickOnlineSubtitle(const OnlineSubtitle(fileId: 1, language: 'es'));
      await t.pump(s(0.4));
      expect(h.c.toast!.text, 'No quedan descargas por hoy');
      expect(d.log, isNot(contains('subdata')));
    });

    run('si cambia el episodio mientras baja, no se aplica al nuevo',
        () => FakeControlsDelegate.series()
          ..onlineSubtitles = FakeOnlineSubtitles(const []), (t, h, d) async {
      h.c.pickOnlineSubtitle(const OnlineSubtitle(fileId: 1, language: 'es'));
      d.playQueueIndex(2);
      await t.pump(s(0.4));
      expect(d.log, isNot(contains('subdata')));
    });
  });

  group('siguiente episodio', () {
    const nearEnd = Duration(minutes: 49, seconds: 40);

    run('al pasar solo al siguiente no queda ninguna barra puesta',
        FakeControlsDelegate.series, (t, h, d) async {
      d.at(nearEnd);
      await t.pump();
      d.autoAdvance();
      await t.pump();
      expect(h.c.layer, TvPlayerLayer.none);
      await t.pump(s(60));
      expect(h.c.layer, TvPlayerLayer.none);
      // Y un OK pausa este episodio; no salta otro.
      d.log.clear();
      await send(t, [ok]);
      expect(d.log, ['pause']);
      expect(h.c.focusId, 'play');
    });

    run('OK dos veces en «Siguiente» salta UN episodio, aunque queden más',
        FakeControlsDelegate.series, (t, h, d) async {
      await send(t, [up, right, right]);
      expect(h.c.focusId, 'next');
      await send(t, [ok]);
      expect(h.c.focusId, 'play');
      await send(t, [ok]);
      expect(d.log.where((x) => x.startsWith('index')), ['index 2']);
    });

    run('con la barra abierta al terminar, en el siguiente se va sola',
        FakeControlsDelegate.series, (t, h, d) async {
      await send(t, [up, right, right]);
      expect(h.c.focusId, 'next');
      d.autoAdvance();
      await t.pump();
      expect(h.c.focusId, 'play');
      await t.pump(s(8.2));
      expect(h.c.layer, TvPlayerLayer.none);
    });

    run('si el motor se queda en el final sin pasar, sale la barra',
        FakeControlsDelegate.series, (t, h, d) async {
      d.finish();
      await t.pump(s(4.5));
      expect(h.c.layer, TvPlayerLayer.none);
      await t.pump(s(1));
      expect((h.c.layer, h.c.focusId), (TvPlayerLayer.transport, 'next'));
    });

    run('cancelada la tarjeta, al final la barra ofrece «Siguiente» y se va al pasar',
        FakeControlsDelegate.series, (t, h, d) async {
      d.at(nearEnd);
      await t.pump();
      await send(t, [back]);
      d.finish();
      await t.pump();
      expect(h.c.focusId, 'next');
      await send(t, [ok]);
      expect(d.log, contains('index 2'));
      await t.pump(s(8.2));
      expect(h.c.layer, TvPlayerLayer.none);
    });

    run('ATRÁS con la tarjeta y la barra: primero la barra, luego la tarjeta',
        FakeControlsDelegate.series, (t, h, d) async {
      d.at(nearEnd);
      await t.pump();
      await send(t, [up, back]);
      expect((h.c.layer, h.c.prompt),
          (TvPlayerLayer.none, TvPlayerPrompt.nextEpisode));
      await send(t, [back]);
      expect(h.c.prompt, TvPlayerPrompt.none);
      expect(h.c.wantsBack, isFalse);
    });

    run('un dígito no contesta por su cuenta a «¿Sigues ahí?»',
        FakeControlsDelegate.series, (t, h, d) async {
      for (var i = 0; i < 3; i++) {
        d.autoAdvance();
        await t.pump();
      }
      await send(t, [LogicalKeyboardKey.digit2]);
      expect(h.c.layer, TvPlayerLayer.stillThere);
      expect(h.c.isSeeking, isFalse);
    });

    run('con la app detrás del lanzador no encadena ni cierra nada',
        FakeControlsDelegate.series, (t, h, d) async {
      h.c.inBackground = true;
      expect(d.log.last, 'auto false');
      d.finish();
      await t.pump(s(10));
      expect(h.c.layer, TvPlayerLayer.none);
      h.c.inBackground = false;
      expect(d.log.last, 'auto true');
    });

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

    run('recibiendo de un teléfono no pregunta: lo hace el casting',
        () => FakeControlsDelegate.series(canExitAtEnd: false), (t, h, d) async {
      for (var i = 0; i < 4; i++) {
        d.autoAdvance();
        await t.pump();
      }
      expect(h.c.layer, TvPlayerLayer.none);
      expect(d.paused, isFalse);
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

  group('directo en pausa', () {
    run('OK vuelve al directo, con el banner puesto y sin él',
        FakeControlsDelegate.live, (t, h, d) async {
      for (final closeFirst in [false, true]) {
        await send(t, [LogicalKeyboardKey.mediaPause]);
        expect(h.c.layer, TvPlayerLayer.banner);
        expect(find.textContaining('OK para volver'), findsOneWidget);
        if (closeFirst) await send(t, [back]);
        d.log.clear();
        await send(t, [ok]);
        expect(d.log.where((x) => !x.startsWith('epg')), ['live']);
        expect(d.paused, isFalse);
        expect(h.c.layer, TvPlayerLayer.banner);
      }
    });

    run('a los 30 s ofrece «Volver al directo», y también en las opciones',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [LogicalKeyboardKey.mediaPause]);
      await t.pump(s(29));
      expect(h.c.prompt, TvPlayerPrompt.none);
      await t.pump(s(1.1));
      expect(h.c.focusId, 'back_to_live');
      expect(find.byKey(const ValueKey('f:player:back_to_live')), findsOneWidget);
      await send(t, [menu]);
      expect(h.c.focusId, 'go_live');
      expect(find.textContaining('OK para volver'), findsNothing);
      await send(t, [ok]);
      expect(d.log, contains('live'));
      expect(h.c.prompt, TvPlayerPrompt.none);
    });
  });

  group('carga y error', () {
    for (final (name, make) in [
      ('película', () => FakeControlsDelegate()),
      ('canal', () => FakeControlsDelegate.live()),
    ]) {
      run('$name con error: el «parado» del motor no abre una capa invisible',
          make, (t, h, d) async {
        await send(t, [menu]);
        d.phase = PlayerPhase.error;
        h.c.reset();
        d.paused = true;
        d.push();
        await t.pump(s(1));
        expect(h.c.layer, TvPlayerLayer.none);
        expect(h.c.wantsBack, isFalse);
        expect(h.c.handleBack(), isFalse); // una pulsación: fuera
      });
    }

    run('cargando: OK reproduce ya y ATRÁS sale aunque hubiera algo abierto',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [menu]);
      d.phase = PlayerPhase.loading;
      d.log.clear();
      await send(t, [ok]);
      expect(d.log, ['startNow']);
      expect(h.c.layer, TvPlayerLayer.none);
      expect(h.c.wantsBack, isFalse);
    });

    run('canal caído: la lista se abre, elige y ATRÁS la cierra',
        FakeControlsDelegate.live, (t, h, d) async {
      d.phase = PlayerPhase.error;
      await send(t, [left]);
      expect(h.c.focusId, 'item_5');
      await send(t, [back]);
      expect(h.c.wantsBack, isFalse);
      await send(t, [left, down, ok]);
      expect(d.log, contains('index 6'));
    });
  });

  group('en pausa', () {
    run('elegir pista no cierra el selector y no deja la imagen sola',
        FakeControlsDelegate.new, (t, h, d) async {
      await send(t, [ok, down, ok, down, ok]);
      expect(d.audioId, '1');
      await t.pump(s(60));
      expect(h.c.layer, TvPlayerLayer.panel);
    });

    run('sin ninguna capa queda una marca de pausa', FakeControlsDelegate.new,
        (t, h, d) async {
      const mark = ValueKey('player_paused_mark');
      await send(t, [ok]);
      expect(find.byKey(mark), findsNothing);
      await send(t, [back]);
      expect(find.byKey(mark), findsOneWidget);
      await send(t, [ok]);
      expect(find.byKey(mark), findsNothing);
    });
  });

  group('Más', () {
    run('«Ir a…» y «¿El vídeo se ve mal?» solo salen si alguien los conecta',
        FakeControlsDelegate.new, (t, h, d) async {
      List<String> ids() => [for (final r in h.c.panel!.rows) r.id];
      h.c.openPanel(TvPanelKind.more);
      expect(ids(), isNot(contains('more_goto')));
      expect(ids(), isNot(contains('more_video_mode')));
      h.c.reset();
      d
        ..canGoTo = true
        ..canTryVideoMode = true;
      h.c.openPanel(TvPanelKind.more);
      expect(ids(), containsAll(['more_goto', 'more_video_mode']));
      h.c.activate('more_goto');
      await t.pump(s(0.2));
      expect(h.c.focusId, 'goto_live');
      await send(t, [down, ok]);
      expect(d.log.last, 'goto movies');
      await t.sendKeyEvent(LogicalKeyboardKey.tv,
          physicalKey: PhysicalKeyboardKey.f1);
      expect(d.log.last, 'goto lastChannel');
      await send(t, [back]);
      h.c.activate('more_video_mode');
      await t.pump(s(0.1));
      expect(d.log.last, 'videoMode');
      expect(h.c.toast!.text, 'Probando otra forma de reproducirlo…');
      d.videoModesLeft = false;
      h.c.openPanel(TvPanelKind.more);
      h.c.activate('more_video_mode');
      await t.pump(s(0.1));
      expect(h.c.toast!.text, 'No quedan más formas que probar');
    });

    run('«Confirmar al salir»: la primera avisa y la segunda sale',
        FakeControlsDelegate.new, (t, h, d) async {
      expect(h.c.confirmExit(), isTrue);
      h.c.openPanel(TvPanelKind.more);
      h.c.activate('more_confirm_exit');
      expect(h.c.confirmExit(), isFalse);
      expect(h.c.toast, isNotNull);
      expect(h.c.confirmExit(), isTrue);
      await t.pump(s(3.1));
      expect(h.c.confirmExit(), isFalse);
      await t.pump(s(3.1));
    });
  });

  group('preferencias', () {
    run('pasos de salto propios; los botones «10» siguen siendo de 10 s',
        () => FakeControlsDelegate(
            settings: const PlayerControlsSettings(
                seekStep: Duration(seconds: 15),
                seekStepLarge: Duration(seconds: 90))), (t, h, d) async {
      await send(t, [right]);
      expect(h.c.seekOffset, const Duration(seconds: 15));
      await send(t, [back, back, LogicalKeyboardKey.mediaFastForward]);
      expect(h.c.seekOffset, const Duration(seconds: 90));
      await send(t, [back, back, up, right, ok]);
      expect(h.c.focusId, 'fwd10');
      expect(h.c.seekOffset, const Duration(seconds: 10));
      await send(t, [back]);
    });

    run('umbral de pulsación larga propio',
        () => FakeControlsDelegate(
            settings: const PlayerControlsSettings(longPressMs: 600)),
        (t, h, d) async {
      await t.sendKeyDownEvent(ok);
      await t.pump(s(0.5));
      expect(h.c.layer, TvPlayerLayer.none);
      await t.pump(s(0.15));
      expect(h.c.layer, TvPlayerLayer.options);
      await t.sendKeyUpEvent(ok);
    });
  });

  group('directo', () {
    FakeControlsDelegate numbered() => FakeControlsDelegate(
          kind: PlayerContentKind.live,
          queue: const [
            PlayerQueueEntry(index: 0, title: 'Uno', number: 101),
            PlayerQueueEntry(index: 1, title: 'Sin número'),
            PlayerQueueEntry(index: 2, title: 'Tres', number: 205),
          ],
        );

    run('el número es el del proveedor en banner, lista y dígitos', numbered,
        (t, h, d) async {
      await send(t, [ok]);
      expect(find.text('101'), findsOneWidget);
      await send(t, [back, left]);
      expect([for (final r in h.c.panel!.rows) r.detail], ['101', '2', '205']);
      await send(t, [back]);
      await send(t, [
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit0,
        LogicalKeyboardKey.digit5,
      ]);
      expect(find.text('Tres'), findsOneWidget);
      await t.pump(s(2.1));
      expect(d.log, contains('index 2'));
      h.c.goToNumber(3);
      expect(h.c.toast!.text, 'No existe el canal 3');
    });

    run('si la cola se corre mientras se elige canal, se abre el elegido',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [LogicalKeyboardKey.channelUp]);
      final chosen = h.c.bannerIndex;
      final step = chosen - 5;
      d.log.clear();
      d.slide(25);
      expect(h.c.bannerIndex, 25 + step);
      await t.pump(s(0.5));
      expect(d.log.where((l) => l.startsWith('index')), ['index ${25 + step}']);
    });

    run('en el borde de un trozo de la lista no se da la vuelta',
        FakeControlsDelegate.live, (t, h, d) async {
      var whole = false;
      PlayerLinks.zapWraps = () => whole;
      addTearDown(() => PlayerLinks.zapWraps = null);
      final last = d.snapshot.value.queueLength - 1;
      for (final (all, at) in [(false, last), (true, 0)]) {
        whole = all;
        h.c.goToChannel(last);
        await t.pump(s(1));
        // El sentido que avanza en la cola.
        final forward = h.c.bannerIndex;
        await send(t, [LogicalKeyboardKey.channelUp]);
        final up = h.c.bannerIndex;
        await t.pump(s(1));
        if (up == forward - 1) {
          h.c.goToChannel(last);
          await t.pump(s(1));
          await send(t, [LogicalKeyboardKey.channelDown]);
        }
        expect(h.c.bannerIndex, at, reason: 'entera: $all');
        await t.pump(s(1));
      }
    });

    run('un número fuera de la cola se trae antes de decir que no existe',
        FakeControlsDelegate.live, (t, h, d) async {
      final asked = <int>[];
      PlayerLinks.loadNumber = (n) async {
        asked.add(n);
        return false;
      };
      addTearDown(() => PlayerLinks.loadNumber = null);
      h.c.goToNumber(900);
      await t.pump();
      expect(asked, [900]);
      expect(h.c.toast!.text, 'No existe el canal 900');
    });

    run('el temporizador de apagado no rehace la lista cada segundo',
        () => FakeControlsDelegate.live(count: 3000), (t, h, d) async {
      await send(t, [left]);
      final before = d.listRequests;
      for (var i = 0; i < 20; i++) {
        d.sleep = Duration(seconds: 100 - i);
        d.push();
        await t.pump();
      }
      await send(t, [down, down, down]);
      expect(d.listRequests, before);
      expect(h.c.focusId, 'item_8');
      d
        ..revision = 1
        ..push();
      await t.pump();
      expect(d.listRequests, greaterThan(before));
    });

    run('cambiar de canal con la lista abierta deja el foco en su fila',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [left]);
      expect(h.c.focusId, 'item_5');
      d.playQueueIndex(6); // «Último canal» entra por delante
      await t.pump();
      expect(h.c.focusId, 'item_5');
      await send(t, [ok]);
      expect(d.log, contains('index 5'));
    });

    run('CH▲ repetido cambia de canal una vez, al destino', FakeControlsDelegate.live,
        (t, h, d) async {
      await send(t, [up, up, up]);
      expect(h.c.bannerIndex, 8);
      await t.pump(s(0.4));
      expect(d.log.where((x) => x.startsWith('index')), ['index 8']);
    });

    run('un canal oculto no se alcanza cambiando de canal',
        FakeControlsDelegate.live, (t, h, d) async {
      d.hiddenIndexes.addAll({6, 7});
      await send(t, [up]);
      await t.pump(s(0.4));
      expect(d.log, contains('index 8'));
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

  group('la guía del canal nuevo no compite con su apertura', () {
    Iterable<String> epg(FakeControlsDelegate d) =>
        d.log.where((x) => x.startsWith('epg'));
    Iterable<String> opened(FakeControlsDelegate d) =>
        d.log.where((x) => x.startsWith('index'));
    const chUp = LogicalKeyboardKey.channelUp;

    run('zapeo A→B→C rápido: ni A ni B; C, cuando su imagen lleva 3 s',
        FakeControlsDelegate.live, (t, h, d) async {
      LiveEvents.instance
        ..clear()
        ..active = true;
      addTearDown(() => LiveEvents.instance
        ..active = false
        ..clear());
      // A se llega a abrir; B y C se pasan antes de que A enseñe nada.
      await send(t, [chUp]);
      await t.pump(s(0.4));
      final a = d.snapshot.value.queueIndex;
      expect(opened(d), ['index $a']);
      await send(t, [chUp, chUp]);
      final c = h.c.bannerIndex;
      await t.pump(s(0.4));
      expect(opened(d), ['index $a', 'index $c'], reason: 'B solo se pasó');
      expect(epg(d), isEmpty, reason: 'abriendo C');
      await t.pump(s(1));
      expect(epg(d), isEmpty, reason: 'C aún sin imagen');
      expect(h.c.programmesOf(c), isNull);
      // La imagen de C echa a andar.
      final n = DateTime.now();
      d.programmes = [
        PlayerProgramme(title: 'Ahora mismo', start: n.subtract(s(600)), end: n.add(s(600))),
      ];
      d.at(s(0.2));
      await t.pump(s(0.1));
      expect(epg(d), isEmpty, reason: 'recién llegado: aún puede seguir zapeando');
      await t.pump(s(2.5));
      expect(epg(d), isEmpty);
      await t.pump(s(0.5));
      expect(epg(d), ['epg $c']);
      expect(h.c.programmesOf(c)!.single.title, 'Ahora mismo',
          reason: 'la ficha se pone al día al llegar');
      await t.pump(s(3));
      d.at(s(3));
      await t.pump(s(0.1));
      expect(epg(d), ['epg $c'], reason: 'una sola consulta');
      final line = LiveEvents.instance.lines
          .singleWhere((l) => l.contains('epg pedida'));
      expect(line, matches(RegExp(r'epg pedida ms_desde_apertura=\d+$')));
      expect(line, isNot(contains('http')));
    });

    run('sin imagen, a los 8 s', FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [chUp]);
      await t.pump(s(0.4));
      final a = d.snapshot.value.queueIndex;
      await t.pump(s(7.5));
      expect(epg(d), isEmpty);
      await t.pump(s(0.6));
      expect(epg(d), ['epg $a']);
    });

    run('quien pasa canales (imagen y al siguiente) no deja consultas',
        FakeControlsDelegate.live, (t, h, d) async {
      for (var i = 0; i < 4; i++) {
        await send(t, [chUp]);
        await t.pump(s(0.4));
        // Se ve…
        d.at(s(0.2 + i));
        await t.pump(s(0.1));
        d.at(s(0.6 + i));
        // …y a los 2,5 s, otro.
        await t.pump(s(2.5));
        expect(epg(d), isEmpty, reason: 'canal ${i + 1}');
      }
      // En el último se queda.
      final last = d.snapshot.value.queueIndex;
      await t.pump(s(0.6));
      expect(epg(d), ['epg $last']);
    });

    run('con «Preparando…» o cargando búfer todavía no hay imagen',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [chUp]);
      await t.pump(s(0.4));
      d.phase = PlayerPhase.loading;
      d.at(s(0.2));
      await t.pump(s(0.1));
      expect(epg(d), isEmpty);
      d.phase = PlayerPhase.ready;
      d.at(s(0.4));
      await t.pump(s(0.1));
      expect(epg(d), isEmpty);
      await t.pump(s(3));
      expect(epg(d), hasLength(1));
    });

    run('si el canal tarda en ser el actual (PIN), su guía no se pierde',
        FakeControlsDelegate.live, (t, h, d) async {
      d.holdSwitch = true;
      await send(t, [chUp]);
      final a = h.c.bannerIndex;
      await t.pump(s(4));
      expect(opened(d), ['index $a']);
      expect(epg(d), isEmpty, reason: 'aún no se ha abierto');
      d.release();
      await t.pump(s(0.1));
      expect(epg(d), isEmpty, reason: 'ahora se abre: tampoco compite');
      d.at(s(0.3));
      await t.pump(s(0.1));
      expect(epg(d), isEmpty);
      await t.pump(s(3));
      expect(epg(d), ['epg $a']);
    });

    run('tras el PIN y sin imagen, a los 8 s de abrirse',
        FakeControlsDelegate.live, (t, h, d) async {
      d.holdSwitch = true;
      await send(t, [chUp]);
      final a = h.c.bannerIndex;
      await t.pump(s(9));
      d.release();
      await t.pump(s(7.5));
      expect(epg(d), isEmpty);
      await t.pump(s(0.6));
      expect(epg(d), ['epg $a']);
    });

    run('volver a zapear antes de la imagen descarta la del canal que se deja',
        FakeControlsDelegate.live, (t, h, d) async {
      await send(t, [chUp]);
      await t.pump(s(6.0));
      await send(t, [chUp]);
      final b = h.c.bannerIndex;
      await t.pump(s(3.0));
      expect(epg(d), isEmpty, reason: 'los 8 s de A ya no cuentan');
      await t.pump(s(5.5));
      expect(epg(d), ['epg $b']);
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
            if (d.snapshot.value.isLive) {
              h.c.reset();
              d.pause();
              await send(t, [menu]);
              await check('opciones de un directo en pausa');
              h.c.reset();
              await t.pump(s(31));
              await check('volver al directo');
              d.goLive();
            }
            d.onlineSubtitles = FakeOnlineSubtitles(const [
              OnlineSubtitle(fileId: 1, language: 'es', release: long, aiTranslated: true),
            ]);
            h.c.openOnlineSubtitles();
            await t.pump(s(0.4));
            await check('subtítulos en línea');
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
