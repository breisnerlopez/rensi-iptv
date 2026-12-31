import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';

/// Un episodio dentro de una serie: temporada y número. La temporada 0 son los
/// especiales.
typedef EpisodeKey = (int season, int number);

int compareEpisodes(EpisodeKey a, EpisodeKey b) =>
    a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2);

/// Una serie tal como la tiene UNA fuente. La misma obra puede estar varias
/// veces: en otra lista, en otro idioma o en otra calidad.
@immutable
class SeriesVersion {
  const SeriesVersion({
    required this.playlist,
    required this.id,
    required this.name,
    required this.title,
    required this.sortName,
    this.year,
    this.quality,
    this.lang,
    this.cover,
    this.backdrop,
    this.categoryId,
    this.tmdb,
    this.updatedAt,
  });

  final Playlist playlist;
  final String id;

  /// Nombre del proveedor y título sin adornos.
  final String name, title;

  /// Clave de orden del catálogo: identifica la obra cuando no hay id de TMDb.
  final String sortName;
  final int? year;
  final String? quality, lang, cover, backdrop, categoryId;

  /// Id de TMDb que vale de verdad: el elegido por el usuario, el del proveedor
  /// o el emparejado por título.
  final int? tmdb;

  /// Segundos: última vez que el proveedor dice haber tocado la serie.
  final int? updatedAt;

  bool get isM3u => playlist.type == PlaylistType.m3u;
  String get key => '${playlist.id}|$id';

  /// «4K LAT»: lo que la distingue de otras copias. Null si nada.
  String? get label {
    final parts = [
      if (quality != null && quality!.isNotEmpty) quality!,
      if (lang != null && lang!.isNotEmpty) lang!,
    ];
    return parts.isEmpty ? null : parts.join(' ');
  }

  /// ¿Son la misma obra? Con dos ids de TMDb mandan los ids; si falta alguno,
  /// título de orden igual y años que no se contradigan (±1: el proveedor y
  /// TMDb discrepan a menudo en el año de estreno).
  bool sameWork(SeriesVersion o) {
    if (tmdb != null && o.tmdb != null) return tmdb == o.tmdb;
    if (sortName.isEmpty || sortName != o.sortName) return false;
    return year == null || o.year == null || (year! - o.year!).abs() <= 1;
  }
}

/// Un episodio que EXISTE en una fuente del usuario.
@immutable
class SourceEpisode {
  const SourceEpisode({
    required this.version,
    required this.streamId,
    required this.season,
    required this.number,
    required this.title,
    this.image,
    this.duration,
    this.addedAt,
  });

  final SeriesVersion version;

  /// Clave con la que el reproductor guarda su avance.
  final String streamId;
  final int season, number;
  final String title;
  final String? image;
  final Duration? duration;

  /// Segundos.
  final int? addedAt;

  EpisodeKey get key => (season, number);
}

enum EpisodeStatus { none, inProgress, watched }

enum EvidenceOrigin { local, trakt }

/// Lo que se sabe de un episodio por UNA vía: el historial de este aparato en
/// una fuente, o Trakt.
@immutable
class EpisodeEvidence {
  const EpisodeEvidence({
    required this.status,
    required this.at,
    this.position = Duration.zero,
    this.total = Duration.zero,
    double? fraction,
    this.origin = EvidenceOrigin.local,
    this.versionKey,
  }) : _fraction = fraction;

  /// Umbrales de toda la app: empezado desde 30 s o el 2 %; visto desde el 95 %
  /// o, pasada la mitad, con menos de un minuto por delante. Son los de la ficha
  /// (`WatchState`): el Inicio y la ficha no deben proponer episodios distintos.
  factory EpisodeEvidence.local({
    required Duration position,
    required Duration total,
    required DateTime at,
    String? versionKey,
  }) {
    final f = total.inMilliseconds <= 0
        ? 0.0
        : position.inMilliseconds / total.inMilliseconds;
    final EpisodeStatus status;
    if (total > Duration.zero &&
        (f >= 0.95 || (f >= 0.5 && (total - position).inSeconds < 60))) {
      status = EpisodeStatus.watched;
    } else if (position.inSeconds >= 30 || f > 0.02) {
      status = EpisodeStatus.inProgress;
    } else {
      status = EpisodeStatus.none;
    }
    return EpisodeEvidence(
      status: status,
      at: at,
      position: position,
      total: total,
      versionKey: versionKey,
    );
  }

  final EpisodeStatus status;
  final DateTime at;
  final Duration position, total;
  final double? _fraction;
  final EvidenceOrigin origin;

  /// Fuente de la que sale; null si es de Trakt.
  final String? versionKey;

  double get fraction =>
      _fraction ??
      (total.inMilliseconds <= 0
          ? 0
          : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0));

  /// Fusión de dos noticias del MISMO episodio (dos fuentes, o este aparato y
  /// Trakt). Gana la más reciente; si son «a la vez» (Trakt redondea al minuto),
  /// la más avanzada. Lo abierto sin querer no cuenta frente a nada.
  ///
  /// Es la regla de `mergeTraktTitle` vista desde quien solo lee: un visto nunca
  /// se pierde salvo que después se haya vuelto a empezar el episodio.
  static EpisodeEvidence merge(EpisodeEvidence a, EpisodeEvidence b) {
    if (a.status == EpisodeStatus.none) {
      return b.status == EpisodeStatus.none && !b.at.isAfter(a.at) ? a : b;
    }
    if (b.status == EpisodeStatus.none) return a;
    final gap = a.at.difference(b.at);
    if (gap.abs() >= const Duration(minutes: 1)) return gap.isNegative ? b : a;
    if (a.status != b.status) {
      return a.status == EpisodeStatus.watched ? a : b;
    }
    if (a.fraction != b.fraction) return a.fraction > b.fraction ? a : b;
    // Empate total: la local, que sabe en qué fuente se vio.
    return a.origin == EvidenceOrigin.local ? a : b;
  }
}

/// Una obra con todas sus copias visibles y lo que se sabe de cada episodio.
class SeriesWork {
  SeriesWork({
    required this.versions,
    required this.episodes,
    required this.states,
    this.unnumberedAt,
  });

  /// Se vio algo de la serie, pero no se sabe qué episodio era.
  final DateTime? unnumberedAt;

  /// La primera es la que se usó por última vez (o la de la lista activa).
  final List<SeriesVersion> versions;

  /// Por [SeriesVersion.key], en orden de visionado. Falta la que nunca se
  /// abrió: el panel solo da los episodios al entrar en la ficha.
  final Map<String, List<SourceEpisode>> episodes;
  final Map<EpisodeKey, EpisodeEvidence> states;

  SeriesVersion get main => versions.first;

  /// Todas las formas de nombrar la obra. Sirven para recordar decisiones del
  /// usuario aunque la lista se vuelva a descargar o se aprenda su id de TMDb.
  late final Set<String> keys = {
    for (final v in versions) ...keysOf(v),
  };

  static Iterable<String> keysOf(SeriesVersion v) => [
        if (v.tmdb != null) 't:${v.tmdb}',
        if (v.sortName.isNotEmpty) 'n:${v.sortName}:${v.year ?? ''}',
      ];
}

enum UpNextAction {
  /// Se quedó a medias.
  resume,

  /// El siguiente al último visto.
  next,

  /// La está viendo otra vez: el siguiente ya lo vio hace tiempo.
  rewatch,

  /// Se sabe que la sigue, pero sus episodios aún no se han descargado en este
  /// aparato: se abre la ficha, que los pide.
  open,
}

/// Una tarjeta de «Siguiente por ver».
@immutable
class UpNextItem {
  const UpNextItem({
    required this.kind,
    required this.work,
    required this.version,
    required this.lastActivity,
    this.episode,
    this.last,
    this.state,
    this.remaining = 0,
    this.isNew = false,
  });

  final UpNextAction kind;
  final SeriesWork work;

  /// Fuente de la que se va a reproducir.
  final SeriesVersion version;

  /// Null solo en [UpNextAction.open].
  final SourceEpisode? episode;

  /// Último episodio visto, si se conoce su número.
  final EpisodeKey? last;

  /// Avance de [episode] cuando está a medias.
  final EpisodeEvidence? state;
  final DateTime lastActivity;

  /// Episodios sin ver después de este en la misma fuente.
  final int remaining;

  /// Añadido hace poco.
  final bool isNew;

  String get title => version.title;

  /// Estable aunque se pase al episodio siguiente: el foco no debe saltar.
  String get id => 'work:${work.keys.firstOrNull ?? version.key}';

  /// Carátula apaisada si la hay.
  String? get image =>
      _filled(episode?.image) ?? _filled(version.backdrop) ?? cover;
  String? get cover => _filled(version.cover);

  double? get progress =>
      kind == UpNextAction.resume && state != null ? state!.fraction : null;

  bool isFrom(Playlist? active) => version.playlist.id == active?.id;

  /// Lo que entiende el camino normal de reanudar de la app.
  WatchHistory? toWatchHistory() {
    final e = episode;
    if (e == null) return null;
    final total = e.duration ?? state?.total;
    return WatchHistory(
      playlistId: version.playlist.id,
      contentType: ContentType.series,
      streamId: e.streamId,
      seriesId: version.id,
      title: e.title.isEmpty ? version.title : e.title,
      imagePath: image,
      watchDuration: kind == UpNextAction.resume ? resumePosition : null,
      totalDuration: total,
      lastWatched: state?.at ?? lastActivity,
    );
  }

  /// Dónde seguir. Trakt solo da un porcentaje: se aplica a la duración.
  Duration? get resumePosition {
    final s = state;
    if (kind != UpNextAction.resume || s == null) return null;
    if (s.position > Duration.zero) return s.position;
    final total = episode?.duration;
    return total == null ? null : total * s.fraction;
  }

  static String? _filled(String? s) => s == null || s.isEmpty ? null : s;
}

/// Una serie que el usuario sigue y a la que le ha llegado algo.
@immutable
class NewEpisodesItem {
  const NewEpisodesItem({
    required this.work,
    required this.version,
    required this.episodes,
    required this.detectedAt,
    this.known,
  });

  final SeriesWork work;
  final SeriesVersion version;

  /// En orden. Vacía si el proveedor solo avisa de que la serie cambió: los
  /// episodios se sabrán al abrirla.
  final List<EpisodeKey> episodes;

  /// El primero de [episodes], si está en [version].
  final SourceEpisode? known;
  final DateTime detectedAt;

  String get title => version.title;
  String get id => 'new:${work.keys.firstOrNull ?? version.key}';
  String? get image =>
      UpNextItem._filled(known?.image) ??
      UpNextItem._filled(version.backdrop) ??
      UpNextItem._filled(version.cover);
}
