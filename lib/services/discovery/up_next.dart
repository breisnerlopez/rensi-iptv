import 'discovery_models.dart';

/// Qué toca ver de una serie, sin tocar base ni red.
///
/// Regla de fusión con Trakt (la aplica `DiscoveryLibrary` antes de llegar aquí):
/// 1. De cada episodio se juntan todas las noticias —una por fuente en la que se
///    haya visto y la de Trakt— y gana la MÁS RECIENTE; a la vez, la más
///    avanzada ([EpisodeEvidence.merge]).
/// 2. Lo que la sincronización de Trakt ya volcó al historial de este aparato
///    (`TraktStore.applied`) no se vuelve a contar: si la fila ya no está, es que
///    el usuario la borró, y manda él.
/// 3. Trakt puede decir hasta dónde llegó el usuario, nunca qué episodio existe:
///    solo se propone lo que hay en sus fuentes.
///
/// Regla de elección (la de la ficha, para no contradecirla):
/// - Manda lo ÚLTIMO que se vio, no el primer hueco: un capítulo saltado de la T1
///   no estorba a quien va por la T3.
/// - Si quedó a medias, ese mismo. Si se terminó, el primero sin ver que venga
///   detrás, cruzando de temporada. Si no hay ninguno, la serie está al día y no
///   se propone nada.
/// - Los especiales (temporada 0) no se encadenan: nunca son «el siguiente», y
///   ver uno no cambia por dónde se iba.
class UpNextRule {
  static const _together = Duration(minutes: 1);

  /// Si lo siguiente ya se había visto, tiene que ser de bastante antes para
  /// entender que la está viendo otra vez y no que la vio salteada.
  static const _rewatchGap = Duration(hours: 12);

  /// Lo añadido por el proveedor en estos días lleva la insignia «Nuevo».
  static const newFor = Duration(days: 15);

  static UpNextItem? decide(SeriesWork work, {required DateTime now}) {
    final seen = [
      for (final e in work.states.entries)
        if (e.value.status != EpisodeStatus.none) e,
    ];
    if (seen.isEmpty) {
      final at = work.unnumberedAt;
      return at == null
          ? null
          : UpNextItem(
              kind: UpNextAction.open,
              work: work,
              version: work.main,
              lastActivity: at,
            );
    }
    final latest = seen
        .map((e) => e.value.at)
        .reduce((a, b) => a.isAfter(b) ? a : b);

    var last = _last(seen)!;
    if (last.key.$1 == 0 && last.value.status == EpisodeStatus.watched) {
      final regular = [for (final e in seen) if (e.key.$1 != 0) e];
      if (regular.isEmpty) {
        // Solo ha visto especiales: la serie empieza por el principio.
        return _firstOf(work, latest, now);
      }
      last = _last(regular)!;
    }

    UpNextItem item(
      UpNextAction kind,
      SourceEpisode e, {
      EpisodeEvidence? state,
    }) =>
        UpNextItem(
          kind: kind,
          work: work,
          version: e.version,
          episode: e,
          last: last.key,
          state: state,
          lastActivity: latest,
          remaining: _remaining(work, e),
          isNew: _isNew(e, now),
        );

    // Ninguna copia tiene sus episodios descargados.
    if (work.episodes.values.every((l) => l.isEmpty)) {
      return UpNextItem(
        kind: UpNextAction.open,
        work: work,
        version: work.main,
        last: last.key,
        state: last.value.status == EpisodeStatus.inProgress ? last.value : null,
        lastActivity: latest,
      );
    }

    final versions = _preferred(work, last.value.versionKey);
    if (last.value.status == EpisodeStatus.inProgress) {
      for (final v in versions) {
        final e = _find(work, v, last.key);
        if (e != null) return item(UpNextAction.resume, e, state: last.value);
      }
      // A medias en otro aparato y aquí no está: saltar al siguiente sería
      // destriparle lo que le falta por ver.
      return null;
    }

    final consistent = _consistent(work, versions, last.key);
    SourceEpisode? best;
    for (final v in consistent) {
      final e = _regular(work, v)
          .where((e) => compareEpisodes(e.key, last.key) > 0)
          .where((e) => _status(work, e.key) != EpisodeStatus.watched)
          .firstOrNull;
      // En empate se queda la fuente que venía usando.
      if (e != null &&
          (best == null || compareEpisodes(e.key, best.key) < 0)) {
        best = e;
      }
    }
    if (best != null) {
      final s = work.states[best.key];
      return s?.status == EpisodeStatus.inProgress
          ? item(UpNextAction.resume, best, state: s)
          : item(UpNextAction.next, best);
    }
    // Todo lo de detrás está visto. ¿La está viendo otra vez?
    for (final v in consistent) {
      final e = _regular(work, v)
          .where((e) => compareEpisodes(e.key, last.key) > 0)
          .firstOrNull;
      final before = e == null ? null : work.states[e.key]?.at;
      if (before != null && last.value.at.difference(before) > _rewatchGap) {
        return item(UpNextAction.rewatch, e!);
      }
    }
    return null;
  }

  static UpNextItem? _firstOf(SeriesWork work, DateTime at, DateTime now) {
    for (final v in work.versions) {
      final e = _regular(work, v).firstOrNull;
      if (e == null) continue;
      return UpNextItem(
        kind: UpNextAction.next,
        work: work,
        version: v,
        episode: e,
        lastActivity: at,
        remaining: _remaining(work, e),
        isNew: _isNew(e, now),
      );
    }
    return null;
  }

  /// Lo último visto. A la vez (una temporada marcada de golpe), el más
  /// avanzado.
  static MapEntry<EpisodeKey, EpisodeEvidence>? _last(
    List<MapEntry<EpisodeKey, EpisodeEvidence>> seen,
  ) {
    if (seen.isEmpty) return null;
    final top =
        seen.map((e) => e.value.at).reduce((a, b) => a.isAfter(b) ? a : b);
    return seen
        .where((e) => top.difference(e.value.at) < _together)
        .reduce((a, b) => compareEpisodes(a.key, b.key) >= 0 ? a : b);
  }

  static EpisodeStatus _status(SeriesWork w, EpisodeKey k) =>
      w.states[k]?.status ?? EpisodeStatus.none;

  static List<SourceEpisode> _all(SeriesWork w, SeriesVersion v) =>
      w.episodes[v.key] ?? const [];

  static Iterable<SourceEpisode> _regular(SeriesWork w, SeriesVersion v) =>
      _all(w, v).where((e) => e.season != 0);

  static SourceEpisode? _find(SeriesWork w, SeriesVersion v, EpisodeKey k) =>
      _all(w, v).where((e) => e.key == k).firstOrNull;

  /// Primero la fuente en la que se vio lo último: mismo idioma y calidad.
  static List<SeriesVersion> _preferred(SeriesWork w, String? used) => [
        for (final v in w.versions) if (v.key == used) v,
        for (final v in w.versions) if (v.key != used) v,
      ];

  /// Copias cuya numeración encaja con la que se está siguiendo. Si una parte la
  /// serie en temporadas y otra la numera de corrido, su «T2 E1» es un episodio
  /// ya visto: solo vale la copia que tiene el último que se vio. Si no lo tiene
  /// ninguna (se vio en otro sitio), valen todas.
  static List<SeriesVersion> _consistent(
    SeriesWork w,
    List<SeriesVersion> versions,
    EpisodeKey last,
  ) {
    final same = [
      for (final v in versions) if (_find(w, v, last) != null) v,
    ];
    return same.isEmpty ? versions : same;
  }

  static int _remaining(SeriesWork w, SourceEpisode e) =>
      _regular(w, e.version)
          .where((o) =>
              compareEpisodes(o.key, e.key) > 0 &&
              _status(w, o.key) != EpisodeStatus.watched)
          .length;

  static bool _isNew(SourceEpisode e, DateTime now) {
    final at = e.addedAt;
    if (at == null || at <= 0) return false;
    final age =
        now.difference(DateTime.fromMillisecondsSinceEpoch(at * 1000));
    return age < newFor && age > const Duration(days: -2);
  }
}
