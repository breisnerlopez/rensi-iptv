/// «Tu año»: el resumen de un año (o de un mes) hecho solo con las filas del
/// historial de este aparato.
///
/// Cálculos puros sobre [AlmaVisto]: nada de aquí consulta, espera, recuerda
/// ni mira el reloj. Quien carga las filas (y les aplica `AlmaPrivacy`) es
/// `lib/services/alma_recuerdos.dart`; quien las pinta,
/// `lib/screens/alma/tu_anio_screen.dart`.
///
/// **Lo que el historial sabe y lo que no.** Hay UNA fila por película y una
/// por episodio, con la última vez que se puso, hasta dónde se llegó, cuánto
/// dura y cuándo se terminó. No hay registro de sesiones. Por eso aquí solo
/// se cuenta lo TERMINADO con fecha apuntada, en esa fecha (si se termina otra
/// vez, cambia de fecha: lo dice la pantalla junto a las cifras), y no hay
/// rachas, ni días con algo, ni «lo más visto» por tiempo: serían inventados.
/// Lo que se marcó visto a mano no entra (su fecha es la del gesto).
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
    this.finishedAt,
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

  /// Lo que dura; cero si no se sabe (entonces no suma).
  final Duration watched;

  /// Cuándo se terminó (hora local); null si no se ha terminado o si la base
  /// no lo apuntó (filas anteriores al esquema 20: no se fechan por su última
  /// vez, que puede ser de otro día).
  final DateTime? finishedAt;

  /// Cuándo se terminó: lo que «Tu año» cuenta y fecha.
  DateTime? get done => finishedAt;

  /// Tiene la pinta de «Marcar vista»: no se vio aquí.
  final bool byHand;

  final List<String> genres;
}

/// Una serie y cuántos episodios suyos se terminaron en el periodo.
@immutable
class AlmaTop {
  const AlmaTop(this.title, this.n);
  final String title;
  final int n;
}

/// El día con más episodios de una misma serie.
@immutable
class AlmaMaraton {
  const AlmaMaraton(this.day, this.n, this.title);
  final DateTime day;
  final int n;
  final String title;
}

/// El resumen de un periodo: lo que se terminó en él.
@immutable
class AlmaAnio {
  const AlmaAnio({
    required this.year,
    this.month,
    required this.movies,
    required this.episodes,
    required this.series,
    required this.time,
    required this.top,
    required this.genres,
    required this.last,
    required this.lastAt,
    this.marathon,
    this.months = const [],
    this.bestMonth,
  });

  final int year;

  /// Null = el año entero.
  final int? month;

  /// Películas y episodios terminados, y de cuántas series son.
  final int movies, episodes, series;

  /// Lo que duran, sumado.
  final Duration time;

  /// Las series con más episodios terminados.
  final List<AlmaTop> top;

  /// Nombre y cuántos títulos (una serie cuenta una vez).
  final List<(String, int)> genres;

  /// Lo último que se terminó, y cuándo.
  final AlmaVisto last;
  final DateTime lastAt;

  /// Solo con tres episodios o más.
  final AlmaMaraton? marathon;

  /// Títulos terminados en cada mes (12), solo en el año entero.
  final List<int> months;

  /// El mes (1–12) con más títulos, solo en el año entero y si hay dos o más
  /// meses con algo.
  final int? bestMonth;
}

abstract final class AlmaAnios {
  /// Cuántas series y géneros se enseñan.
  static const int maxTop = 5, maxGenres = 3;

  /// Ninguna fila suma más que esto (una duración disparatada no infla).
  static const Duration _maxWatched = Duration(hours: 8);

  static DateTime _day(DateTime t) => DateTime.utc(t.year, t.month, t.day);

  /// Las filas que cuentan, con su fecha: terminadas aquí de verdad.
  static Iterable<(AlmaVisto, DateTime)> _valid(
      Iterable<AlmaVisto> rows) sync* {
    for (final r in rows) {
      final done = r.done;
      if (done != null && !r.byHand && r.title.trim().isNotEmpty) {
        yield (r, done);
      }
    }
  }

  /// Cuántas películas y episodios terminados hay en total.
  static int terminados(Iterable<AlmaVisto> rows) => _valid(rows).length;

  /// Los periodos con algo: año → sus meses (1–12), del más reciente al más
  /// antiguo.
  static Map<int, List<int>> periods(Iterable<AlmaVisto> rows) {
    final found = <int, Set<int>>{};
    for (final (_, at) in _valid(rows)) {
      (found[at.year] ??= {}).add(at.month);
    }
    final years = found.keys.toList()..sort((a, b) => b.compareTo(a));
    return {
      for (final y in years)
        y: found[y]!.toList()..sort((a, b) => b.compareTo(a)),
    };
  }

  /// El resumen de [year] (o de su mes [month]). Null si no hay nada.
  static AlmaAnio? resumen(Iterable<AlmaVisto> rows, int year, {int? month}) {
    var time = Duration.zero;
    var movies = 0, episodes = 0;
    (AlmaVisto, DateTime)? last;
    final series = <String, (String, int)>{};
    final genres = <String, (String, Set<String>)>{};
    final months = List<int>.filled(12, 0);
    final perDay = <(DateTime, String), int>{};
    for (final v in _valid(rows)) {
      final (r, at) = v;
      if (at.year != year || (month != null && at.month != month)) continue;
      if (last == null || at.isAfter(last.$2)) last = v;
      time += r.watched < Duration.zero
          ? Duration.zero
          : (r.watched > _maxWatched ? _maxWatched : r.watched);
      months[at.month - 1]++;
      for (final g in r.genres) {
        final name = g.trim();
        if (name.isEmpty) continue;
        (genres[name.toLowerCase()] ??= (name, {})).$2.add(r.key);
      }
      if (!r.serie) {
        movies++;
        continue;
      }
      episodes++;
      series[r.key] = (r.title, (series[r.key]?.$2 ?? 0) + 1);
      final day = (_day(at), r.key);
      perDay[day] = (perDay[day] ?? 0) + 1;
    }
    if (last == null) return null;

    final top = [for (final e in series.values) AlmaTop(e.$1, e.$2)]
      ..sort((a, b) {
        final n = b.n.compareTo(a.n);
        return n != 0 ? n : a.title.compareTo(b.title);
      });
    final genre = genres.values.toList()
      ..sort((a, b) {
        final n = b.$2.length.compareTo(a.$2.length);
        return n != 0 ? n : a.$1.compareTo(b.$1);
      });

    // El día con más episodios terminados de una misma serie: cada episodio
    // es una fila con su fecha, así que es cierto (como mínimo).
    AlmaMaraton? marathon;
    for (final e in perDay.entries) {
      if (e.value >= 3 && e.value > (marathon?.n ?? 0)) {
        marathon = AlmaMaraton(e.key.$1, e.value, series[e.key.$2]!.$1);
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
      series: series.length,
      time: time,
      top: top.take(maxTop).toList(),
      genres: [for (final g in genre.take(maxGenres)) (g.$1, g.$2.length)],
      last: last.$1,
      lastAt: last.$2,
      marathon: marathon,
      months: month == null ? months : const [],
      bestMonth: best,
    );
  }
}
