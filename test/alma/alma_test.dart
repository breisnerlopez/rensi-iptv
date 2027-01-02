// La fachada de «Detalles con alma»: frases puras con reloj inyectado.
// Cada frase tiene su «cuándo NO sale».
import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_lock.dart';

String _h24(DateTime t) =>
    '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

Future<Alma> _alma(DateTime now, [String lang = 'es']) async => Alma(
      loc: await AppLocalizations.delegate.load(Locale(lang)),
      hora: _h24,
      now: () => now,
    );

const _todo = AlmaSwitches(detalles: true, sorpresas: true, juegos: true);

void main() {
  setUp(() => AlmaSwitches.debugSet(_todo));
  tearDown(() {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    AppLock.set(false);
  });

  group('hora de fin', () {
    test('hoy, con el texto que ya existía', () async {
      final a = await _alma(DateTime(2027, 1, 5, 21, 30));
      expect(a.endsAt(const Duration(hours: 2, minutes: 17)),
          'Termina a las 23:47');
    });

    test('la velocidad acorta o alarga', () async {
      final a = await _alma(DateTime(2027, 1, 5, 20, 0));
      expect(a.endsAt(const Duration(hours: 2), speed: 2),
          'Termina a las 21:00');
      expect(a.endsAt(const Duration(hours: 2), speed: 0.5),
          'Termina mañana a las 0:00');
    });

    test('NO sale con una velocidad que no es un número positivo', () async {
      final a = await _alma(DateTime(2027, 1, 5, 20, 0));
      for (final v in [0.0, -1.0, double.nan, double.infinity, 1e-300]) {
        expect(a.endsAt(const Duration(hours: 2), speed: v), isNull,
            reason: '$v');
      }
    });

    test('con cualquier dato basura devuelve null y nunca lanza', () async {
      final a = await _alma(DateTime(2027, 1, 5, 20, 0));
      const maximo = 0x7fffffffffffffff;
      final duraciones = [
        const Duration(microseconds: maximo),
        const Duration(microseconds: -maximo),
        const Duration(days: 100000000),
        const Duration(hours: 49),
        const Duration(microseconds: 1),
        Duration.zero,
        const Duration(hours: 2),
      ];
      final velocidades = [
        1.0, 0.25, 4.0, 100.0, 1e-300, 1e300, 5e-324, double.maxFinite,
        double.minPositive, 0.0, -0.0, -3.0, double.nan, double.infinity,
        double.negativeInfinity,
      ];
      for (final d in duraciones) {
        expect(a.duration(d), anyOf(isNull, isA<String>()), reason: '$d');
        expect(a.episodesLeft(3, total: d), isNotNull, reason: '$d');
        for (final v in velocidades) {
          final fin = a.end(d, speed: v);
          final frase = a.endsAt(d, speed: v);
          expect(frase == null, fin == null, reason: '$d × $v');
          if (fin != null) {
            // Lo que sale es de hoy o de mañana, y posterior a ahora.
            expect(fin.at.isAfter(a.now()), isTrue, reason: '$d × $v');
            expect(fin.at.difference(a.now()),
                lessThanOrEqualTo(const Duration(hours: 48)));
          }
        }
      }
      // Los extremos concretos que lanzaban.
      expect(a.endsAt(const Duration(microseconds: maximo)), isNull);
      expect(a.endsAt(const Duration(hours: 2), speed: 1e-300), isNull);
    });

    test('es «a la 1:05», no «a las 1:05»', () async {
      final a = await _alma(DateTime(2027, 1, 5, 0, 5));
      expect(a.endsAt(const Duration(hours: 1)), 'Termina a la 1:05');
      expect(a.endsAt(const Duration(hours: 10)), 'Termina a las 10:05');
      expect(a.endsAt(const Duration(hours: 11)), 'Termina a las 11:05');
      final noche = await _alma(DateTime(2027, 1, 5, 23, 30));
      expect(noche.endsAt(const Duration(hours: 2)),
          'Termina mañana a la 1:30');
      final pt = await _alma(DateTime(2027, 1, 5, 0, 5), 'pt');
      expect(pt.endsAt(const Duration(hours: 1)), 'Termina à 1:05');
      expect(pt.endsAt(const Duration(hours: 2)), 'Termina às 2:05');
      expect(Alma.hourForm('1:05'), 'one');
      expect(Alma.hourForm('01:05'), 'one');
      expect(Alma.hourForm('1:05 PM'), 'one');
      expect(Alma.hourForm('13:05'), 'other');
      expect(Alma.hourForm('10:05'), 'other');
      expect(Alma.hourForm('11:05 PM'), 'other');
      expect(Alma.hourForm('21:01'), 'other');
    });

    test('un reloj en UTC se convierte a hora local', () async {
      final local = DateTime(2027, 1, 5, 21, 30);
      final a = await _alma(local.toUtc());
      expect(a.now().isUtc, isFalse);
      expect(a.endsAt(const Duration(hours: 2, minutes: 17)),
          'Termina a las 23:47');
      final b = await _alma(DateTime(2027, 1, 8, 20).toUtc());
      expect(b.leftOff(DateTime(2027, 1, 5, 22, 15)),
          'Lo dejaste el martes por la noche');
    });

    test('cambio de día: «mañana a las…»', () async {
      final a = await _alma(DateTime(2027, 1, 5, 23, 30));
      final e = a.end(const Duration(minutes: 42))!;
      expect(e.tomorrow, isTrue);
      expect(e.at, DateTime(2027, 1, 6, 0, 12));
      expect(a.endsAt(const Duration(minutes: 42)),
          'Termina mañana a las 0:12');
      // También en fin de mes y de año.
      final fin = await _alma(DateTime(2026, 12, 31, 23, 50));
      expect(fin.end(const Duration(minutes: 20))!.tomorrow, isTrue);
    });

    test('NO sale sin duración ni con un final inverosímil', () async {
      final a = await _alma(DateTime(2027, 1, 5, 21, 30));
      expect(a.endsAt(Duration.zero), isNull);
      expect(a.endsAt(const Duration(seconds: -5)), isNull);
      expect(a.endsAt(const Duration(hours: 60)), isNull);
    });

    test('sin reloj inyectado usa el del paquete clock', () async {
      final loc = await AppLocalizations.delegate.load(const Locale('es'));
      final a = Alma(loc: loc, hora: _h24);
      withClock(Clock.fixed(DateTime(2027, 3, 1, 10, 0)), () {
        expect(a.endsAt(const Duration(minutes: 30)), 'Termina a las 10:30');
      });
    });

    testWidgets('Alma.of respeta el formato 12/24 h y el idioma del aparato',
        (tester) async {
      Future<String?> pinta(Locale locale, bool h24) async {
        String? out;
        await tester.pumpWidget(MaterialApp(
          key: ValueKey('$locale$h24'),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: MediaQuery(
            data: MediaQueryData(alwaysUse24HourFormat: h24),
            child: Builder(builder: (context) {
              out = Alma.of(context, now: () => DateTime(2027, 1, 5, 21, 30))
                  .endsAt(const Duration(hours: 2, minutes: 17));
              return const SizedBox();
            }),
          ),
        ));
        await tester.pumpAndSettle();
        return out;
      }

      expect(await pinta(const Locale('en'), false), 'Ends at 11:47 PM');
      expect(await pinta(const Locale('en'), true), 'Ends at 23:47');
      expect(await pinta(const Locale('es'), true), 'Termina a las 23:47');
      expect(await pinta(const Locale('de'), true), 'Endet um 23:47');
    });
  });

  group('duración y episodios', () {
    test('X h Y min', () async {
      final a = await _alma(DateTime(2027, 1, 5));
      expect(a.duration(const Duration(hours: 1, minutes: 34)), '1 h 34 min');
      expect(a.duration(const Duration(hours: 2)), '2 h');
      expect(a.duration(const Duration(minutes: 38, seconds: 20)), '38 min');
      expect(a.duration(const Duration(seconds: 10)), '1 min');
      expect(a.duration(Duration.zero), isNull);
    });

    test('NO sale una duración imposible', () async {
      final a = await _alma(DateTime(2027, 1, 5));
      expect(a.duration(const Duration(hours: 999)), '999 h');
      expect(a.duration(const Duration(hours: 1000)), isNull);
      expect(a.duration(const Duration(microseconds: 0x7fffffffffffffff)),
          isNull);
      expect(a.episodesLeft(3, total: const Duration(days: 365000)),
          'Te quedan 3 episodios');
    });

    test('te quedan N episodios, con o sin tiempo', () async {
      final a = await _alma(DateTime(2027, 1, 5));
      expect(
          a.episodesLeft(2, total: const Duration(hours: 1, minutes: 34)),
          'Te quedan 2 episodios · 1 h 34 min');
      expect(a.episodesLeft(1, total: const Duration(minutes: 43)),
          'Te queda 1 episodio · 43 min');
      expect(a.episodesLeft(3), 'Te quedan 3 episodios');
      expect(a.episodesLeft(3, total: Duration.zero), 'Te quedan 3 episodios');
    });

    test('NO sale si no queda ninguno', () async {
      final a = await _alma(DateTime(2027, 1, 5));
      expect(a.episodesLeft(0), isNull);
      expect(a.episodesLeft(-1), isNull);
    });
  });

  group('lo dejaste', () {
    // Viernes 8 de enero de 2027, 20:00.
    final now = DateTime(2027, 1, 8, 20, 0);

    test('el martes por la noche', () async {
      final a = await _alma(now);
      expect(a.leftOff(DateTime(2027, 1, 5, 22, 15)),
          'Lo dejaste el martes por la noche');
      expect(a.leftOff(DateTime(2027, 1, 3, 10, 0)),
          'Lo dejaste el domingo por la mañana');
    });

    test('hoy, ayer y anoche', () async {
      final a = await _alma(now);
      expect(a.leftOff(DateTime(2027, 1, 8, 7, 30)), 'Lo dejaste esta mañana');
      expect(a.leftOff(DateTime(2027, 1, 7, 22, 0)), 'Lo dejaste anoche');
      expect(a.leftOff(DateTime(2027, 1, 7, 16, 0)),
          'Lo dejaste ayer por la tarde');
    });

    test('más atrás: días, semanas, meses y años', () async {
      final a = await _alma(now);
      expect(a.leftOff(DateTime(2026, 12, 30, 22)), 'Lo dejaste hace 9 días');
      expect(a.leftOff(DateTime(2026, 12, 18, 22)),
          'Lo dejaste hace 3 semanas');
      expect(a.leftOff(DateTime(2026, 9, 1, 22)), 'Lo dejaste hace 4 meses');
      expect(a.leftOff(DateTime(2026, 1, 8, 22)), 'Lo dejaste hace un año');
      expect(a.leftOff(DateTime(2024, 6, 1, 22)), 'Lo dejaste hace 2 años');
    });

    test('NO sale con menos de 12 horas ni con fecha futura', () async {
      final a = await _alma(now);
      expect(a.leftOff(DateTime(2027, 1, 8, 9, 0)), isNull);
      expect(a.leftOff(now), isNull);
      expect(a.leftOff(DateTime(2027, 1, 9)), isNull);
      // Ayer, pero hace solo 10 horas.
      final madrugada = await _alma(DateTime(2027, 1, 8, 8, 0));
      expect(madrugada.leftOff(DateTime(2027, 1, 7, 22, 0)), isNull);
    });

    test('una fecha en UTC se cuenta en hora local', () async {
      final a = await _alma(now);
      final local = DateTime(2027, 1, 5, 22, 15);
      expect(a.leftOff(local.toUtc()), a.leftOff(local));
    });
  });

  group('la viste', () {
    final now = DateTime(2027, 1, 8, 20, 0);

    test('hace un año', () async {
      final a = await _alma(now);
      expect(a.seenAgo(DateTime(2026, 1, 3, 21)), 'La viste hace un año');
      expect(a.seenAgo(DateTime(2027, 1, 8, 1)), 'La viste hoy');
      expect(a.seenAgo(DateTime(2027, 1, 7, 23)), 'La viste ayer');
      expect(a.seenAgo(DateTime(2027, 1, 2, 23)), 'La viste hace 6 días');
      expect(a.seenAgo(DateTime(2026, 12, 1)), 'La viste hace 5 semanas');
      expect(a.seenAgo(DateTime(2026, 10, 1)), 'La viste hace 3 meses');
      expect(a.seenAgo(DateTime(2023, 1, 8)), 'La viste hace 4 años');
    });

    test('casi un año no es un año', () async {
      final a = await _alma(now);
      expect(a.seenAgo(DateTime(2026, 1, 9)), 'La viste hace 11 meses');
      expect(a.ago(DateTime(2026, 1, 9))!.unit, AlmaAgoUnit.months);
    });

    test('NO sale con fecha futura', () async {
      final a = await _alma(now);
      expect(a.seenAgo(DateTime(2027, 2, 1)), isNull);
    });
  });

  group('la compuerta va dentro', () {
    final now = DateTime(2027, 1, 8, 20, 0);
    List<String?> frases(Alma a) => [
          a.endsAt(const Duration(hours: 1)),
          a.end(const Duration(hours: 1))?.time,
          a.episodesLeft(2, total: const Duration(minutes: 90)),
          a.leftOff(DateTime(2027, 1, 5, 22)),
          a.seenAgo(DateTime(2026, 1, 3)),
        ];

    test('con los detalles apagados no hay ninguna frase', () async {
      final a = await _alma(now);
      expect(frases(a), everyElement(isNotNull));
      AlmaSwitches.debugSet(const AlmaSwitches(sorpresas: true, juegos: true));
      expect(frases(a), everyElement(isNull));
    });

    test('el bloqueo de la app calla lo que lleva título; las horas no',
        () async {
      final a = await _alma(now);
      AppLock.set(true);
      expect(a.endsAt(const Duration(hours: 1)), 'Termina a las 21:00');
      expect(a.end(const Duration(hours: 1)), isNotNull);
      expect(a.episodesLeft(2), isNull);
      expect(a.leftOff(DateTime(2027, 1, 5, 22)), isNull);
      expect(a.seenAgo(DateTime(2026, 1, 3)), isNull);
    });

    test('Alma.permite: la regla entera, pieza a pieza', () {
      Map<AlmaPieza, bool> regla() =>
          {for (final p in AlmaPieza.values) p: Alma.permite(p)};
      const todas = {
        AlmaPieza.hora: true,
        AlmaPieza.titulo: true,
        AlmaPieza.sorpresa: true,
        AlmaPieza.juego: true,
      };
      expect(regla(), todas);

      // El bloqueo calla todo menos las horas.
      AppLock.set(true);
      expect(regla(), {...todas}
        ..[AlmaPieza.titulo] = false
        ..[AlmaPieza.sorpresa] = false
        ..[AlmaPieza.juego] = false);
      AppLock.set(false);

      // Cada interruptor apaga lo suyo: «detalles», horas y frases.
      AlmaSwitches.debugSet(const AlmaSwitches(sorpresas: true, juegos: true));
      expect(regla(), {...todas}
        ..[AlmaPieza.hora] = false
        ..[AlmaPieza.titulo] = false);
      AlmaSwitches.debugSet(const AlmaSwitches(detalles: true, juegos: true));
      expect(regla(), {...todas}..[AlmaPieza.sorpresa] = false);
      AlmaSwitches.debugSet(const AlmaSwitches(detalles: true, sorpresas: true));
      expect(regla(), {...todas}..[AlmaPieza.juego] = false);

      AlmaSwitches.debugSet(AlmaSwitches.off);
      expect(regla().values, everyElement(isFalse));
    });

    test('la forma de la una la da la fachada', () async {
      final a = await _alma(DateTime(2027, 1, 5, 0, 5));
      expect(a.end(const Duration(hours: 1))!.form, 'one');
      expect(a.end(const Duration(hours: 2))!.form, 'other');
      expect(a.horaForma(DateTime(2027, 1, 5, 1, 0)), 'one');
      expect(a.horaForma(DateTime(2027, 1, 5, 13, 0)), 'other');
    });

    test('lo que solo da formato o datos no mira interruptores', () async {
      AlmaSwitches.debugSet(AlmaSwitches.off);
      final a = await _alma(now);
      expect(a.duration(const Duration(minutes: 94)), '1 h 34 min');
      expect(a.ago(DateTime(2027, 1, 7))!.unit, AlmaAgoUnit.yesterday);
    });
  });

  test('alemán, turco y francés: día y momento bien unidos', () async {
    final now = DateTime(2027, 1, 8, 20, 0);
    final martes = DateTime(2027, 1, 5, 22, 15);
    final lunes = DateTime(2027, 1, 4, 9, 0);
    final de = await _alma(now, 'de');
    expect(de.leftOff(martes), 'Am Dienstagabend aufgehört');
    expect(de.leftOff(lunes), 'Am Montagmorgen aufgehört');
    expect(de.leftOff(DateTime(2027, 1, 4, 3)), 'Am Montag frühmorgens aufgehört');
    final tr = await _alma(now, 'tr');
    expect(tr.leftOff(martes), 'Salı gecesi bıraktın');
    expect(tr.leftOff(lunes), 'Pazartesi sabahı bıraktın');
    expect(tr.leftOff(DateTime(2027, 1, 4, 19)), 'Pazartesi akşamı bıraktın');
    final fr = await _alma(now, 'fr');
    expect(fr.leftOff(martes), 'Arrêté mardi soir');
    expect(fr.leftOff(DateTime(2027, 1, 7, 3)),
        'Arrêté hier, tard dans la nuit');
  });

  test('los 10 idiomas dicen cada frase sin romperse', () async {
    final now = DateTime(2027, 1, 8, 20, 0);
    for (final locale in AppLocalizations.supportedLocales) {
      final a = await _alma(now, locale.languageCode);
      final frases = [
        a.endsAt(const Duration(hours: 1)),
        a.endsAt(const Duration(hours: 5)),
        a.endsAt(const Duration(hours: 17)),
        a.duration(const Duration(minutes: 94)),
        for (final n in [1, 2, 3, 5, 11, 21]) ...[
          a.episodesLeft(n, total: const Duration(minutes: 94)),
          a.episodesLeft(n),
        ],
        for (var d = 0; d < 800; d += 1)
          a.leftOff(now.subtract(Duration(days: d, hours: 13))),
        for (var d = 0; d < 800; d += 1)
          a.seenAgo(now.subtract(Duration(days: d))),
      ];
      for (final f in frases) {
        expect(f, isNotNull, reason: '$locale');
        expect(f!.trim(), f, reason: '$locale: «$f»');
        expect(f, isNot(contains('{')), reason: '$locale: «$f»');
        expect(f, isNot(contains('  ')), reason: '$locale: «$f»');
        expect(f, isNot(contains('’')), reason: '$locale: «$f»');
      }
    }
  });
}
