// Fichas: lo que se puede afirmar con el historial, y qué frase gana.
// Cada frase tiene su «cuándo NO sale».
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

const _m47 = Duration(minutes: 47);

/// Temporadas con [seen] episodios vistos de cada una: `{1: (10, 10)}`.
List<AlmaEp> _eps(
  Map<int, (int total, int seen)> seasons, {
  Duration? each = _m47,
}) => [
  for (final s in seasons.entries)
    for (var n = 1; n <= s.value.$1; n++)
      AlmaEp(
        season: s.key,
        number: n,
        watched: n <= s.value.$2,
        left: n <= s.value.$2 ? null : each,
      ),
];

Future<Alma> _alma(DateTime now, [String lang = 'es']) async => Alma(
  loc: await AppLocalizations.delegate.load(Locale(lang)),
  hora: (t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
  now: () => now,
);

void main() {
  final now = DateTime(2027, 1, 5, 21, 30); // martes

  group('hechos', () {
    test('temporada a medias: cuántos faltan y cuánto tiempo', () {
      final left = AlmaHechos.seasonLeft(_eps({1: (10, 8)}), 1)!;
      expect(left.n, 2);
      expect(left.total, const Duration(minutes: 94));
      expect(left.complete, isFalse, reason: 'nadie dice cuántos tiene');
    });

    test('el que está a medias cuenta por lo que le queda', () {
      final eps =
          [
              ..._eps({1: (3, 1)}),
            ]
            ..[1] = const AlmaEp(
              season: 1,
              number: 2,
              watched: false,
              left: Duration(minutes: 10),
            );
      expect(AlmaHechos.seasonLeft(eps, 1)!.total, const Duration(minutes: 57));
    });

    test('episodios sin duración: el recuento, sin tiempo', () {
      final eps = [
        ..._eps({1: (10, 8)}),
      ]..[9] = const AlmaEp(season: 1, number: 10, watched: false);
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

    test('la temporada solo es «entera» si constan sus episodios', () {
      final eps = _eps({1: (8, 6)});
      final all = {for (var n = 1; n <= 8; n++) n};
      expect(AlmaHechos.seasonLeft(eps, 1, known: all)!.complete, isTrue);
      expect(
        AlmaHechos.seasonLeft(eps, 1, known: {...all, 9, 10})!.complete,
        isFalse,
        reason: 'la lista tiene 8 de 10',
      );
      expect(AlmaHechos.seasonLeft(eps, 1, known: {})!.complete, isFalse);
    });

    test('temporada y serie terminadas', () {
      final eps = _eps({1: (8, 8), 2: (10, 3), 0: (2, 0)});
      expect(AlmaHechos.seasonDone(eps, 1), isTrue);
      expect(AlmaHechos.seasonDone(eps, 2), isFalse);
      expect(AlmaHechos.seasonDone(eps, 9), isFalse, reason: 'no existe');
      expect(AlmaHechos.seriesDone(eps), isFalse);
      expect(
        AlmaHechos.seriesDone(_eps({1: (8, 8), 2: (10, 10), 0: (2, 0)})),
        isTrue,
        reason: 'los especiales no cuentan',
      );
      expect(AlmaHechos.seriesDone(const []), isFalse);
      expect(AlmaHechos.seriesDone(_eps({0: (2, 2)})), isFalse);
    });

    test('última temporada: al acabarla no hay «temporada terminada»', () {
      final eps = _eps({1: (8, 8), 2: (10, 10)});
      expect(AlmaHechos.seriesDone(eps), isTrue);
      expect(AlmaHechos.seasonJustDone(eps, eps.first), isNull);
    });

    test('temporada recién terminada: solo al abrir la siguiente', () {
      final eps = _eps({1: (8, 8), 2: (10, 0), 3: (6, 0)});
      expect(AlmaHechos.seasonJustDone(eps, eps[8]), 1);
      expect(
        AlmaHechos.seasonJustDone(eps, eps[9]),
        isNull,
        reason: 'T2 E2 no abre la temporada',
      );
      expect(
        AlmaHechos.seasonJustDone(eps, eps[18]),
        isNull,
        reason: 'la T2 no está vista',
      );
      final started = _eps({1: (8, 8), 2: (10, 1)});
      expect(AlmaHechos.seasonJustDone(started, started[9]), isNull);
      final gap = _eps({1: (8, 7), 2: (10, 0)});
      expect(
        AlmaHechos.seasonJustDone(gap, gap[8]),
        isNull,
        reason: 'a la T1 le falta uno',
      );
      final first = _eps({1: (8, 0)});
      expect(AlmaHechos.seasonJustDone(first, first.first), isNull);
    });

    test('marcado a mano: posición clavada en la duración', () {
      const h = Duration(hours: 1);
      expect(AlmaHechos.markedByHand(h, h), isTrue);
      expect(AlmaHechos.markedByHand(const Duration(minutes: 58), h), isFalse);
      expect(AlmaHechos.markedByHand(null, h), isFalse);
    });
  });

  group('película: una frase o ninguna', () {
    test('sin empezar: hora de fin; sin duración, nada', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(hours: 2, minutes: 17),
        ),
        'Si empiezas ahora, termina a las 23:47',
      );
      expect(a.fichaPelicula(watched: false, resume: false), isNull);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(seconds: 30),
        ),
        isNull,
      );
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(hours: 3),
        ),
        'Si empiezas ahora, termina mañana a las 0:30',
      );
      expect(
        a.fichaPelicula(
          watched: false,
          resume: false,
          left: const Duration(hours: 60),
        ),
        isNull,
        reason: 'una duración así no es de fiar',
      );
    });

    test('a medias y reciente: con lo que queda', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          left: const Duration(minutes: 38),
          lastWatched: now.subtract(const Duration(hours: 2)),
        ),
        'Si sigues ahora, termina a las 22:08',
      );
    });

    test('a medias desde hace días: gana cuándo se dejó', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          left: const Duration(minutes: 38),
          lastWatched: DateTime(2026, 12, 29, 22, 10),
        ),
        'Lo dejaste hace 7 días',
      );
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          left: const Duration(minutes: 38),
          lastWatched: DateTime(2027, 1, 2, 22, 10),
        ),
        'Lo dejaste el sábado por la noche',
      );
      // A medias, sin duración y reciente: nada que decir.
      expect(
        a.fichaPelicula(
          watched: false,
          resume: true,
          lastWatched: now.subtract(const Duration(hours: 1)),
        ),
        isNull,
      );
    });

    test('vista: hace cuánto; nunca la hora de fin', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: true,
          resume: false,
          left: const Duration(hours: 2),
          watchedAt: DateTime(2026, 1, 3, 22),
        ),
        'La viste hace un año',
      );
    });

    test('vista sin fecha, o marcada a mano: nada', () async {
      final a = await _alma(now);
      expect(
        a.fichaPelicula(
          watched: true,
          resume: false,
          left: const Duration(hours: 2),
        ),
        isNull,
      );
      expect(
        a.fichaPelicula(
          watched: true,
          resume: false,
          watchedAt: now,
          byHand: true,
        ),
        isNull,
      );
      expect(
        a.fichaPelicula(
          watched: true,
          resume: false,
          watchedAt: now.add(const Duration(days: 2)),
        ),
        isNull,
        reason: 'fecha del futuro',
      );
    });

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
          'Si sigues ahora, termina a las 22:20',
        );
      },
    );
  });

  group('serie: una frase o ninguna', () {
    test('sin empezar: hora de fin del primero', () async {
      final a = await _alma(now);
      final eps = _eps({1: (3, 0), 2: (10, 0)});
      expect(
        a.fichaSerie(eps: eps, next: eps.first, resume: false),
        'Si empiezas ahora, termina a las 22:17',
        reason: 'con la temporada sin tocar no se cuentan los que faltan',
      );
      final blind = _eps({1: (3, 0)}, each: null);
      expect(
        a.fichaSerie(eps: blind, next: blind.first, resume: false),
        isNull,
      );
      expect(a.fichaSerie(eps: eps, next: null, resume: false), isNull);
    });

    test('quedan pocos de la temporada: gana a todo lo demás', () async {
      final a = await _alma(now);
      final eps = _eps({1: (10, 8), 2: (10, 0)});
      final all = {for (var n = 1; n <= 10; n++) n};
      expect(
        a.fichaSerie(eps: eps, next: eps[8], resume: false, known: all),
        'Te quedan 2 episodios para acabar la temporada · 1 h 34 min',
      );
      expect(
        a.fichaSerie(
          eps: eps,
          next: eps[8],
          resume: true,
          lastWatched: DateTime(2027, 1, 2, 22),
          known: all,
        ),
        'Te quedan 2 episodios para acabar la temporada · 1 h 34 min',
        reason: 'prioridad sobre «lo dejaste»',
      );
    });

    test(
      'sin constancia de la temporada entera no se afirma «acabar»',
      () async {
        final a = await _alma(now);
        final eps = _eps({1: (10, 9)});
        expect(
          a.fichaSerie(eps: eps, next: eps[9], resume: false),
          'Te queda 1 episodio de esta temporada en tu lista · 47 min',
        );
        expect(
          a.fichaSerie(
            eps: eps,
            next: eps[9],
            resume: false,
            known: {for (var n = 1; n <= 12; n++) n},
          ),
          'Te queda 1 episodio de esta temporada en tu lista · 47 min',
        );
      },
    );

    test('falta una duración: la frase, sin el tiempo', () async {
      final a = await _alma(now);
      final eps = [
        ..._eps({1: (10, 8)}),
      ]..[9] = const AlmaEp(season: 1, number: 10, watched: false);
      expect(
        a.fichaSerie(
          eps: eps,
          next: eps[8],
          resume: false,
          known: {for (var n = 1; n <= 10; n++) n},
        ),
        'Te quedan 2 episodios para acabar la temporada',
      );
    });

    test('a medias desde el sábado y con la temporada por delante', () async {
      final a = await _alma(now);
      final eps = _eps({1: (10, 2)});
      expect(
        a.fichaSerie(
          eps: eps,
          next: eps[2],
          resume: true,
          lastWatched: DateTime(2027, 1, 2, 22),
        ),
        'Lo dejaste el sábado por la noche',
      );
      final fresh = [...eps]
        ..[2] = const AlmaEp(
          season: 1,
          number: 3,
          watched: false,
          left: Duration(minutes: 12),
        );
      expect(
        a.fichaSerie(
          eps: fresh,
          next: fresh[2],
          resume: true,
          lastWatched: now.subtract(const Duration(hours: 1)),
        ),
        'Si sigues ahora, termina a las 21:42',
        reason: 'reciente: la hora de fin con lo que queda',
      );
    });

    test('temporada terminada, al abrir la siguiente', () async {
      final a = await _alma(now);
      final eps = _eps({1: (8, 8), 2: (10, 0)});
      expect(
        a.fichaSerie(eps: eps, next: eps[8], resume: false),
        'Temporada 1 terminada',
      );
    });

    test('serie terminada: lo que tiene la lista, sin afirmar más', () async {
      final a = await _alma(now);
      final eps = _eps({1: (8, 8), 2: (10, 10), 0: (1, 0)});
      expect(
        a.fichaSerie(eps: eps, next: eps.first, resume: false),
        'Has visto todo lo que tiene tu lista',
      );
    });

    test(
      'rehecho el visionado: viéndola otra vez no se repite «terminada»',
      () async {
        final a = await _alma(now);
        final eps =
            [
                ..._eps({1: (8, 8)}),
              ]
              ..[2] = const AlmaEp(
                season: 1,
                number: 3,
                watched: true,
                left: Duration(minutes: 20),
              );
        expect(
          a.fichaSerie(
            eps: eps,
            next: eps[2],
            resume: true,
            lastWatched: now.subtract(const Duration(hours: 1)),
          ),
          'Si sigues ahora, termina a las 21:50',
        );
      },
    );
  });

  test('los diez idiomas dan cada frase entera, sin huecos', () async {
    final eps = _eps({1: (10, 8), 2: (10, 0)});
    final done = _eps({1: (8, 8), 2: (10, 0)});
    for (final l in AppLocalizations.supportedLocales) {
      final a = await _alma(now, l.languageCode);
      final phrases = [
        a.startEnds(const Duration(hours: 2)),
        a.startEnds(const Duration(hours: 3)),
        a.startEnds(const Duration(hours: 2), resume: true),
        a.startEnds(const Duration(hours: 3), resume: true),
        a.fichaSerie(eps: eps, next: eps[8], resume: false),
        a.fichaSerie(
          eps: eps,
          next: eps[8],
          resume: false,
          known: {for (var n = 1; n <= 10; n++) n},
        ),
        a.fichaSerie(eps: done, next: done[8], resume: false),
        a.loc.fic_alma_series_done,
        a.loc.fic_alma_season_left(1),
        a.loc.fic_alma_list_left(3),
      ];
      for (final p in phrases) {
        expect(p, isNotNull, reason: '$l');
        expect(p, isNot(contains('{')), reason: '$l: $p');
        expect(p!.trim(), isNotEmpty, reason: '$l');
      }
      expect(phrases.toSet().length, phrases.length, reason: '$l');
      if (l.languageCode != 'en') {
        final en = await _alma(now, 'en');
        expect(
          a.loc.fic_alma_series_done,
          isNot(en.loc.fic_alma_series_done),
          reason: '$l sin traducir',
        );
      }
    }
  });
}
