// Sorpresas: cuándo salen y, sobre todo, cuándo no.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_lock.dart';

AlmaVisto _v(String titulo, DateTime at, {bool aMano = false, String? key}) =>
    AlmaVisto(key: key ?? titulo, title: titulo, at: at, byHand: aMano);

Future<Alma> _alma(DateTime now, [String lang = 'es']) async => Alma(
      loc: await AppLocalizations.delegate.load(Locale(lang)),
      hora: (t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
      now: () => now,
    );

const _todo = AlmaSwitches(detalles: true, sorpresas: true, juegos: true);

void main() {
  setUp(() => AlmaSwitches.debugSet(_todo));
  tearDown(() {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    AppLock.set(false);
  });

  group('recuerdos', () {
    final now = DateTime(2027, 3, 14, 21);

    test('el primer recuerdo, y su aniversario solo el día que toca', () {
      final filas = [
        _v('Segunda', DateTime(2025, 6, 1)),
        _v('Primera', DateTime(2025, 3, 14, 23)),
      ];
      final hoy = AlmaSorpresas.of(filas, now);
      expect(hoy.first!.row.title, 'Primera');
      expect(hoy.first!.years, 2);
      final otroDia = AlmaSorpresas.of(filas, DateTime(2027, 3, 15));
      expect(otroDia.first!.years, 0);
      // El mismo día del primer recuerdo no es un aniversario.
      expect(
          AlmaSorpresas.of([_v('Hoy', DateTime(2027, 3, 14, 10))], now)
              .first!
              .years,
          0);
    });

    test('el 29 de febrero solo cumple en bisiesto', () {
      final then = DateTime(2024, 2, 29);
      expect(AlmaSorpresas.anniversary(then, DateTime(2025, 2, 28)), 0);
      expect(AlmaSorpresas.anniversary(then, DateTime(2025, 3, 1)), 0);
      expect(AlmaSorpresas.anniversary(then, DateTime(2028, 2, 29)), 4);
    });

    test('el n.º 100 cuenta títulos distintos, en el orden en que se vieron',
        () {
      final filas = [
        for (var i = 0; i < 99; i++)
          _v('T$i', DateTime(2026, 1, 1).add(Duration(hours: i * 7))),
        // Diez episodios de una serie: un solo título.
        for (var i = 0; i < 10; i++)
          _v('Serie', DateTime(2026, 6, 1, 10 + i), key: 'serie'),
      ];
      final s = AlmaSorpresas.of(filas, now);
      expect(s.milestone!.n, 100);
      expect(s.milestone!.row.title, 'Serie');
      expect(AlmaSorpresas.of(filas.take(99), now).milestone, isNull);
    });

    test('con 250 títulos, el hito es el 250', () {
      final filas = [
        for (var i = 0; i < 260; i++)
          _v('T$i', DateTime(2026, 1, 1).add(Duration(hours: i))),
      ];
      final s = AlmaSorpresas.of(filas, now);
      expect(s.milestone!.n, 250);
      expect(s.milestone!.row.title, 'T249');
    });

    test('lo más trasnochado: de 2:00 a 4:59, lo último', () {
      final s = AlmaSorpresas.of([
        _v('Tarde', DateTime(2026, 5, 1, 1, 59)),
        _v('Búho 1', DateTime(2026, 5, 2, 3, 12)),
        _v('Búho 2', DateTime(2026, 8, 2, 4, 59)),
        _v('Madrugador', DateTime(2026, 9, 2, 5)),
      ], now);
      expect(s.owl!.row.title, 'Búho 2');
      expect(AlmaSorpresas.of([_v('Día', DateTime(2026, 5, 1, 12))], now).owl,
          isNull);
    });

    test('no cuenta lo marcado a mano ni lo que viene del futuro', () {
      final s = AlmaSorpresas.of([
        _v('Marcada', DateTime(2020, 1, 1, 3), aMano: true),
        _v('Futura', DateTime(2030, 1, 1, 3)),
      ], now);
      expect(s.isEmpty, isTrue);
      expect(AlmaSorpresas.of(const [], now).isEmpty, isTrue);
    });
  });

  group('en la ficha de película', () {
    const dur = Duration(minutes: 100);

    test('aniversario: el día que se cumplen años, con la hora de fin',
        () async {
      final alma = await _alma(DateTime(2027, 3, 14, 21, 30));
      final frases = alma.fichaPelicula(
        watched: true,
        resume: false,
        left: dur,
        watchedAt: DateTime(2025, 3, 14, 23),
      );
      expect(frases.first,
          'Tal día como hoy de 2025 estaba en tu pantalla · si empiezas ahora, termina a las 23:10');
      // La hora de fin sola sigue detrás: nunca se tapa.
      expect(frases[1], 'Si empiezas ahora, termina a las 23:10');
    });

    test('otro día, o marcada a mano, o con las sorpresas apagadas: lo de '
        'siempre', () async {
      final alma = await _alma(DateTime(2027, 3, 15, 21, 30));
      List<String> ficha(Alma a, {bool aMano = false}) => a.fichaPelicula(
            watched: true,
            resume: false,
            left: dur,
            watchedAt: DateTime(2025, 3, 14, 23),
            byHand: aMano,
          );
      expect(ficha(alma).first, startsWith('Marcada como vista hace'));
      final hoy = await _alma(DateTime(2027, 3, 14, 21, 30));
      expect(ficha(hoy, aMano: true).join(), isNot(contains('Tal día')));
      AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
      expect(ficha(hoy).first, startsWith('Marcada como vista hace'));
      expect(ficha(hoy).join(), isNot(contains('Tal día')));
    });

    test('sesión de búhos: de madrugada, delante de la hora de fin', () async {
      final alma = await _alma(DateTime(2027, 3, 14, 3, 5));
      final frases =
          alma.fichaPelicula(watched: false, resume: false, left: dur);
      expect(frases, [
        'Sesión de búhos · si empiezas ahora, termina a las 4:45',
        'Si empiezas ahora, termina a las 4:45',
      ]);
    });

    test('a otra hora, sin duración o con las sorpresas apagadas, no hay búho',
        () async {
      final dia = await _alma(DateTime(2027, 3, 14, 17));
      expect(dia.fichaPelicula(watched: false, resume: false, left: dur),
          ['Si empiezas ahora, termina a las 18:40']);
      final noche = await _alma(DateTime(2027, 3, 14, 3, 5));
      expect(noche.fichaPelicula(watched: false, resume: false), isEmpty);
      AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
      expect(noche.fichaPelicula(watched: false, resume: false, left: dur),
          ['Si empiezas ahora, termina a las 4:45']);
    });

    test('con la app cerrada con PIN no hay sorpresas; la hora sigue',
        () async {
      AppLock.set(true);
      final noche = await _alma(DateTime(2027, 3, 14, 3, 5));
      expect(noche.fichaPelicula(watched: false, resume: false, left: dur),
          ['Si empiezas ahora, termina a las 4:45']);
      final hoy = await _alma(DateTime(2027, 3, 14, 21, 30));
      expect(
          hoy.fichaPelicula(
            watched: true,
            resume: false,
            left: dur,
            watchedAt: DateTime(2025, 3, 14, 23),
          ),
          ['Si empiezas ahora, termina a las 23:10']);
    });

    test('las sorpresas tienen texto en los 10 idiomas', () async {
      for (final l in AppLocalizations.supportedLocales) {
        final alma = await _alma(DateTime(2027, 3, 14, 3, 5), l.languageCode);
        final frases =
            alma.fichaPelicula(watched: false, resume: false, left: dur);
        expect(frases, hasLength(2), reason: l.languageCode);
        expect(frases.first, contains(alma.loc.sor_owl_session));
        expect(alma.loc.sor_anniversary('2025'), contains('2025'));
      }
    });
  });
}
