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
      finished: true,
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

  test('el año entero: cifras, tiempo y días', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.month, isNull);
    expect(s.movies, 3);
    expect(s.episodes, 6);
    expect(s.series, 2);
    expect(s.time, const Duration(minutes: 100 + 90 + 6 * 40 + 120));
    expect(s.days, 6);
  });

  test('lo marcado a mano no entra: ni título, ni tiempo, ni mes', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.top.map((t) => t.title), isNot(contains('Marcada')));
    expect(s.months[4], 0);
    expect(AlmaAnios.resumen([_peli('Marcada', DateTime(2026), aMano: true)],
        2026), isNull);
  });

  test('lo más visto: una serie suma sus episodios; gana el tiempo', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.top.first.title, 'Gama');
    expect(s.top.first.n, 5);
    expect(s.top.first.serie, isTrue);
    expect(s.top.first.time, const Duration(minutes: 200));
    expect(s.top.map((t) => t.title).toList(),
        ['Gama', 'Épsilon', 'Alfa', 'Beta', 'Delta']);
    expect(s.top.length, lessThanOrEqualTo(AlmaAnios.maxTop));
  });

  test('géneros: por títulos (una serie cuenta una vez), sin mayúsculas', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.genres.first, ('Drama', 2));
    expect(s.genres, contains(('Intriga', 1)));
    expect(s.genres.length, lessThanOrEqualTo(AlmaAnios.maxGenres));
  });

  test('primera y última del periodo', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.first.title, 'Alfa');
    expect(s.last.title, 'Épsilon');
    final marzo = AlmaAnios.resumen(filas, 2026, month: 3)!;
    expect(marzo.first.title, 'Beta');
    expect(marzo.last.title, 'Delta');
  });

  test('racha: los días seguidos más largos', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.streak!.days, 4);
    expect(s.streak!.from, DateTime.utc(2026, 3, 14));
    expect(s.streak!.to, DateTime.utc(2026, 3, 17));
    // Un solo día no es racha.
    expect(AlmaAnios.resumen(filas, 2026, month: 1)!.streak, isNull);
  });

  test('la racha cruza el cambio de mes y el de hora', () {
    final s = AlmaAnios.resumen([
      _peli('a', DateTime(2026, 3, 28, 23)),
      _peli('b', DateTime(2026, 3, 29, 1)),
      _peli('c', DateTime(2026, 3, 30, 23)),
      _peli('d', DateTime(2026, 3, 31, 12)),
      _peli('e', DateTime(2026, 4, 1, 0, 5)),
    ], 2026)!;
    expect(s.streak!.days, 5);
  });

  test('maratón: tres o más episodios de una serie en un día', () {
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

  test('los doce meses y el más activo, solo en el año entero', () {
    final s = AlmaAnios.resumen(filas, 2026)!;
    expect(s.months, hasLength(12));
    expect(s.months[0], 100);
    expect(s.months[2], 90 + 240);
    expect(s.months[11], 120);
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
