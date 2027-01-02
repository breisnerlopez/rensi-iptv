// Fichas: lo que se puede afirmar con el historial, y qué frase gana.
// Cada frase tiene su «cuándo NO sale».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

const _m47 = Duration(minutes: 47);

/// Temporadas con [seen] episodios vistos de cada una: `{1: (10, 8)}`.
List<AlmaEp> _eps(
  Map<int, (int total, int seen)> seasons, {
  Duration? each = _m47,
  bool byHand = false,
}) => [
  for (final s in seasons.entries)
    for (var n = 1; n <= s.value.$1; n++)
      AlmaEp(
        season: s.key,
        number: n,
        watched: n <= s.value.$2,
        left: n <= s.value.$2 ? null : each,
        byHand: byHand && n <= s.value.$2,
      ),
];

Set<int> _to(int n) => {for (var i = 1; i <= n; i++) i};

Future<Alma> _alma(DateTime now, [String lang = 'es']) async => Alma(
  loc: await AppLocalizations.delegate.load(Locale(lang)),
  hora: (t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
  now: () => now,
);

void main() {
  final now = DateTime(2027, 1, 5, 21, 30); // martes

  setUp(
    () => AlmaSwitches.debugSet(
      const AlmaSwitches(detalles: true, sorpresas: true, juegos: true),
    ),
  );

  group('hechos', () {
    test('temporada a medias: cuántos faltan y cuánto tiempo', () {
      final left = AlmaHechos.seasonLeft(_eps({1: (10, 8)}), 1)!;
      expect(left.n, 2);
      expect(left.total, const Duration(minutes: 94));
      expect(left.complete, isFalse, reason: 'nadie dice cuántos tiene');
    });

    test('el que está a medias cuenta por lo que le queda', () {
      final eps = _eps({1: (3, 1)})
        ..[1] = const AlmaEp(
          season: 1,
          number: 2,
          watched: false,
          left: Duration(minutes: 10),
        );
      expect(AlmaHechos.seasonLeft(eps, 1)!.total, const Duration(minutes: 57));
    });

    test('episodios sin duración: el recuento, sin tiempo', () {
      final eps = _eps({1: (10, 8)})
        ..[9] = const AlmaEp(season: 1, number: 10, watched: false);
      final left = AlmaHechos.seasonLeft(eps, 1)!;
      expect(left.n, 2);
      expect(left.total, isNull);
      // Una duración de segundos tampoco es de fiar.
      final odd = _eps({1: (10, 8)}, each: const Duration(seconds: 20));
      expect(AlmaHechos.seasonLeft(odd, 1)!.total, isNull);
    });

    test('NO: nada pendiente, más de cuatro, o especiales', () {
      expect(AlmaHechos.seasonLeft(_eps({1: (10, 10)}), 1), isNull);
      expect(AlmaHechos.seasonLeft(_eps({1: (10, 5)}), 1), isNull);
      expect(AlmaHechos.seasonLeft(_eps({1: (10, 6)}), 1)!.n, 4);
      expect(AlmaHechos.seasonLeft(_eps({0: (3, 1)}), 0), isNull);
      expect(AlmaHechos.seasonLeft(_eps({1: (10, 8)}), 7), isNull);
    });

    test('un episodio repetido (dos versiones) no cuenta doble', () {
      final eps = [
        ..._eps({1: (10, 8)}),
        // Otra copia del 9 (sin ver) y otra del 10, esta ya vista.
        const AlmaEp(season: 1, number: 9, watched: false, left: _m47),
        const AlmaEp(season: 1, number: 10, watched: true),
      ];
      final left = AlmaHechos.seasonLeft(eps, 1)!;
      expect(left.n, 1, reason: 'el 10 está visto en una de sus copias');
      expect(left.total, _m47);
      final done = [
        ..._eps({1: (2, 2)}),
        const AlmaEp(season: 1, number: 2, watched: false, left: _m47),
      ];
      expect(AlmaHechos.listDone(done), isTrue);
      expect(AlmaHechos.seasonDone(done, 1), isTrue);
    });

    test('la temporada solo es «entera» si constan sus episodios', () {
      final eps = _eps({1: (8, 6)});
      expect(AlmaHechos.seasonLeft(eps, 1, known: _to(8))!.complete, isTrue);
      expect(
        AlmaHechos.seasonLeft(eps, 1, known: _to(10))!.complete,
        isFalse,
        reason: 'la lista tiene 8 de 10',
      );
      expect(AlmaHechos.seasonLeft(eps, 1, known: {})!.complete, isFalse);
    });

    test('temporada y lista terminadas; los especiales también son lista', () {
      final eps = _eps({1: (8, 8), 2: (10, 3), 0: (2, 0)});
      expect(AlmaHechos.seasonDone(eps, 1), isTrue);
      expect(AlmaHechos.seasonDone(eps, 2), isFalse);
      expect(AlmaHechos.seasonDone(eps, 9), isFalse, reason: 'no existe');
      expect(AlmaHechos.listDone(eps), isFalse);
      expect(
        AlmaHechos.listDone(_eps({1: (8, 8), 2: (10, 10), 0: (2, 0)})),
        isFalse,
        reason: '«todo lo que tiene tu lista» incluye los especiales',
      );
      expect(
        AlmaHechos.listDone(_eps({1: (8, 8), 2: (10, 10), 0: (2, 2)})),
        isTrue,
      );
      expect(AlmaHechos.listDone(_eps({0: (2, 2)})), isTrue);
      expect(AlmaHechos.listDone(const []), isFalse);
    });

    test('última temporada: al acabarla no hay «temporada terminada»', () {
      final eps = _eps({1: (8, 8), 2: (10, 10)});
      expect(AlmaHechos.listDone(eps), isTrue);
      expect(
        AlmaHechos.seasonJustDone(eps, eps.first, knownOf: (_) => _to(8)),
        isNull,
      );
    });

    test('temporada recién terminada: solo al abrir la siguiente, solo con '
        'la temporada confirmada y no marcada en bloque', () {
      Set<int>? known(int s) => s == 1 ? _to(8) : null;
      final eps = _eps({1: (8, 8), 2: (10, 0), 3: (6, 0)});
      expect(AlmaHechos.seasonJustDone(eps, eps[8], knownOf: known), 1);
      expect(
        AlmaHechos.seasonJustDone(eps, eps[8]),
        isNull,
        reason: 'sin datos de la temporada no se afirma',
      );
      expect(
        AlmaHechos.seasonJustDone(eps, eps[8], knownOf: (_) => _to(10)),
        isNull,
        reason: 'la lista tiene 8 de 10',
      );
      expect(
        AlmaHechos.seasonJustDone(eps, eps[9], knownOf: known),
        isNull,
        reason: 'T2 E2 no abre la temporada',
      );
      expect(
        AlmaHechos.seasonJustDone(eps, eps[18], knownOf: (_) => _to(10)),
        isNull,
        reason: 'la T2 no está vista',
      );
      final started = _eps({1: (8, 8), 2: (10, 1)});
      expect(
        AlmaHechos.seasonJustDone(started, started[9], knownOf: known),
        isNull,
      );
      final gap = _eps({1: (8, 7), 2: (10, 0)});
      expect(
        AlmaHechos.seasonJustDone(gap, gap[8], knownOf: known),
        isNull,
        reason: 'a la T1 le falta uno',
      );
      final first = _eps({1: (8, 0)});
      expect(
        AlmaHechos.seasonJustDone(first, first.first, knownOf: known),
        isNull,
      );
      final hand = _eps({1: (8, 8), 2: (10, 0)}, byHand: true);
      expect(
        AlmaHechos.seasonJustDone(hand, hand[8], knownOf: known),
        isNull,
        reason: 'marcada vista en bloque: no se «terminó»',
      );
    });

    test('marcado a mano: posición clavada en la duración', () {
      const h = Duration(hours: 1);
      expect(AlmaHechos.markedByHand(h, h), isTrue);
      expect(AlmaHechos.markedByHand(const Duration(minutes: 58), h), isFalse);
      expect(AlmaHechos.markedByHand(null, h), isFalse);
    });

    test('1000 episodios: el cálculo entero en milisegundos', () {
      final eps = _eps({
        for (var s = 1; s <= 10; s++) s: (100, s < 6 ? 100 : (s == 6 ? 97 : 0)),
      });
      final next = eps[597];
      final clock = Stopwatch()..start();
      AlmaSerie? facts;
      for (var i = 0; i < 20; i++) {
        facts = AlmaHechos.serie(
          eps: eps,
          next: next,
          resume: false,
          knownOf: (_) => _to(100),
        );
      }
      clock.stop();
      expect(facts!.seasonLeft!.n, 3);
      expect(facts.seasonLeft!.complete, isTrue);
      expect(
        clock.elapsedMilliseconds / 20,
        lessThan(20),
        reason: 'por cálculo, y la ficha lo guarda entre pintados',
      );
    });
  });

  group('película: frases, de la completa a la corta', () {
    test('sin empezar: hora de fin; sin duración, nada', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(hours: 2, minutes: 17),
        ),
        ['Si empiezas ahora, termina a las 23:47'],
      );
      expect(a.fichaPelicula(watched: false, resume: false), isEmpty);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(seconds: 30),
        ),
        isEmpty,
      );
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(hours: 3),
        ),
        ['Si empiezas ahora, termina mañana a las 0:30'],
      );
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(hours: 60),
        ),
        isEmpty,
        reason: 'una duración así no es de fiar',
      );
    });

    test('«a la 1:05», no «a las 1:05»', () async {
      final a = await _alma(DateTime(2027, 1, 5, 23, 5));
      expect(
        a.startEnds(const Duration(hours: 2)),
        'Si empiezas ahora, termina mañana a la 1:05',
      );
      final pt = await _alma(DateTime(2027, 1, 5, 23, 5), 'pt');
      expect(pt.startEnds(const Duration(hours: 2)), contains('amanhã à 1:05'));
      expect(
        pt.startEnds(const Duration(hours: 3)),
        contains('amanhã às 2:05'),
      );
      final noon = await _alma(DateTime(2027, 1, 5, 11, 5));
      expect(
        noon.startEnds(const Duration(hours: 2)),
        'Si empiezas ahora, termina a las 13:05',
      );
    });

    test('a medias y reciente: la hora con lo que queda', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          left: const Duration(minutes: 38),
          lastWatched: now.subtract(const Duration(hours: 2)),
        ),
        ['Si sigues ahora, termina a las 22:08'],
      );
    });

    test('a medias desde hace días: cuándo se dejó Y la hora; si no caben, '
        'queda la hora', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          left: const Duration(minutes: 38),
          lastWatched: DateTime(2027, 1, 2, 22, 10),
        ),
        [
          'Lo dejaste el sábado por la noche · termina a las 22:08',
          'Si sigues ahora, termina a las 22:08',
        ],
      );
      // Sin duración: solo cuándo se dejó. Y reciente: nada que decir.
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          lastWatched: DateTime(2026, 12, 29, 22, 10),
        ),
        ['Lo dejaste hace 7 días'],
      );
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          lastWatched: now.subtract(const Duration(hours: 1)),
        ),
        isEmpty,
      );
    });

    test('vista: desde cuándo consta, sin afirmar «la viste», y la hora '
        'para verla otra vez', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: true,
          resume: false,
          left: const Duration(hours: 2),
          watchedAt: DateTime(2026, 1, 3, 22),
        ),
        [
          'Marcada como vista hace un año · si empiezas ahora, termina a las '
              '23:30',
          'Si empiezas ahora, termina a las 23:30',
        ],
      );
      expect(
        a.fichaPelicula(
          watched: true,
          resume: false,
          watchedAt: DateTime(2027, 1, 4, 22),
        ),
        ['Marcada como vista ayer'],
        reason: 'sin duración, sin hora',
      );
    });

    test(
      'vista sin fecha, marcada a mano o con fecha futura: solo la hora',
      () async {
        final a = await _alma(now);
        const hour = ['Si empiezas ahora, termina a las 23:30'];
        const two = Duration(hours: 2);
        expect(a.fichaPelicula(watched: true, resume: false, left: two), hour);
        expect(
          a.fichaPelicula(
            watched: true,
            resume: false,
            left: two,
            watchedAt: now,
            byHand: true,
          ),
          hour,
        );
        expect(
          a.fichaPelicula(
            watched: true,
            resume: false,
            left: two,
            watchedAt: now.add(const Duration(days: 2)),
          ),
          hour,
        );
        expect(
          a.fichaPelicula(
            watched: true,
            resume: false,
            watchedAt: now,
            byHand: true,
          ),
          isEmpty,
        );
      },
    );

    test(
      'rehecho el visionado: viéndola otra vez manda el «a medias»',
      () async {
        final a = await _alma(now);
        expect(
          a.fichaPelicula(
            watched: true,
            resume: true,
            left: const Duration(minutes: 50),
            lastWatched: now.subtract(const Duration(minutes: 30)),
            watchedAt: DateTime(2026, 1, 3),
          ),
          ['Si sigues ahora, termina a las 22:20'],
        );
      },
    );
  });

  group('serie: frases, de la completa a la corta', () {
    List<String> serie(
      Alma a,
      List<AlmaEp> eps,
      AlmaEp? next, {
      bool resume = false,
      DateTime? lastWatched,
      Set<int>? Function(int)? knownOf,
    }) => a.fichaSerie(
      AlmaHechos.serie(
        eps: eps,
        next: next,
        resume: resume,
        lastWatched: lastWatched,
        knownOf: knownOf,
      ),
    );

    test('sin empezar: hora de fin del primero', () async {
      final a = await _alma(now);
      final eps = _eps({1: (3, 0), 2: (10, 0)});
      expect(
        serie(a, eps, eps.first),
        ['Si empiezas ahora, termina a las 22:17'],
        reason: 'con la temporada sin tocar no se cuentan los que faltan',
      );
      final blind = _eps({1: (3, 0)}, each: null);
      expect(serie(a, blind, blind.first), isEmpty);
      expect(serie(a, eps, null), isEmpty);
    });

    test('quedan pocos de la temporada: gana a «lo dejaste»', () async {
      final a = await _alma(now);
      final eps = _eps({1: (10, 8), 2: (10, 0)});
      const both = [
        'Te quedan 2 episodios para acabar la temporada · 1 h 34 min',
        'Te quedan 2 episodios para acabar la temporada',
      ];
      expect(serie(a, eps, eps[8], knownOf: (_) => _to(10)), both);
      expect(
        serie(
          a,
          eps,
          eps[8],
          resume: true,
          lastWatched: DateTime(2027, 1, 2, 22),
          knownOf: (_) => _to(10),
        ),
        both,
      );
    });

    test(
      'sin constancia de la temporada entera no se afirma «acabar»',
      () async {
        final a = await _alma(now);
        final eps = _eps({1: (10, 9)});
        const list = 'Te queda 1 episodio de esta temporada en tu lista';
        expect(serie(a, eps, eps[9]), ['$list · 47 min', list]);
        expect(serie(a, eps, eps[9], knownOf: (_) => _to(12)), [
          '$list · 47 min',
          list,
        ]);
      },
    );

    test('falta una duración: la frase, sin el tiempo', () async {
      final a = await _alma(now);
      final eps = _eps({1: (10, 8)})
        ..[9] = const AlmaEp(season: 1, number: 10, watched: false);
      expect(serie(a, eps, eps[8], knownOf: (_) => _to(10)), [
        'Te quedan 2 episodios para acabar la temporada',
      ]);
    });

    test('a medias desde el sábado: cuándo se dejó y la hora', () async {
      final a = await _alma(now);
      final eps = _eps({1: (10, 2)})
        ..[2] = const AlmaEp(
          season: 1,
          number: 3,
          watched: false,
          left: Duration(minutes: 12),
        );
      expect(
        serie(
          a,
          eps,
          eps[2],
          resume: true,
          lastWatched: DateTime(2027, 1, 2, 22),
        ),
        [
          'Lo dejaste el sábado por la noche · termina a las 21:42',
          'Si sigues ahora, termina a las 21:42',
        ],
      );
      expect(
        serie(
          a,
          eps,
          eps[2],
          resume: true,
          lastWatched: now.subtract(const Duration(hours: 1)),
        ),
        ['Si sigues ahora, termina a las 21:42'],
        reason: 'reciente: solo la hora',
      );
    });

    test(
      'temporada terminada, al abrir la siguiente; sin confirmar, la hora',
      () async {
        final a = await _alma(now);
        final eps = _eps({1: (8, 8), 2: (10, 0)});
        expect(serie(a, eps, eps[8], knownOf: (s) => s == 1 ? _to(8) : null), [
          'Temporada 1 terminada',
        ]);
        expect(serie(a, eps, eps[8]), [
          'Si empiezas ahora, termina a las 22:17',
        ]);
      },
    );

    test(
      'lista terminada: sin afirmar «la serie»; con especiales sin ver, no',
      () async {
        final a = await _alma(now);
        final eps = _eps({1: (8, 8), 2: (10, 10)});
        expect(serie(a, eps, eps.first), [
          'Has visto todo lo que tiene tu lista',
        ]);
        final specials = _eps({1: (8, 8), 0: (1, 0)});
        expect(
          serie(a, specials, specials.first),
          isEmpty,
          reason: 'queda un especial, y el primero ya está visto',
        );
      },
    );

    test(
      'rehecho el visionado: viéndola otra vez no se repite «terminada»',
      () async {
        final a = await _alma(now);
        final eps = _eps({1: (8, 8)})
          ..[2] = const AlmaEp(
            season: 1,
            number: 3,
            watched: true,
            left: Duration(minutes: 20),
          );
        expect(
          serie(
            a,
            eps,
            eps[2],
            resume: true,
            lastWatched: now.subtract(const Duration(hours: 1)),
          ),
          ['Si sigues ahora, termina a las 21:50'],
        );
      },
    );
  });

  test('los diez idiomas dan cada frase entera, sin huecos', () async {
    final en = await _alma(now, 'en');
    for (final l in AppLocalizations.supportedLocales) {
      final a = await _alma(now, l.languageCode);
      final loc = a.loc;
      final phrases = <String?>[
        a.startEnds(const Duration(hours: 2)),
        a.startEnds(const Duration(hours: 3)),
        a.startEnds(const Duration(hours: 2), resume: true),
        a.startEnds(const Duration(hours: 3), resume: true),
        loc.fic_alma_left_ends('X', 'today', 'other', '23:10'),
        loc.fic_alma_left_ends('X', 'tomorrow', 'other', '0:10'),
        loc.fic_alma_seen_ends('X', 'today', 'other', '23:10'),
        loc.fic_alma_seen_ends('X', 'tomorrow', 'other', '0:10'),
        for (final u in AlmaAgoUnit.values)
          for (final n in const [1, 2, 3, 5, 11, 21])
            if (n == 1 ||
                (u != AlmaAgoUnit.today && u != AlmaAgoUnit.yesterday))
              '${u.name}$n ${loc.fic_alma_marked(u.name, n)}',
        for (final n in const [1, 2, 3, 4]) ...[
          loc.fic_alma_season_left(n),
          loc.fic_alma_season_left_time(n, '1 h'),
          loc.fic_alma_list_left(n),
          loc.fic_alma_list_left_time(n, '1 h'),
        ],
        loc.fic_alma_season_done(2),
        loc.fic_alma_series_done,
      ];
      for (final p in phrases) {
        expect(p, isNotNull, reason: '$l');
        expect(p, isNot(contains('{')), reason: '$l: $p');
        expect(p, isNot(contains('  ')), reason: '$l: $p');
        expect(p!.trim(), p, reason: '$l: $p');
      }
      if (l.languageCode != 'en') {
        expect(loc.fic_alma_series_done, isNot(en.loc.fic_alma_series_done));
        expect(
          loc.fic_alma_marked('weeks', 3),
          isNot(en.loc.fic_alma_marked('weeks', 3)),
          reason: '$l sin traducir',
        );
      }
    }
  });
}
