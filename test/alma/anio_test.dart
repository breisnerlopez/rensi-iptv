// «Tu año»: lo que se puede contar con una fila por título, y lo que no.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';

AlmaVisto _peli(String titulo, DateTime at,
        {int min = 100, List<String> generos = const [], bool aMano = false}) =>
    AlmaVisto(
      key: 'p|$titulo',
      title: titulo,
      at: at,
      watched: Duration(minutes: min),
      finishedAt: at,
      byHand: aMano,
      genres: generos,
    );

AlmaVisto _ep(String serie, DateTime at,
        {int min = 40, List<String> generos = const []}) =>
    AlmaVisto(
      key: 's|$serie',
      title: serie,
      at: at,
      serie: true,
      watched: Duration(minutes: min),
      finishedAt: at,
      genres: generos,
    );

void main() {
  final filas = [
    _peli('Alfa', DateTime(2026, 1, 10, 22), generos: ['Drama', 'Comedia']),
    _peli('Beta', DateTime(2026, 3, 14, 21), min: 90, generos: ['drama']),
    // Maratón: cuatro episodios de «Gama» el 15 de marzo.
    for (var i = 0; i < 4; i++)
      _ep('Gama', DateTime(2026, 3, 15, 16 + i), generos: ['Intriga']),
    _ep('Gama', DateTime(2026, 3, 16, 20), generos: ['Intriga']),
    _ep('Delta', DateTime(2026, 3, 17, 20)),
    _peli('Épsilon', DateTime(2026, 12, 31, 23, 30), min: 120),
    _peli('Vieja', DateTime(2025, 7, 1), min: 80),
    _peli('Marcada', DateTime(2026, 5, 5), aMano: true),
  ];

  test('periodos: años y meses con algo, del más reciente al más antiguo', () {
    expect(AlmaAnios.periods(filas), {
      2026: [12, 3, 1],
      2025: [7],
    });
    expect(AlmaAnios.periods(const []), isEmpty);
  });

  test('el año entero: lo terminado y lo que dura, sumado', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.month, isNull);
    expect(s.movies, 3);
    expect(s.episodes, 6);
    expect(s.series, 2);
    expect(s.time, const Duration(minutes: 100 + 90 + 6 * 40 + 120));
  });

  test('solo cuenta lo terminado con fecha apuntada, en esa fecha', () {
    final filas = [
      // A medias: no cuenta en ningún sitio.
      AlmaVisto(key: 'p|a', title: 'A medias', at: DateTime(2026, 2, 1)),
      // Terminada en 2025 y puesta otra vez (sin acabar) en 2026: sigue en 2025.
      AlmaVisto(
          key: 'p|b',
          title: 'Repetida',
          at: DateTime(2026, 4, 1),
          finishedAt: DateTime(2025, 11, 3, 22),
          watched: const Duration(minutes: 90)),
      _peli('Con fecha', DateTime(2026, 5, 5)),
    ];
    expect(AlmaAnios.periods(filas), {
      2026: [5],
      2025: [11],
    });
    expect(AlmaAnios.terminados(filas), 2);
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.movies, 1);
    expect(s.last.title, 'Con fecha');
    final antes = AlmaAnios.resumen(filas, 2025)!;
    expect(antes.movies, 1);
    expect(antes.last.title, 'Repetida');
    expect(antes.lastAt, DateTime(2025, 11, 3, 22));
    expect(antes.time, const Duration(minutes: 90));
  });

  test('lo que no se sabe cuánto dura no suma', () {
    final s = AlmaAnios.resumen([
      _peli('Con duración', DateTime(2026, 1, 1), min: 95),
      _peli('Sin duración', DateTime(2026, 1, 2), min: 0),
    ], 2026)!;
    expect(s.movies, 2);
    expect(s.time, const Duration(minutes: 95));
  });

  test('lo marcado a mano no entra: ni título, ni tiempo, ni mes', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.months[4], 0);
    expect(s.movies, 3);
    expect(AlmaAnios.resumen([_peli('Marcada', DateTime(2026), aMano: true)],
        2026), isNull);
  });

  test('series con más episodios terminados; las películas no compiten', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect([for (final t in s.top) (t.title, t.n)], [('Gama', 5), ('Delta', 1)]);
    expect(s.top.length, lessThanOrEqualTo(AlmaAnios.maxTop));
    expect(AlmaAnios.resumen(filas, 2025)!.top, isEmpty);
  });

  test('géneros: por títulos (una serie cuenta una vez), sin mayúsculas', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.genres.first, ('Drama', 2));
    expect(s.genres, contains(('Intriga', 1)));
    expect(s.genres.length, lessThanOrEqualTo(AlmaAnios.maxGenres));
  });

  test('lo último terminado del periodo', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.last.title, 'Épsilon');
    expect(s.lastAt, DateTime(2026, 12, 31, 23, 30));
    expect(AlmaAnios.resumen(filas, 2026, month: 3)!.last.title, 'Delta');
  });

  test('tres o más episodios de una serie terminados en un día', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.marathon!.n, 4);
    expect(s.marathon!.title, 'Gama');
    expect(s.marathon!.day, DateTime.utc(2026, 3, 15));
    // Dos episodios no son maratón; películas tampoco.
    expect(
        AlmaAnios.resumen([
          _ep('x', DateTime(2026, 2, 1, 10)),
          _ep('x', DateTime(2026, 2, 1, 11)),
          _peli('y', DateTime(2026, 2, 1, 12)),
          _peli('z', DateTime(2026, 2, 1, 14)),
        ], 2026)!
            .marathon,
        isNull);
  });

  test('los doce meses y el de más títulos, solo en el año entero', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.months, hasLength(12));
    // Títulos terminados, no minutos.
    expect(s.months[0], 1);
    expect(s.months[2], 1 + 6);
    expect(s.months[11], 1);
    expect(s.bestMonth, 3);
    final marzo = AlmaAnios.resumen(filas, 2026, month: 3)!;
    expect(marzo.months, isEmpty);
    expect(marzo.bestMonth, isNull);
    // Con un solo mes no hay «el más activo».
    expect(AlmaAnios.resumen(filas, 2025)!.bestMonth, isNull);
  });

  test('sin nada en el periodo, null', () {
    expect(AlmaAnios.resumen(filas, 2024), isNull);
    expect(AlmaAnios.resumen(filas, 2026, month: 6), isNull);
    expect(AlmaAnios.resumen(const [], 2026), isNull);
  });

  test('datos rotos: posición negativa o enorme, título vacío', () {
    final s = AlmaAnios.resumen([
      _peli('a', DateTime(2026, 1, 1), min: -5),
      _peli('b', DateTime(2026, 1, 2), min: 60 * 400),
      _peli('  ', DateTime(2026, 1, 3)),
    ], 2026)!;
    expect(s.movies, 2);
    expect(s.time, const Duration(hours: 8));
  });
}
