/// «Detalles con alma», fichas: lo que se puede afirmar de una película o de
/// una serie con las filas del historial que la ficha ya cargó.
///
/// Cálculos puros ([AlmaHechos]) y la frase que toca ([AlmaFichas]): como
/// mucho UNA por ficha. Nada de aquí consulta, espera ni recuerda.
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
    this.byHand = false,
  });

  /// 0 = especiales: no forman temporada.
  final int season;
  final int number;

  /// Visto hasta el final (aunque se esté viendo otra vez).
  final bool watched;

  /// Lo que queda por ver de él: su duración entera si no se ha empezado, el
  /// resto si está a medias. Null = no se sabe.
  final Duration? left;

  /// Su fila tiene la pinta de «Marcar vista» ([AlmaHechos.markedByHand]).
  final bool byHand;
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

/// Lo que se sabe de una serie, ya decidido salvo lo que depende de la hora.
/// Se puede guardar entre pintados: no cambia mientras no cambien el
/// historial ni los episodios.
@immutable
class AlmaSerie {
  const AlmaSerie({
    this.listDone = false,
    this.seasonLeft,
    this.seasonDone,
    this.resume = false,
    this.lastWatched,
    this.nextLeft,
  });

  /// Todo lo que tiene la lista está visto y no se está viendo otra vez.
  final bool listDone;

  /// Quedan pocos de la temporada en curso.
  final AlmaSeasonLeft? seasonLeft;

  /// Temporada recién terminada (número), con la siguiente sin empezar.
  final int? seasonDone;

  /// El episodio que toca está a medias; [lastWatched], cuándo se dejó.
  final bool resume;
  final DateTime? lastWatched;

  /// Lo que queda del episodio que toca.
  final Duration? nextLeft;
}

abstract final class AlmaHechos {
  /// A partir de cuántos episodios pendientes ya no se dice nada.
  static const int maxLeft = 4;

  /// Por debajo de esto una duración no es de fiar.
  static const Duration minDuration = Duration(minutes: 1);

  /// Cuántas veces se ha calculado [serie] (las pruebas vigilan que la ficha
  /// no lo repita en cada pintado).
  @visibleForTesting
  static int debugSerieRuns = 0;

  /// Una fila por episodio: el mismo número repetido (dos versiones del mismo
  /// capítulo) cuenta una vez; visto si lo está alguna de sus copias.
  static List<AlmaEp> unique(Iterable<AlmaEp> eps) {
    final seen = <(int, int), int>{};
    final out = <AlmaEp>[];
    for (final e in eps) {
      final at = seen[(e.season, e.number)];
      if (at == null) {
        seen[(e.season, e.number)] = out.length;
        out.add(e);
      } else if (e.watched && !out[at].watched) {
        out[at] = e;
      }
    }
    return out;
  }

  static bool _covers(Iterable<AlmaEp> season, Set<int>? known) {
    if (known == null || known.isEmpty) return false;
    return {for (final e in season) e.number}.containsAll(known);
  }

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
    final all = unique(eps.where((e) => e.season == season));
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
    return AlmaSeasonLeft(pending.length, total, complete: _covers(all, known));
  }

  /// Todos los episodios de la temporada [season] de la lista están vistos.
  static bool seasonDone(Iterable<AlmaEp> eps, int season) {
    final all = unique(eps.where((e) => e.season == season));
    return all.isNotEmpty && all.every((e) => e.watched);
  }

  /// Todo lo que tiene la lista está visto, especiales incluidos: la frase
  /// dice «todo».
  static bool listDone(Iterable<AlmaEp> eps) {
    final all = unique(eps);
    return all.isNotEmpty && all.every((e) => e.watched);
  }

  /// Si [next] abre una temporada sin empezar y la anterior de la lista está
  /// vista entera, el número de esa anterior. [eps] en orden de visionado.
  ///
  /// Solo si [knownOf] confirma que la lista tiene esa temporada entera, y no
  /// cuando se marcó vista en bloque (dos o más filas con la pinta de «Marcar
  /// vista»): entonces no se «terminó» nada.
  static int? seasonJustDone(
    Iterable<AlmaEp> eps,
    AlmaEp next, {
    Set<int>? Function(int season)? knownOf,
  }) {
    if (next.season == 0 || next.watched) return null;
    final all = unique(eps.where((e) => e.season != 0));
    final mine = all.where((e) => e.season == next.season);
    if (mine.isEmpty || mine.any((e) => e.watched || e.number < next.number)) {
      return null;
    }
    int? previous;
    for (final e in all) {
      if (e.season == next.season) break;
      previous = e.season;
    }
    if (previous == null) return null;
    final before = all.where((e) => e.season == previous).toList();
    if (!before.every((e) => e.watched)) return null;
    if (!_covers(before, knownOf?.call(previous))) return null;
    if (before.where((e) => e.byHand).length >= 2) return null;
    return previous;
  }

  /// «Marcar vista» guarda la posición exactamente igual a la duración: esa
  /// fecha es la del gesto, no la de haberla visto. Es la única pista que
  /// hay, y se pierde en cuanto se vuelve a abrir el título.
  static bool markedByHand(Duration? position, Duration? total) =>
      position != null && total != null && position == total;

  /// Lo que se puede decir de una serie. [eps], todos los de la lista en
  /// orden de visionado; [next], el que ofrece el botón principal; [resume],
  /// que está a medias (y [lastWatched], cuándo se dejó); [knownOf], los
  /// números de episodio que constan para una temporada (datos ya cargados).
  static AlmaSerie? serie({
    required List<AlmaEp> eps,
    required AlmaEp? next,
    required bool resume,
    DateTime? lastWatched,
    Set<int>? Function(int season)? knownOf,
  }) {
    debugSerieRuns++;
    if (next == null) return null;
    if (!resume && listDone(eps)) return const AlmaSerie(listDone: true);

    AlmaSeasonLeft? left = seasonLeft(
      eps,
      next.season,
      known: knownOf?.call(next.season),
    );
    // Con la temporada sin tocar, «te quedan 3» no dice nada.
    if (left != null &&
        !resume &&
        !eps.any((e) => e.season == next.season && e.watched)) {
      left = null;
    }
    return AlmaSerie(
      seasonLeft: left,
      seasonDone: left != null || resume
          ? null
          : seasonJustDone(eps, next, knownOf: knownOf),
      resume: resume,
      lastWatched: resume ? lastWatched : null,
      nextLeft: next.left,
    );
  }
}

/// La frase de la ficha, de la más completa a la más corta: quien pinta se
/// queda con la primera que le quepa. Lista vacía = nada que decir.
///
/// La hora de fin no se tapa: acompaña a «Lo dejaste…» y a «Marcada como
/// vista…», y si no caben las dos, queda ella.
extension AlmaFichas on Alma {
  /// «Si empiezas ahora, termina a las 23:47» · «Si sigues ahora, termina…».
  /// Null sin duración de fiar.
  String? startEnds(Duration? left, {bool resume = false}) {
    final e = _end(left);
    if (e == null) return null;
    return resume
        ? loc.fic_alma_resume(_day(e), e.form, e.time)
        : loc.fic_alma_start(_day(e), e.form, e.time);
  }

  static String _day(AlmaEnd e) => e.tomorrow ? 'tomorrow' : 'today';

  bool get _titulos => Alma.permite(AlmaPieza.titulo);

  AlmaEnd? _end(Duration? left) =>
      left == null || left < AlmaHechos.minDuration ? null : end(left);

  /// «Marcada como vista hace un año». No dice «la viste»: la fecha es la de
  /// la última vez que quedó como vista, fuera viéndola o marcándola.
  String? markedAgo(DateTime watchedAt) {
    final a = ago(watchedAt);
    return a == null ? null : loc.fic_alma_marked(a.unit.name, a.n);
  }

  /// «Lo dejaste el martes por la noche · termina a las 23:10», y detrás la
  /// hora sola. Sin hora que dar, «Lo dejaste…» a secas.
  List<String> _resume(DateTime? lastWatched, Duration? left) {
    final ago = lastWatched == null ? null : leftOff(lastWatched);
    final e = _end(left);
    return [
      if (ago != null && e != null)
        loc.fic_alma_left_ends(ago, _day(e), e.form, e.time),
      if (e != null) startEnds(left, resume: true)!,
      if (ago != null && e == null) ago,
    ];
  }

  /// Ficha de película. [left] es lo que queda (la duración entera si no se
  /// está a medias); [byHand], que [watchedAt] es de «Marcar vista».
  List<String> fichaPelicula({
    required bool watched,
    required bool resume,
    Duration? left,
    DateTime? lastWatched,
    DateTime? watchedAt,
    bool byHand = false,
  }) {
    if (resume) return _resume(lastWatched, left);
    final ends = startEnds(left);
    final e = _end(left);
    final wink = Alma.permite(AlmaPieza.sorpresa);
    if (!watched) {
      // Sorpresa: de madrugada, la hora de fin llega con un guiño delante.
      final owl =
          wink && e != null && !e.tomorrow && AlmaSorpresas.owlHour(now());
      return [
        if (owl)
          loc.fic_alma_seen_ends(loc.sor_owl_session, _day(e), e.form, e.time),
        ?ends,
      ];
    }
    // Sorpresa: el día en que se cumplen años de haberla visto.
    final years = watchedAt == null || byHand || !wink
        ? 0
        : AlmaSorpresas.anniversary(watchedAt.toLocal(), now());
    final seen = watchedAt == null || byHand || !_titulos
        ? null
        : years > 0
            ? loc.sor_anniversary('${watchedAt.toLocal().year}')
            : markedAgo(watchedAt);
    return [
      if (seen != null && e != null)
        loc.fic_alma_seen_ends(seen, _day(e), e.form, e.time),
      ?ends,
      if (seen != null && ends == null) seen,
    ];
  }

  /// Ficha de serie, a partir de [AlmaHechos.serie].
  List<String> fichaSerie(AlmaSerie? s) {
    if (s == null) return const [];
    // Con la app cerrada solo queda la hora.
    if (!_titulos) return [?startEnds(s.nextLeft, resume: s.resume)];
    if (s.listDone) return [loc.fic_alma_series_done];
    final left = s.seasonLeft;
    if (left != null) {
      final time = left.total == null ? null : duration(left.total!);
      return left.complete
          ? [
              if (time != null) loc.fic_alma_season_left_time(left.n, time),
              loc.fic_alma_season_left(left.n),
            ]
          : [
              if (time != null) loc.fic_alma_list_left_time(left.n, time),
              loc.fic_alma_list_left(left.n),
            ];
    }
    if (s.resume) return _resume(s.lastWatched, s.nextLeft);
    final done = s.seasonDone;
    if (done != null) return [loc.fic_alma_season_done(done)];
    return [?startEnds(s.nextLeft)];
  }
}
