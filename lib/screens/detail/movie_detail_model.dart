import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';

/// Datos técnicos que publica el panel en `get_vod_info` (los da ffprobe).
class MediaTech {
  const MediaTech({
    this.width,
    this.height,
    this.videoCodec,
    this.audioCodec,
    this.audioChannels,
    this.audioLanguage,
    this.container,
    this.bitrateKbps,
  });

  final int? width;
  final int? height;
  final String? videoCodec;
  final String? audioCodec;
  final int? audioChannels;
  final String? audioLanguage;
  final String? container;
  final int? bitrateKbps;

  /// Por ancho y no por alto: una película en 2,39:1 mide 1920×800 y es FHD.
  String? get resolutionBadge {
    final w = width ?? 0;
    final h = height ?? 0;
    if (w >= 3200 || h >= 2000) return '4K';
    if (w >= 1800 || h >= 1000) return 'FHD';
    if (w >= 1200 || h >= 700) return 'HD';
    if (w > 0) return 'SD';
    return null;
  }

  String? get videoCodecLabel => switch (videoCodec?.toLowerCase()) {
    null || '' => null,
    'h264' || 'avc' || 'avc1' => 'H.264',
    'hevc' || 'h265' || 'hvc1' => 'HEVC',
    'av1' => 'AV1',
    'mpeg4' => 'MPEG-4',
    final other => other.toUpperCase(),
  };

  String? get audioCodecLabel => switch (audioCodec?.toLowerCase()) {
    null || '' => null,
    'ac3' => 'Dolby Digital',
    'eac3' => 'Dolby Digital+',
    'truehd' => 'Dolby TrueHD',
    final other => other.toUpperCase(),
  };

  String? get channelsLabel => switch (audioChannels) {
    null || 0 => null,
    1 => '1.0',
    2 => '2.0',
    6 => '5.1',
    8 => '7.1',
    final n => '$n',
  };
}

/// Ficha de película ya normalizada. Se construye por capas: primero lo que
/// trae la tarjeta (se pinta al instante), luego `get_vod_info`, luego TMDb.
class MovieDetail {
  const MovieDetail({
    required this.title,
    this.year,
    this.badges = const [],
    this.plot,
    this.genre,
    this.director,
    this.cast,
    this.ageRating,
    this.rating,
    this.duration,
    this.poster,
    this.backdrop,
    this.trailerKey,
    this.tmdbId,
    this.tech = const MediaTech(),
    this.credits = const [],
    this.country,
  });

  final String title;
  final int? year;
  final List<String> badges;
  final String? plot;
  final String? genre;
  final String? director;
  final String? cast;
  final String? ageRating;

  /// Sobre 10.
  final double? rating;
  final Duration? duration;
  final String? poster;
  final String? backdrop;

  /// El del proveedor, que puede estar retirado. Ver `trailerCandidates`.
  final String? trailerKey;
  final int? tmdbId;
  final MediaTech tech;
  final List<TmdbCredit> credits;
  final String? country;

  factory MovieDetail.from(
    ContentItem item, {
    Map<String, dynamic>? vodInfo,
    TmdbDetailResult? tmdb,
    // El usuario corrigió la coincidencia: los datos del panel son de otra
    // película, así que manda TMDb (la duración y lo técnico son del archivo).
    bool preferTmdb = false,
  }) {
    final fixed = preferTmdb ? tmdb : null;
    final parsed = parseProviderTitle(item.name);
    final vod = item.vodStream;

    // El contrato real de `get_vod_info` anida todo bajo `info`; algunos
    // paneles lo dan plano, y otros mandan `info: []` cuando no saben nada.
    final rawInfo = vodInfo?['info'];
    final info = rawInfo is Map
        ? rawInfo
        : (vodInfo ?? const <String, dynamic>{});
    final movieData = vodInfo?['movie_data'];

    String? text(List<String> keys) {
      for (final k in keys) {
        final v = cleanText(info[k]);
        if (v != null) return v;
      }
      return null;
    }

    final video = info['video'] is Map ? info['video'] as Map : const {};
    final audio = info['audio'] is Map ? info['audio'] as Map : const {};
    final audioTags = audio['tags'] is Map ? audio['tags'] as Map : const {};
    final tech = MediaTech(
      width: positiveInt(video['width']),
      height: positiveInt(video['height']),
      videoCodec: cleanText(video['codec_name']),
      audioCodec: cleanText(audio['codec_name']),
      audioChannels: positiveInt(audio['channels']),
      audioLanguage: switch (cleanText(audioTags['language'])) {
        'und' => null,
        final l => l,
      },
      container:
          cleanText(item.containerExtension) ??
          cleanText(vod?.containerExtension) ??
          (movieData is Map
              ? cleanText(movieData['container_extension'])
              : null),
      bitrateKbps: positiveInt(info['bitrate']),
    );

    final date = text(['releasedate', 'releaseDate', 'release_date', 'year']);
    final year =
        int.tryParse(fixed?.releaseYear ?? '') ??
        _yearIn(date) ?? parsed.year ?? int.tryParse(tmdb?.releaseYear ?? '');

    final badges = <String>[
      if (tech.resolutionBadge != null) tech.resolutionBadge!,
    ];
    const resolutions = {'4K', 'FHD', 'HD', 'SD'};
    for (final b in parsed.badges) {
      // La resolución medida manda sobre la que presume el nombre.
      if (tech.resolutionBadge != null && resolutions.contains(b)) continue;
      if (!badges.contains(b)) badges.add(b);
    }

    double? rating =
        parseRating(fixed?.voteAverage) ??
        parseRating(info['rating']) ??
        parseRating(vod?.rating) ??
        ((vod?.rating5based ?? 0) > 0 ? vod!.rating5based * 2 : null);
    if (rating == null && (tmdb?.voteAverage ?? 0) > 0) {
      rating = tmdb!.voteAverage;
    }

    return MovieDetail(
      title: parsed.title,
      year: year,
      badges: badges,
      plot:
          cleanText(fixed?.overview) ??
          text(['plot', 'description']) ??
          cleanText(item.description) ??
          cleanText(tmdb?.overview),
      genre:
          _join(fixed?.genres) ??
          text(['genre']) ??
          cleanText(vod?.genre) ??
          _join(tmdb?.genres),
      director: fixed != null ? null : text(['director']),
      cast: fixed != null ? null : text(['cast', 'actors']),
      ageRating: normalizeAgeRating(text(['mpaa_rating', 'age'])),
      rating: rating,
      duration:
          parseDuration(secs: info['duration_secs'], clock: info['duration']) ??
          _minutes(info['episode_run_time']) ??
          item.duration ??
          _minutes(tmdb?.runtimeMinutes),
      poster: firstUrl([
        if (cleanText(fixed?.posterPath) != null) fixed!.posterUrl,
        info['cover_big'],
        info['movie_image'],
        info['cover'],
        item.coverPath,
        item.imagePath,
        vod?.streamIcon,
        tmdb?.posterUrl,
      ]),
      backdrop: firstUrl([
        if (cleanText(fixed?.backdropPath) != null) fixed!.backdropUrl,
        info['backdrop_path'],
        if (cleanText(tmdb?.backdropPath) != null) tmdb!.backdropUrl,
      ]),
      trailerKey:
          youtubeKey(text(['youtube_trailer'])) ??
          youtubeKey(vod?.youtubeTrailer),
      tmdbId:
          fixed?.id ??
          positiveInt(info['tmdb_id']) ??
          positiveInt(vodInfo?['tmdb_id']) ??
          vod?.tmdbId ??
          tmdb?.id,
      tech: tech,
      credits: [
        for (final c in tmdb?.cast ?? const <TmdbCredit>[])
          if (c.name.isNotEmpty) c,
      ],
      country: text(['country']),
    );
  }
}

String? _join(List<String>? l) => l == null || l.isEmpty ? null : l.join(', ');

Duration? _minutes(Object? v) {
  final n = positiveInt(v);
  return n == null ? null : Duration(minutes: n);
}

int? _yearIn(String? s) {
  if (s == null) return null;
  final m = RegExp(r'(19|20)\d{2}').firstMatch(s);
  return m == null ? null : int.parse(m.group(0)!);
}

/// Primer año (19xx/20xx) de una fecha de proveedor.
int? yearIn(String? s) => _yearIn(s);

/// Texto útil o null: los paneles rellenan con '', 'null', 'N/A' o '0'.
String? cleanText(Object? v) {
  if (v == null || v is List || v is Map) return null;
  final s = v.toString().trim();
  if (s.isEmpty || s == '0') return null;
  final low = s.toLowerCase();
  if (low == 'null' || low == 'n/a' || low == 'none' || low == 'unknown') {
    return null;
  }
  return s;
}

int? positiveInt(Object? v) {
  if (v is num) return v > 0 ? v.toInt() : null;
  final n = double.tryParse(v?.toString().trim() ?? '');
  return n != null && n > 0 ? n.toInt() : null;
}

double? parseRating(Object? v) {
  final n = v is num
      ? v.toDouble()
      : double.tryParse(v?.toString().trim().replaceAll(',', '.') ?? '');
  if (n == null || n <= 0 || n > 10) return null;
  return n;
}

/// `duration_secs` si es creíble; si no, «HH:MM:SS» o minutos sueltos.
Duration? parseDuration({Object? secs, Object? clock}) {
  final s = positiveInt(secs);
  if (s != null) return Duration(seconds: s);
  final text = clock?.toString().trim() ?? '';
  final m = RegExp(r'^(\d{1,2}):(\d{1,2}):(\d{1,2})').firstMatch(text);
  if (m != null) {
    final d = Duration(
      hours: int.parse(m.group(1)!),
      minutes: int.parse(m.group(2)!),
      seconds: int.parse(m.group(3)!),
    );
    return d > Duration.zero ? d : null;
  }
  final ms = RegExp(r'^(\d{1,3}):(\d{2})$').firstMatch(text);
  if (ms != null) {
    final d = Duration(
      minutes: int.parse(ms.group(1)!),
      seconds: int.parse(ms.group(2)!),
    );
    return d > Duration.zero ? d : null;
  }
  final minutes = RegExp(
    r'^(\d{1,3})\s*(m|min|mins|minutos)?\.?$',
    caseSensitive: false,
  ).firstMatch(text);
  if (minutes != null) {
    final n = int.parse(minutes.group(1)!);
    return n > 0 ? Duration(minutes: n) : null;
  }
  return null;
}

/// Primera URL http(s) de una lista de candidatos (cada uno puede ser a su vez
/// una lista, como `backdrop_path`).
String? firstUrl(Iterable<Object?> candidates) {
  for (final c in candidates) {
    if (c is List) {
      final inner = firstUrl(c);
      if (inner != null) return inner;
      continue;
    }
    final s = cleanText(c);
    if (s != null && (s.startsWith('http://') || s.startsWith('https://'))) {
      return s;
    }
  }
  return null;
}

/// Clave de YouTube a partir de una clave o de una URL completa.
String? youtubeKey(String? raw) {
  final s = cleanText(raw);
  if (s == null) return null;
  final url = RegExp(
    r'(?:v=|youtu\.be/|embed/)([A-Za-z0-9_-]{11})',
  ).firstMatch(s);
  if (url != null) return url.group(1);
  return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(s) ? s : null;
}

/// «16» → «16+»; «PG-13» se deja como está.
String? normalizeAgeRating(String? raw) {
  if (raw == null) return null;
  if (RegExp(r'^\d{1,2}$').hasMatch(raw)) return '$raw+';
  return raw.length <= 8 ? raw : null;
}
