import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/detail/detail_watch_state.dart';

/// Un episodio tal como lo pinta y reproduce la ficha, venga de Xtream o de M3U.
class EpisodeView {
  const EpisodeView({
    required this.id,
    required this.historyKey,
    required this.season,
    required this.number,
    required this.content,
    this.title,
    this.plot,
    this.image,
    this.duration,
    this.airDate,
    this.addedAt,
    this.rating,
  });

  final String id;

  /// Clave `streamId` con la que el reproductor guarda su progreso.
  final String historyKey;
  final int season;
  final int number;

  /// Título propio; null si el proveedor solo da el número.
  final String? title;
  final String? plot;
  final String? image;
  final Duration? duration;
  final DateTime? airDate;
  final DateTime? addedAt;
  final double? rating;

  /// Ítem listo para el reproductor y para descargar.
  final ContentItem content;

  bool get isSpecial => season == 0;

  EpisodeView merge({
    String? title,
    String? plot,
    String? image,
    Duration? duration,
    DateTime? airDate,
  }) => EpisodeView(
    id: id,
    historyKey: historyKey,
    season: season,
    number: number,
    content: content,
    title: this.title ?? title,
    plot: this.plot ?? plot,
    image: this.image ?? image,
    duration: this.duration ?? duration,
    airDate: this.airDate ?? airDate,
    addedAt: addedAt,
    rating: rating,
  );

  /// Añadido por el proveedor en los últimos 15 días.
  bool isNewAt(DateTime now) {
    final d = addedAt;
    if (d == null) return false;
    final days = now.difference(d).inDays;
    return days >= -2 && days <= 15;
  }
}

class SeasonView {
  const SeasonView({required this.number, required this.episodes});
  final int number;
  final List<EpisodeView> episodes;
  bool get isSpecials => number == 0;
}

/// Todo lo que la ficha sabe de una serie.
class SeriesDetail {
  SeriesDetail({
    required this.id,
    required this.name,
    String? query,
    required this.seasons,
    this.plot,
    this.cast,
    this.director,
    this.genre,
    this.releaseDate,
    this.rating,
    this.poster,
    this.backdrop,
    this.trailerKey,
    this.categoryId,
    this.episodeRunTime,
    this.tmdbId,
  }) : query = query ?? name;

  final String id;
  final String name;

  /// Con qué nombre se busca en TMDb.
  final String query;

  /// Ordenadas por número; los especiales (temporada 0), al final.
  final List<SeasonView> seasons;
  final String? plot;
  final String? cast;
  final String? director;
  final String? genre;
  final String? releaseDate;

  /// Sobre 10.
  final double? rating;
  final String? poster;
  final String? backdrop;
  final String? trailerKey;
  final String? categoryId;
  final int? episodeRunTime;
  final int? tmdbId;

  /// En orden de visionado.
  late final List<EpisodeView> episodes = [
    for (final s in seasons) ...s.episodes,
  ];
}

/// Agrupa y ordena: temporadas ascendentes, especiales al final, episodios por
/// número. Una fila repetida (mismo id) se cuenta una vez.
List<SeasonView> buildSeasons(Iterable<EpisodeView> episodes) {
  final bySeason = <int, List<EpisodeView>>{};
  final seen = <String>{};
  for (final e in episodes) {
    if (!seen.add(e.id)) continue;
    bySeason.putIfAbsent(e.season, () => []).add(e);
  }
  final numbers = bySeason.keys.toList()
    ..sort((a, b) {
      if (a == b) return 0;
      if (a == 0) return 1;
      if (b == 0) return -1;
      return a.compareTo(b);
    });
  return [
    for (final n in numbers)
      SeasonView(
        number: n,
        episodes: bySeason[n]!..sort((a, b) => a.number.compareTo(b.number)),
      ),
  ];
}

enum UpNextKind {
  /// Nada visto: «Empezar T1 E1».
  start,

  /// Un episodio a medias: «Continuar T2 E5 · 12 min restantes».
  resume,

  /// El último visto se terminó: «Siguiente episodio · T2 E6».
  next,

  /// No queda nada detrás del último visto, pero sí un hueco delante:
  /// «Pendiente · T1 E1».
  pending,

  /// Todo visto: «Volver a ver T1 E1».
  rewatch,
}

class UpNext {
  const UpNext(this.kind, this.episode);
  final UpNextKind kind;
  final EpisodeView episode;
}

/// El episodio que toca. Manda lo último que se vio, no el primer hueco: quien
/// va por la T3 no quiere que un capítulo saltado de la T1 le cambie el botón.
UpNext? resolveUpNext(
  List<EpisodeView> ordered,
  Map<String, WatchState> states,
) {
  if (ordered.isEmpty) return null;
  final regular = ordered.where((e) => !e.isSpecial).toList();
  final list = regular.isEmpty ? ordered : regular;

  WatchState stateOf(EpisodeView e) => states[e.historyKey] ?? WatchState.none;

  EpisodeView? last;
  DateTime? lastAt;
  for (final e in ordered) {
    final s = stateOf(e);
    if (s.status == WatchStatus.none || s.lastWatched == null) continue;
    // `!isBefore`: a igual fecha (marcado en bloque) gana el más avanzado.
    if (lastAt == null || !s.lastWatched!.isBefore(lastAt)) {
      last = e;
      lastAt = s.lastWatched;
    }
  }
  if (last == null) return UpNext(UpNextKind.start, list.first);

  final lastState = stateOf(last);
  if (lastState.canResume) return UpNext(UpNextKind.resume, last);

  final index = list.indexWhere((e) => e.id == last!.id);
  for (var i = index + 1; i < list.length; i++) {
    final s = stateOf(list[i]);
    if (s.canResume) return UpNext(UpNextKind.resume, list[i]);
    if (s.status != WatchStatus.watched) {
      return UpNext(UpNextKind.next, list[i]);
    }
  }
  // Nada pendiente detrás: el primer hueco de delante.
  for (final e in list) {
    final s = stateOf(e);
    if (s.canResume) return UpNext(UpNextKind.resume, e);
    if (s.status == WatchStatus.none) return UpNext(UpNextKind.pending, e);
  }
  // Todo visto. Quien la está viendo otra vez sigue por donde va; quien acaba de
  // terminarla vuelve al principio.
  return UpNext(
    UpNextKind.rewatch,
    index >= 0 && index + 1 < list.length ? list[index + 1] : list.first,
  );
}

/// Estados de todos los episodios a partir de las filas del historial.
Map<String, WatchState> episodeStates(
  Iterable<EpisodeView> episodes,
  Iterable<WatchHistory> rows,
) {
  final keys = {for (final e in episodes) e.historyKey};
  return {
    for (final h in rows)
      if (keys.contains(h.streamId)) h.streamId: WatchState.of(h),
  };
}

/// Tope de la cola que se entrega al reproductor: lee el historial de cada
/// elemento antes de abrir, así que una telenovela de 900 capítulos retrasaría
/// el arranque. Se conserva una ventana alrededor del elegido.
const int kMaxQueue = 200;
const int kQueueBefore = 40;

/// Cola de reproducción: los especiales van aparte, para que terminar la serie
/// no encadene con ellos ni un especial con la T1.
List<EpisodeView> playbackQueue(List<EpisodeView> ordered, EpisodeView chosen) {
  final same = ordered.where((e) => e.isSpecial == chosen.isSpecial).toList();
  if (same.length <= kMaxQueue) return same;
  final index = same.indexWhere((e) => e.id == chosen.id);
  final start = (index - kQueueBefore).clamp(0, same.length - kMaxQueue);
  return same.sublist(start, start + kMaxQueue);
}
