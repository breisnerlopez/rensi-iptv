// Teléfono 390×844: los «relojes del reproductor» en la capa táctil, sobre el
// reproductor real. Hora de fin bajo la línea de tiempo, en pausa «si sigues
// ahora…» con su único temporizador, velocidad y apagado con horas, y el aviso
// de siguiente episodio con duración y hora. Apagado = como antes.
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/widgets/player/mobile/touch_player_layer.dart';
import 'package:rensi_iptv/widgets/player/controls/pause_clock.dart';

import '../../../helpers/player/player_bench.dart';
import '../../../integration/harness.dart' show loadFonts;
import 'estados.dart';

const _ms = Duration(milliseconds: 1);
const _ends = ValueKey('touch_ends_at');
const _next = ValueKey('touch_next_clock');
const _apagado = {'alma_detalles': false};

Future<void> _muestraBarra(PlayerBench b) async {
  await b.t.tapAt(const Offset(195, 200));
  await b.avanza(_ms * 300);
  expect(b.capas(), ['barra-tactil']);
}

/// La hora de las pruebas: las 21:00 de un martes. NUNCA la del aparato: con
/// la hora real, estas pruebas fallaban de noche («a la 1:12», «mañana…»).
final _las21 = DateTime(2027, 1, 5, 21);

/// Un reloj que arranca en [desde] y corre con el tiempo de la prueba.
Clock _relojDesde(WidgetTester t, DateTime desde) {
  final cero = t.binding.clock.now();
  return Clock(() => desde.add(t.binding.clock.now().difference(cero)));
}

void _enTelefono(String n, Future<void> Function(PlayerBench b) f,
        {Map<String, Object> prefs = const {}, DateTime? reloj}) =>
    testReproductor(n, (b) async {
      PauseClock.alive = 0;
      // Como en la app: los interruptores ya están leídos al abrir el vídeo.
      await AlmaSwitches.read();
      addTearDown(() => AlmaSwitches.debugSet(AlmaSwitches.off));
      // El reloj de la fachada (`clock.now`), fijado: el texto es exacto.
      await withClock(_relojDesde(b.t, reloj ?? _las21), () => f(b));
    }, tv: false, prefs: prefs);

/// Las horas de la hoja de apagado, de arriba abajo.
List<String> _horasDeApagado(PlayerBench b) => [
      for (final t in b.t.widgetList<Text>(find.byType(Text)))
        if (t.data case final s? when s.startsWith(RegExp('Se apaga|Turns off')))
          s,
    ];

String _texto(PlayerBench b, Key k) => b.t.widget<Text>(find.byKey(k)).data!;

/// Episodios con (o sin) duración conocida en el catálogo.
List<ContentItem> _episodios({Duration? cada}) => [
      for (var i = 1; i <= 3; i++)
        ContentItem('http://panel.invalid/ep$i.mkv', 'Episodio $i', '',
            ContentType.series,
            duration: cada),
    ];

Future<void> _casiAcabado(PlayerBench b, List<ContentItem> e) async {
  await b.reproduce(e[0], cola: e);
  b.motor.emitePosicion(const Duration(minutes: 59, seconds: 30));
  await b.asienta();
  expect(b.capas(), ['aviso-siguiente']);
}

void main() {
  setUpAll(PlayerBench.prepara);
  setUpAll(loadFonts); // medidas reales: sin las fuentes todo «cabe» distinto

  group('hora de fin', () {
    _enTelefono('reproduciendo: «Termina a las…» bajo la línea de tiempo',
        (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      expect(_texto(b, _ends), 'Termina a las 21:50');
      expect(PauseClock.alive, 0, reason: 'sin pausa no hay temporizador');
    });

    _enTelefono('en pausa: «si sigues ahora…», un temporizador, y al seguir, ninguno',
        (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(_texto(b, _ends), 'Si sigues ahora, acabas a las 21:50');
      expect(find.byType(PauseClock), findsOneWidget);
      expect(PauseClock.alive, 1);
      // Dos minutos en pausa: las barras siguen y sigue habiendo UNO.
      await b.avanza(const Duration(minutes: 2, seconds: 5));
      expect(b.capas(), ['barra-tactil']);
      expect(PauseClock.alive, 1);
      b.motor.emitePlaying(true);
      await b.asienta();
      expect(find.byType(PauseClock), findsNothing);
      expect(PauseClock.alive, 0);
      expect(_texto(b, _ends), 'Termina a las 21:52',
          reason: 'dos minutos en pausa: acaba dos minutos después');
    });

    _enTelefono('en pausa, al ocultar las barras se cancela', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(PauseClock.alive, 1);
      await b.t.tapAt(const Offset(195, 200));
      await b.avanza(_ms * 400);
      expect(b.capas(), isEmpty);
      expect(PauseClock.alive, 0);
    });

    _enTelefono('salir en pausa no deja nada vivo', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(PauseClock.alive, 1);
      await b.cierra();
      expect(PauseClock.alive, 0);
    });

    _enTelefono('en directo, nunca', (b) async {
      await directoReproduciendo(b);
      await _muestraBarra(b);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(find.byKey(_ends), findsNothing);
      expect(find.byType(PauseClock), findsNothing);
    });

    _enTelefono('apagado: ni frase ni temporizador', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      expect(find.byKey(_ends), findsNothing);
      b.motor.emitePlaying(false);
      await b.asienta();
      expect(find.byKey(_ends), findsNothing);
      expect(find.byType(PauseClock), findsNothing);
      expect(PauseClock.alive, 0);
    }, prefs: _apagado);
  });

  group('velocidad', () {
    _enTelefono('cada velocidad dice a qué hora acabas', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.settings));
      await b.asienta();
      expect(find.text('1.25x · acabas a las 21:40'), findsOneWidget);
      expect(find.text('Normal · acabas a las 21:50'), findsOneWidget);
      expect(find.text('1.25x'), findsNothing);
    });

    _enTelefono('apagado: las fichas de siempre', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.settings));
      await b.asienta();
      expect(find.text('1.25x'), findsOneWidget);
      expect(find.textContaining('acabas'), findsNothing);
    }, prefs: _apagado);

    _enTelefono('en directo: las fichas de siempre', (b) async {
      await directoReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.settings));
      await b.asienta();
      expect(find.textContaining('acabas'), findsNothing);
    });
  });

  group('temporizador de apagado', () {
    _enTelefono('cada opción dice a qué hora se apaga', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.bedtime_outlined));
      await b.asienta();
      expect(_horasDeApagado(b), [
        for (final h in ['21:15', '21:30', '21:45', '22:00', '22:30', '23:00'])
          'Se apaga a las $h',
      ]);
    });

    _enTelefono('apagado: sin horas', (b) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.bedtime_outlined));
      await b.asienta();
      expect(find.textContaining('Se apaga'), findsNothing);
    }, prefs: _apagado);
  });

  group('aviso «Siguiente episodio»', () {
    _enTelefono('con duración: «Siguiente: 43 min · acabarías a las…»',
        (b) async {
      await _casiAcabado(b, _episodios(cada: const Duration(minutes: 43)));
      expect(_texto(b, _next), 'Siguiente: 43 min · acabarías a las 21:43');
      // Tocarlo sigue saltando.
      await b.t.tap(find.text('Siguiente episodio'));
      await b.asienta();
      expect(b.motor.ordenes, ['jump 2/3']);
    });

    _enTelefono('sin duración del siguiente: el aviso de siempre', (b) async {
      await _casiAcabado(b, _episodios());
      expect(find.text('Siguiente episodio'), findsOneWidget);
      expect(find.byKey(_next), findsNothing);
    });

    _enTelefono('apagado: el aviso de siempre', (b) async {
      await _casiAcabado(b, _episodios(cada: const Duration(minutes: 43)));
      expect(find.text('Siguiente episodio'), findsOneWidget);
      expect(find.byKey(_next), findsNothing);
    }, prefs: _apagado);
  });

  // El texto EXACTO a cada hora, con el reloj fijo (quedan 50 min de película):
  // la una («a la»), las 13 (que en 24 h no es la una y en 12 h sí), la
  // medianoche y el cambio de día; en español (24 h) y en inglés (12 h).
  group('la hora exacta, con el reloj fijo', () {
    const es = Locale('es'), en = Locale('en');
    final casos = <(Locale, DateTime, String, String, String)>[
      // idioma, ahora, reproduciendo, en pausa, apagado a los 120 min
      (es, DateTime(2027, 1, 5, 20, 40), 'Termina a las 21:30',
          'Si sigues ahora, acabas a las 21:30', 'Se apaga a las 22:40'),
      (es, DateTime(2027, 1, 5, 0, 22), 'Termina a la 1:12',
          'Si sigues ahora, acabas a la 1:12', 'Se apaga a las 2:22'),
      (es, DateTime(2027, 1, 5, 12, 22), 'Termina a las 13:12',
          'Si sigues ahora, acabas a las 13:12', 'Se apaga a las 14:22'),
      (es, DateTime(2027, 1, 5, 23, 10), 'Termina mañana a las 0:00',
          'Si sigues ahora, acabas mañana a las 0:00', 'Se apaga a la 1:10'),
      (es, DateTime(2027, 1, 5, 23, 50), 'Termina mañana a las 0:40',
          'Si sigues ahora, acabas mañana a las 0:40', 'Se apaga a la 1:50'),
      // Fin de año: el cambio de día lo es también de mes y de año.
      (es, DateTime(2026, 12, 31, 23, 12), 'Termina mañana a las 0:02',
          'Si sigues ahora, acabas mañana a las 0:02', 'Se apaga a la 1:12'),
      (en, DateTime(2027, 1, 5, 20, 40), 'Ends at 9:30 PM',
          'If you resume now, you finish at 9:30 PM', 'Turns off at 10:40 PM'),
      (en, DateTime(2027, 1, 5, 0, 22), 'Ends at 1:12 AM',
          'If you resume now, you finish at 1:12 AM', 'Turns off at 2:22 AM'),
      (en, DateTime(2027, 1, 5, 12, 22), 'Ends at 1:12 PM',
          'If you resume now, you finish at 1:12 PM', 'Turns off at 2:22 PM'),
      (en, DateTime(2027, 1, 5, 23, 10), 'Ends tomorrow at 12:00 AM',
          'If you resume now, you finish tomorrow at 12:00 AM',
          'Turns off at 1:10 AM'),
      (en, DateTime(2027, 1, 5, 11, 10), 'Ends at 12:00 PM',
          'If you resume now, you finish at 12:00 PM', 'Turns off at 1:10 PM'),
    ];
    for (final (idioma, ahora, termina, pausa, apaga) in casos) {
      final hh = '${ahora.hour}:${ahora.minute.toString().padLeft(2, '0')}';
      _enTelefono('$idioma a las $hh: «$termina»', (b) async {
        b.idioma = idioma;
        await peliculaReproduciendo(b);
        await _muestraBarra(b);
        expect(_texto(b, _ends), termina);
        b.motor.emitePlaying(false);
        await b.asienta();
        expect(_texto(b, _ends), pausa);
        await b.t.tap(find.byIcon(Icons.bedtime_outlined));
        await b.asienta();
        expect(_horasDeApagado(b).last, apaga);
        await b.t.binding.handlePopRoute();
        await b.asienta();
      }, reloj: ahora);
    }
  });

  void conReloj(String n, DateTime desde,
          Future<void> Function(PlayerBench b, void Function(Duration) pasa,
                  DateTime Function() ahora)
              f) =>
      _enTelefono(n, (b) async {
        var ahora = desde;
        await withClock(Clock(() => ahora),
            () => f(b, (d) => ahora = ahora.add(d), () => ahora));
      });

  group('sin trabajo de más', () {
    conReloj('60 tics de posición reproduciendo: la frase se escribe una vez',
        DateTime(2027, 1, 5, 21, 0, 10), (b, pasa, ahora) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      expect(_texto(b, _ends), 'Termina a las 21:50');
      final antes = TouchPlayerLayer.endsFormats;
      for (var i = 1; i <= 60; i++) {
        pasa(const Duration(seconds: 1));
        b.motor.emitePosicion(Duration(minutes: 10, seconds: i));
        await b.t.pump();
      }
      expect(TouchPlayerLayer.endsFormats - antes, 0,
          reason: 'la hora de fin no ha cambiado: nada que escribir');
      expect(_texto(b, _ends), 'Termina a las 21:50');
      // Un salto sí la cambia, y se escribe una vez.
      b.motor.emitePosicion(const Duration(minutes: 31));
      await b.t.pump();
      expect(_texto(b, _ends), 'Termina a las 21:30');
      expect(TouchPlayerLayer.endsFormats - antes, 1);
    });

    conReloj('en pausa la hora cambia sola, al cambio de minuto',
        DateTime(2027, 1, 5, 21, 0, 40), (b, pasa, ahora) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      b.motor.emitePlaying(false);
      await b.t.pump();
      expect(_texto(b, _ends), 'Si sigues ahora, acabas a las 21:50');
      for (var i = 0; i < 19; i++) {
        pasa(const Duration(seconds: 1));
        await b.t.pump(const Duration(seconds: 1));
      }
      expect(_texto(b, _ends), 'Si sigues ahora, acabas a las 21:50',
          reason: 'a las 21:00:59 aún no ha saltado');
      pasa(const Duration(seconds: 2));
      await b.t.pump(const Duration(seconds: 2));
      await b.t.pump();
      expect(_texto(b, _ends), 'Si sigues ahora, acabas a las 21:51');
      expect(PauseClock.alive, 1);
    });

    conReloj('con la app en segundo plano se corta; al volver, recalcula',
        DateTime(2027, 1, 5, 21, 0, 0), (b, pasa, ahora) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      b.motor.emitePlaying(false);
      await b.t.pump();
      expect(PauseClock.alive, 1);
      b.t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await b.t.pump();
      expect(PauseClock.alive, 0);
      pasa(const Duration(minutes: 7));
      await b.t.pump(const Duration(minutes: 7));
      expect(PauseClock.alive, 0);
      b.t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await b.t.pump();
      expect(PauseClock.alive, 1);
      expect(_texto(b, _ends), 'Si sigues ahora, acabas a las 21:57');
    });

    conReloj('la hoja de apagado recalcula al tocarla',
        DateTime(2027, 1, 5, 21, 0, 0), (b, pasa, ahora) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.bedtime_outlined));
      await b.asienta();
      expect(find.text('Se apaga a las 21:15'), findsOneWidget);
      pasa(const Duration(minutes: 4));
      await b.t.pump(const Duration(seconds: 1));
      expect(find.text('Se apaga a las 21:15'), findsOneWidget,
          reason: 'sin tocar, sin trabajo');
      final g = await b.t.startGesture(b.t.getCenter(find.text('15 min')));
      await b.t.pump();
      expect(find.text('Se apaga a las 21:19'), findsOneWidget);
      await g.cancel();
      await b.t.binding.handlePopRoute();
      await b.asienta();
    });

    conReloj('las fichas de velocidad recalculan al tocar una',
        DateTime(2027, 1, 5, 21, 0, 0), (b, pasa, ahora) async {
      await peliculaReproduciendo(b);
      await _muestraBarra(b);
      await b.t.tap(find.byIcon(Icons.settings));
      await b.asienta();
      expect(find.text('Normal · acabas a las 21:50'), findsOneWidget);
      pasa(const Duration(minutes: 3));
      await b.t.ensureVisible(find.text('Normal · acabas a las 21:50'));
      await b.t.tap(find.text('Normal · acabas a las 21:50'));
      await b.t.pump();
      expect(find.text('Normal · acabas a las 21:53'), findsOneWidget);
    });
  });

  group('cabe: 10 idiomas, 12 h, derecha a izquierda y letra grande', () {
    // 23:50: todo acaba «mañana», la variante más larga de cada frase.
    void cabe(PlayerBench b, Finder textos, String que, {int min = 1}) {
      final vistos = b.t.renderObjectList<RenderParagraph>(find.descendant(
          of: textos, matching: find.byType(RichText)));
      expect(vistos.length, greaterThanOrEqualTo(min), reason: que);
      for (final p in vistos) {
        expect(p.didExceedMaxLines, isFalse,
            reason: '$que: «${p.text.toPlainText()}»');
      }
      expect(b.t.takeException(), isNull, reason: que);
    }

    for (final l in AppLocalizations.supportedLocales) {
      conReloj('$l', DateTime(2027, 1, 5, 23, 50), (b, pasa, ahora) async {
        b
          ..idioma = l
          ..letra = 1.3;
        final e = _episodios(cada: const Duration(minutes: 43));
        await b.reproduce(e[0], cola: e);
        await b.t.tapAt(const Offset(195, 200));
        await b.avanza(_ms * 300);
        b.motor.emitePlaying(false);
        await b.asienta();
        cabe(b, find.byKey(_ends), 'hora de fin en pausa');
        expect(_texto(b, _ends), matches(r'\d{1,2}:\d{2}'));

        await b.t.tap(find.byIcon(Icons.bedtime_outlined));
        await b.asienta();
        cabe(b, find.byType(AlmaVisible), 'hoja de apagado', min: 6);
        await b.t.binding.handlePopRoute();
        await b.asienta();

        await b.t.tap(find.byIcon(Icons.settings));
        await b.asienta();
        cabe(b, find.byType(ActionChip), 'fichas de velocidad', min: 6);
        expect(find.textContaining('1.25x'), findsOneWidget);
        await b.t.tap(find.byIcon(Icons.close));
        await b.asienta();

        b.motor.emitePlaying(true);
        b.motor.emitePosicion(const Duration(minutes: 59, seconds: 30));
        await b.asienta();
        cabe(b, find.byKey(_next), 'aviso de siguiente episodio');
      });
    }
  });
}
