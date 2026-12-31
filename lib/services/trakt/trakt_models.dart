import 'package:flutter/foundation.dart';

/// Umbral único de «visto» de toda la app (D-13). Trakt marca visto a partir
/// del 80 % en `scrobble/stop`, así que por debajo del 95 % se envía `pause`.
const double kTraktWatchedFraction = 0.95;

enum TraktKind { movie, episode }

/// Lo que Rensi y Trakt entienden por el mismo título: una película por su id
/// de TMDb, o un episodio por el id de TMDb de la SERIE más temporada y número.
@immutable
class TraktRef {
  const TraktRef.movie(this.tmdb, {this.title = '', this.year})
      : kind = TraktKind.movie,
        season = 0,
        number = 0;

  const TraktRef.episode(
    this.tmdb,
    this.season,
    this.number, {
    this.title = '',
    this.year,
  }) : kind = TraktKind.episode;

  final TraktKind kind;
  final int tmdb;
  final int season;
  final int number;

  /// Título de la película o de la serie (solo para mostrarlo).
  final String title;
  final int? year;

  /// Clave estable: `m:603` o `e:1399:1:3`.
  String get key =>
      kind == TraktKind.movie ? 'm:$tmdb' : 'e:$tmdb:$season:$number';

  String get label => kind == TraktKind.movie
      ? title
      : '$title · $season×${'$number'.padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
        'k': key,
        if (title.isNotEmpty) 't': title,
        if (year != null) 'y': year,
      };

  static TraktRef? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return fromKey(
      '${raw['k']}',
      title: raw['t'] is String ? raw['t'] as String : '',
      year: raw['y'] is int ? raw['y'] as int : null,
    );
  }

  static TraktRef? fromKey(String key, {String title = '', int? year}) {
    final p = key.split(':');
    final n = [for (final s in p.skip(1)) int.tryParse(s)];
    if (n.contains(null)) return null;
    if (p.first == 'm' && n.length == 1) {
      return TraktRef.movie(n[0]!, title: title, year: year);
    }
    if (p.first == 'e' && n.length == 3) {
      return TraktRef.episode(n[0]!, n[1]!, n[2]!, title: title, year: year);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is TraktRef && other.key == key;

  @override
  int get hashCode => key.hashCode;

  @override
  String toString() => key;
}

enum TraktErrorKind {
  /// Sin red o sin respuesta: la petición pudo llegar o no.
  network,
  server,
  rateLimited,

  /// 401: hay que renovar o volver a conectar.
  unauthorized,

  /// La sesión ya no se puede renovar (`invalid_grant`).
  sessionExpired,

  /// Identificador de la app rechazado (`invalid_client`, 403).
  client,
  notFound,

  /// 409: Trakt ya lo tenía.
  conflict,
  invalid,

  /// 420: tope de la cuenta (lista de seguimiento llena).
  accountLimit,

  /// 423: cuenta bloqueada o desactivada.
  locked,

  /// El usuario eligió solo recibir: la petición ni siquiera salió.
  receiveOnly,
}

class TraktException implements Exception {
  const TraktException(this.kind, {this.status, this.retryAfter, this.code});

  final TraktErrorKind kind;
  final int? status;
  final Duration? retryAfter;

  /// Código OAuth (`invalid_grant`…), nunca el cuerpo completo.
  final String? code;

  /// Merece la pena repetir la misma petición más tarde.
  bool get isTransient =>
      kind == TraktErrorKind.network ||
      kind == TraktErrorKind.server ||
      kind == TraktErrorKind.rateLimited;

  /// Trakt rechaza a la app o a la cuenta entera (app sin aprobar, cuenta
  /// bloqueada): repetir en segundos no lo arregla y parece abuso.
  bool get isBlocked =>
      kind == TraktErrorKind.client || kind == TraktErrorKind.locked;

  /// Trakt pudo haber procesado la escritura aunque no lo sepamos.
  bool get isAmbiguous =>
      kind == TraktErrorKind.network || kind == TraktErrorKind.server;

  @override
  String toString() =>
      'TraktException(${kind.name}${status == null ? '' : ' $status'}'
      '${code == null ? '' : ' $code'})';
}

/// Una película o serie vista en Trakt.
class TraktWatchedMovie {
  const TraktWatchedMovie(
    this.ref,
    this.watchedAt, {
    this.plays = 1,
    this.runtimeMinutes,
  });
  final TraktRef ref;
  final DateTime watchedAt;
  final int plays;
  final int? runtimeMinutes;
}

class TraktWatchedShow {
  const TraktWatchedShow({
    required this.tmdb,
    required this.title,
    required this.episodes,
    this.plays = const {},
    this.year,
    this.runtimeMinutes,
  });
  final int tmdb;
  final String title;
  final int? year;
  final int? runtimeMinutes;

  /// `(temporada, número)` → última vez visto.
  final Map<(int, int), DateTime> episodes;

  /// Cuántas veces consta cada episodio.
  final Map<(int, int), int> plays;
}

/// Un punto de reanudación guardado en Trakt.
class TraktPlayback {
  const TraktPlayback({
    required this.ref,
    required this.progress,
    required this.pausedAt,
    this.runtimeMinutes,
  });
  final TraktRef ref;

  /// 0–100.
  final double progress;
  final DateTime pausedAt;
  final int? runtimeMinutes;
}

class TraktHistoryItem {
  const TraktHistoryItem(this.id, this.ref, this.watchedAt);
  final int id;
  final TraktRef ref;
  final DateTime watchedAt;
}

/// Elemento de la lista de seguimiento o candidato de búsqueda.
class TraktTitle {
  const TraktTitle({
    required this.isShow,
    required this.tmdb,
    required this.title,
    this.year,
  });
  final bool isShow;
  final int tmdb;
  final String title;
  final int? year;

  /// Misma forma que las claves de «Deseos»: `603|movie`, `1399|tv`.
  String get wishKey => '$tmdb|${isShow ? 'tv' : 'movie'}';

  static TraktTitle? fromWishKey(String key) {
    final p = key.split('|');
    final id = int.tryParse(p.first);
    if (p.length != 2 || id == null) return null;
    return TraktTitle(isShow: p[1] == 'tv', tmdb: id, title: '');
  }
}
