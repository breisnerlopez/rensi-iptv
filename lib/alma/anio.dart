/// «Tu año»: el resumen de un año (o de un mes) hecho solo con las filas del
/// historial de este aparato.
///
/// Cálculos puros sobre [AlmaVisto]: nada de aquí consulta, espera, recuerda
/// ni mira el reloj. Quien carga las filas (y les aplica `AlmaPrivacy`) es
/// `lib/services/alma_recuerdos.dart`; quien las pinta,
/// `lib/screens/alma/tu_anio_screen.dart`.
///
/// **Lo que el historial sabe y lo que no.** Hay UNA fila por título o
/// episodio, con la fecha de la última vez y la posición alcanzada. Por eso:
/// cada título cuenta en la fecha en que se vio por última vez; el tiempo es
/// la posición alcanzada (no las veces que se repitió); y lo que se marcó
/// visto a mano no entra (su fecha es la del gesto).
library;

import 'package:flutter/foundation.dart';

/// Una fila del historial, ya filtrada por privacidad y con su nombre
/// resuelto, en lo que cuenta para «Tu año», las sorpresas y el juego.
@immutable
class AlmaVisto {
  const AlmaVisto({
    required this.key,
    required this.title,
    required this.at,
    this.serie = false,
    this.watched = Duration.zero,
    this.finished = false,
    this.byHand = false,
    this.genres = const [],
  });

  /// Lo que agrupa: la serie para un episodio; el propio título si no.
  final String key;

  /// El nombre que se dice: el de la serie para un episodio.
  final String title;

  /// La última vez que se vio, en hora local.
  final DateTime at;

  /// Es un episodio.
  final bool serie;

  /// Hasta dónde se llegó.
  final Duration watched;

  /// Se vio hasta el final.
  final bool finished;

  /// Tiene la pinta de «Marcar vista»: no se vio aquí.
  final bool byHand;

  final List<String> genres;
}

/// Un título de «Lo más visto».
@immutable
class AlmaTop {
  const AlmaTop(this.title, this.time, this.n, {required this.serie});
  final String title;
  final Duration time;

  /// Episodios (1 en una película).
  final int n;
  final bool serie;
}

/// Días seguidos con algo en pantalla.
@immutable
class AlmaRacha {
  const AlmaRacha(this.days, this.from, this.to);
  final int days;
  final DateTime from, to;
}

/// El día con más episodios de una misma serie.
@immutable
class AlmaMaraton {
  const AlmaMaraton(this.day, this.n, this.title);
  final DateTime day;
  final int n;
  final String title;
}

/// El resumen de un periodo.
@immutable
class AlmaAnio {
  const AlmaAnio({
    required this.year,
    this.month,
    required this.movies,
    required this.episodes,
    required this.series,
    required this.time,
    required this.days,
    required this.top,
    required this.genres,
    required this.first,
    required this.last,
    this.streak,
    this.marathon,
    this.months = const [],
    this.bestMonth,
  });

  final int year;

  /// Null = el año entero.
  final int? month;

  final int movies, episodes, series;

  /// Suma de lo visto.
  final Duration time;

  /// Días distintos con algo en pantalla.
  final int days;

  final List<AlmaTop> top;

  /// Nombre y cuántos títulos (una serie cuenta una vez).
  final List<(String, int)> genres;

  final AlmaVisto first, last;

  /// Solo si son dos días o más.
  final AlmaRacha? streak;

  /// Solo con tres episodios o más.
  final AlmaMaraton? marathon;

  /// Minutos de cada mes (12), solo en el año entero.
  final List<int> months;

  /// El mes (1–12) con más tiempo, solo en el año entero y si hay dos o más
  /// meses con algo.
  final int? bestMonth;
}

abstract final class AlmaAnios {
  /// Cuántos salen en «Lo más visto» y en géneros.
  static const int maxTop = 5, maxGenres = 3;

  /// Una posición mayor que esto es un dato roto.
  static const Duration _maxWatched = Duration(hours: 8);

  static DateTime _day(DateTime t) => DateTime.utc(t.year, t.month, t.day);

  /// Las filas que cuentan: vistas aquí de verdad.
  static Iterable<AlmaVisto> _valid(Iterable<AlmaVisto> rows) =>
      rows.where((r) => !r.byHand && r.title.trim().isNotEmpty);

  /// Los periodos con algo: año → sus meses (1–12), del más reciente al más
  /// antiguo.
  static Map<int, List<int>> periods(Iterable<AlmaVisto> rows) {
    final found = <int, Set<int>>{};
    for (final r in _valid(rows)) {
      (found[r.at.year] ??= {}).add(r.at.month);
    }
    final years = found.keys.toList()..sort((a, b) => b.compareTo(a));
    return {
      for (final y in years)
        y: found[y]!.toList()..sort((a, b) => b.compareTo(a)),
    };
  }

  /// El resumen de [year] (o de su mes [month]). Null si no hay nada.
  static AlmaAnio? resumen(Iterable<AlmaVisto> rows, int year, {int? month}) {
    final mine = [
      for (final r in _valid(rows))
        if (r.at.year == year && (month == null || r.at.month == month)) r,
    ]..sort((a, b) => a.at.compareTo(b.at));
    if (mine.isEmpty) return null;

    var time = Duration.zero;
    var movies = 0, episodes = 0;
    final byKey = <String, (String, Duration, int, bool)>{};
    final genres = <String, (String, Set<String>)>{};
    final days = <DateTime>{};
    final months = List<int>.filled(12, 0);
    final perDay = <(DateTime, String), (int, String)>{};
    for (final r in mine) {
      final seen = r.watched < Duration.zero
          ? Duration.zero
          : (r.watched > _maxWatched ? _maxWatched : r.watched);
      time += seen;
      r.serie ? episodes++ : movies++;
      final was = byKey[r.key];
      byKey[r.key] = (
        r.title,
        (was?.$2 ?? Duration.zero) + seen,
        (was?.$3 ?? 0) + 1,
        r.serie,
      );
      for (final g in r.genres) {
        final name = g.trim();
        if (name.isEmpty) continue;
        (genres[name.toLowerCase()] ??= (name, {})).$2.add(r.key);
      }
      final day = _day(r.at);
      days.add(day);
      months[r.at.month - 1] += seen.inMinutes;
      if (r.serie) {
        final was = perDay[(day, r.key)];
        perDay[(day, r.key)] = ((was?.$1 ?? 0) + 1, r.title);
      }
    }

    final top = [
      for (final e in byKey.values) AlmaTop(e.$1, e.$2, e.$3, serie: e.$4),
    ]..sort((a, b) {
        final t = b.time.compareTo(a.time);
        return t != 0 ? t : b.n.compareTo(a.n);
      });
    final genre = genres.values.toList()
      ..sort((a, b) {
        final n = b.$2.length.compareTo(a.$2.length);
        return n != 0 ? n : a.$1.compareTo(b.$1);
      });

    AlmaMaraton? marathon;
    for (final e in perDay.entries) {
      if (e.value.$1 >= 3 && e.value.$1 > (marathon?.n ?? 0)) {
        marathon = AlmaMaraton(e.key.$1, e.value.$1, e.value.$2);
      }
    }

    int? best;
    if (month == null && months.where((m) => m > 0).length >= 2) {
      best = 0;
      for (var i = 1; i < 12; i++) {
        if (months[i] > months[best!]) best = i;
      }
      best = best! + 1;
    }

    return AlmaAnio(
      year: year,
      month: month,
      movies: movies,
      episodes: episodes,
      series: byKey.values.where((e) => e.$4).length,
      time: time,
      days: days.length,
      top: top.take(maxTop).toList(),
      genres: [for (final g in genre.take(maxGenres)) (g.$1, g.$2.length)],
      first: mine.first,
      last: mine.last,
      streak: _streak(days),
      marathon: marathon,
      months: month == null ? months : const [],
      bestMonth: best,
    );
  }

  /// La racha más larga de días seguidos; la más reciente si empatan.
  static AlmaRacha? _streak(Set<DateTime> days) {
    if (days.length < 2) return null;
    final sorted = days.toList()..sort();
    AlmaRacha? best;
    var from = sorted.first, n = 1;
    void close(DateTime to) {
      if (n >= 2 && n >= (best?.days ?? 0)) best = AlmaRacha(n, from, to);
    }

    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i].difference(sorted[i - 1]).inDays == 1) {
        n++;
      } else {
        close(sorted[i - 1]);
        from = sorted[i];
        n = 1;
      }
    }
    close(sorted.last);
    return best;
  }
}
