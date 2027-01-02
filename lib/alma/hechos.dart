/// «Detalles con alma», fichas: lo que se puede afirmar de una película o de
/// una serie con las filas del historial que la ficha ya cargó.
///
/// Cálculos puros ([AlmaHechos]) y la frase que toca ([AlmaFichas]): como
/// mucho UNA por ficha, o null. Nada de aquí consulta, espera ni recuerda.
library;

import 'package:flutter/foundation.dart';

import 'alma.dart';

/// Un episodio, en lo que cuenta para estas frases.
@immutable
class AlmaEp {
  const AlmaEp({
    required this.season,
    required this.number,
    required this.watched,
    this.left,
  });

  /// 0 = especiales: no cuentan para temporadas ni para «serie terminada».
  final int season;
  final int number;

  /// Visto hasta el final (aunque se esté viendo otra vez).
  final bool watched;

  /// Lo que queda por ver de él: su duración entera si no se ha empezado, el
  /// resto si está a medias. Null = no se sabe.
  final Duration? left;
}

/// Lo que falta de una temporada.
@immutable
class AlmaSeasonLeft {
  const AlmaSeasonLeft(this.n, this.total, {required this.complete});

  /// Episodios sin terminar.
  final int n;

  /// Suma de lo que queda. Null si de alguno no se sabe la duración.
  final Duration? total;

  /// Consta que la lista tiene la temporada entera: solo entonces verlos es
  /// «acabar la temporada».
  final bool complete;
}

abstract final class AlmaHechos {
  /// A partir de cuántos episodios pendientes ya no se dice nada.
  static const int maxLeft = 4;

  /// Por debajo de esto una duración no es de fiar.
  static const Duration minDuration = Duration(minutes: 1);

  static Iterable<AlmaEp> _regular(Iterable<AlmaEp> eps) =>
      eps.where((e) => e.season != 0);

  /// Lo que falta de la temporada [season]. Null si no falta nada, si faltan
  /// más de [maxLeft] o si son especiales. [known] son los números de episodio
  /// que constan para esa temporada (de datos ya cargados); sin ellos no se
  /// da la temporada de la lista por completa.
  static AlmaSeasonLeft? seasonLeft(
    Iterable<AlmaEp> eps,
    int season, {
    Set<int>? known,
  }) {
    if (season == 0) return null;
    final all = eps.where((e) => e.season == season).toList();
    final pending = all.where((e) => !e.watched).toList();
    if (pending.isEmpty || pending.length > maxLeft) return null;
    Duration? total = Duration.zero;
    for (final e in pending) {
      final left = e.left;
      if (left == null || left < minDuration) {
        total = null;
        break;
      }
      total = total! + left;
    }
    final have = {for (final e in all) e.number};
    return AlmaSeasonLeft(
      pending.length,
      total,
      complete: known != null && known.isNotEmpty && have.containsAll(known),
    );
  }

  /// Todos los episodios de la temporada [season] de la lista están vistos.
  static bool seasonDone(Iterable<AlmaEp> eps, int season) {
    final all = eps.where((e) => e.season == season);
    return all.isNotEmpty && all.every((e) => e.watched);
  }

  /// Todo lo que tiene la lista (sin contar especiales) está visto.
  static bool seriesDone(Iterable<AlmaEp> eps) {
    final all = _regular(eps);
    return all.isNotEmpty && all.every((e) => e.watched);
  }

  /// Si [next] abre una temporada sin empezar y la anterior de la lista está
  /// vista entera, el número de esa anterior. [eps] en orden de visionado.
  static int? seasonJustDone(Iterable<AlmaEp> eps, AlmaEp next) {
    if (next.season == 0 || next.watched) return null;
    final all = _regular(eps).toList();
    final mine = all.where((e) => e.season == next.season);
    if (mine.isEmpty ||
        mine.any((e) => e.watched || e.number < next.number)) {
      return null;
    }
    int? previous;
    for (final e in all) {
      if (e.season == next.season) break;
      previous = e.season;
    }
    if (previous == null || !seasonDone(all, previous)) return null;
    return previous;
  }

  /// «Marcar vista» guarda la posición exactamente igual a la duración: esa
  /// fecha es la del gesto, no la de haberla visto. Es la única pista que hay.
  static bool markedByHand(Duration? position, Duration? total) =>
      position != null && total != null && position == total;
}

/// La frase de la ficha. Orden: lo que solo pasa a veces (lo que falta de la
/// temporada, cuándo se dejó, lo terminado) antes que la hora de fin, que
/// está casi siempre y las taparía todas.
extension AlmaFichas on Alma {
  /// «Si empiezas ahora, termina a las 23:47» · «Si sigues ahora, termina…».
  /// Null sin duración de fiar.
  String? startEnds(Duration? left, {bool resume = false}) {
    if (left == null || left < AlmaHechos.minDuration) return null;
    final e = end(left);
    if (e == null) return null;
    final day = e.tomorrow ? 'tomorrow' : 'today';
    return resume
        ? loc.fic_alma_resume(day, e.time)
        : loc.fic_alma_start(day, e.time);
  }

  /// Ficha de película. [left] es lo que queda (la duración entera si no se
  /// ha empezado); [byHand], que [watchedAt] es de «Marcar vista».
  String? fichaPelicula({
    required bool watched,
    required bool resume,
    Duration? left,
    DateTime? lastWatched,
    DateTime? watchedAt,
    bool byHand = false,
  }) {
    if (resume) {
      return (lastWatched == null ? null : leftOff(lastWatched)) ??
          startEnds(left, resume: true);
    }
    if (watched) {
      return watchedAt == null || byHand ? null : seenAgo(watchedAt);
    }
    return startEnds(left);
  }

  /// Ficha de serie. [eps], todos los de la lista en orden de visionado;
  /// [next], el que ofrece el botón principal; [resume], que está a medias
  /// (y [lastWatched], cuándo se dejó); [known], los números de episodio que
  /// constan para la temporada de [next].
  String? fichaSerie({
    required List<AlmaEp> eps,
    required AlmaEp? next,
    required bool resume,
    DateTime? lastWatched,
    Set<int>? known,
  }) {
    if (next == null) return null;
    if (!resume && AlmaHechos.seriesDone(eps)) return loc.fic_alma_series_done;

    final left = AlmaHechos.seasonLeft(eps, next.season, known: known);
    // Con la temporada sin tocar, «te quedan 3» no dice nada.
    if (left != null &&
        (resume || eps.any((e) => e.season == next.season && e.watched))) {
      final time = left.total == null ? null : duration(left.total!);
      if (left.complete) {
        return time == null
            ? loc.fic_alma_season_left(left.n)
            : loc.fic_alma_season_left_time(left.n, time);
      }
      return time == null
          ? loc.fic_alma_list_left(left.n)
          : loc.fic_alma_list_left_time(left.n, time);
    }

    if (resume && lastWatched != null) {
      final text = leftOff(lastWatched);
      if (text != null) return text;
    }

    if (!resume) {
      final done = AlmaHechos.seasonJustDone(eps, next);
      if (done != null) return loc.fic_alma_season_done(done);
    }

    return startEnds(next.left, resume: resume);
  }
}
