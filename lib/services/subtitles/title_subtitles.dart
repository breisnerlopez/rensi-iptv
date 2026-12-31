import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';

import 'opensubtitles_client.dart';
import 'subtitle_store.dart';

/// De qué título se buscan subtítulos.
class SubtitleQuery {
  const SubtitleQuery({
    required this.title,
    this.tmdbId,
    this.season,
    this.episode,
    this.isEpisode = false,
  });

  /// Película o serie, ya sin adornos del proveedor.
  final String title;

  /// De la película o de la serie (no del episodio).
  final int? tmdbId;
  final int? season;
  final int? episode;
  final bool isEpisode;

  /// Identidad para guardar en el aparato: la misma película de otra lista
  /// encuentra lo ya descargado.
  String get storeKey => [
        isEpisode ? 'tv' : 'movie',
        tmdbId ?? title.toLowerCase(),
        if (isEpisode) 's${season}e$episode',
      ].join(':');
}

/// [OnlineSubtitles] del título en reproducción: red + lo ya guardado.
class TitleSubtitles implements OnlineSubtitles {
  TitleSubtitles({
    required this.client,
    required this.store,
    required this.query,
    required this.languages,
  });

  final OpenSubtitlesClient client;
  final SubtitleStore store;
  final SubtitleQuery? Function() query;

  /// Idiomas en orden de preferencia.
  final Future<List<String>> Function() languages;

  int? _remaining;
  @override
  int? get remaining => _remaining;

  @override
  Future<List<OnlineSubtitle>> search() async {
    final q = query();
    if (q == null) return const [];
    final langs = await languages();
    final saved = await store.list(q.storeKey);
    final List<OnlineSubtitle> found;
    try {
      found = await client.search(
        tmdbId: q.isEpisode ? null : q.tmdbId,
        parentTmdbId: q.isEpisode ? q.tmdbId : null,
        season: q.isEpisode ? q.season : null,
        episode: q.isEpisode ? q.episode : null,
        query: q.title,
        languages: langs,
      );
    } on OnlineSubtitlesException {
      if (saved.isNotEmpty) return saved; // sin red sigue valiendo lo guardado
      rethrow;
    }
    int rank(String l) {
      final i = langs.indexOf(l);
      return i < 0 ? langs.length : i;
    }

    final ids = {for (final s in saved) s.fileId};
    final fresh = [for (final s in found) if (!ids.contains(s.fileId)) s]
      ..sort((a, b) {
        final byLanguage = rank(a.language).compareTo(rank(b.language));
        if (byLanguage != 0) return byLanguage;
        if (a.aiTranslated != b.aiTranslated) return a.aiTranslated ? 1 : -1;
        return b.downloads.compareTo(a.downloads);
      });
    return [...saved, ...fresh];
  }

  @override
  Future<String> fetch(OnlineSubtitle subtitle) async {
    final q = query();
    if (q == null) {
      throw const OnlineSubtitlesException(OnlineSubtitlesError.network);
    }
    final local = await store.read(q.storeKey, subtitle.fileId);
    if (local != null) return local;
    final ticket = await client.requestDownload(subtitle.fileId);
    _remaining = ticket.remaining ?? _remaining;
    final text = await client.download(ticket.link);
    try {
      await store.save(q.storeKey, subtitle, text);
    } on Exception {/* disco lleno: se ve igual, solo que no se conserva */}
    return text;
  }
}

/// Códigos de OpenSubtitles para un idioma de la app o de `UserPreferences`
/// (`spa`, `es`, `pt-BR`…). Vacío si no es un idioma.
List<String> openSubtitlesLanguages(String? preference) {
  final p = preference?.trim().toLowerCase().replaceAll('_', '-') ?? '';
  const table = {
    'spa': ['es', 'ea'], 'es': ['es', 'ea'],
    'lat': ['ea', 'es'], 'es-419': ['ea', 'es'],
    'por': ['pt-br', 'pt-pt'], 'pt': ['pt-br', 'pt-pt'],
    'pob': ['pt-br'], 'pt-br': ['pt-br'],
    'zho': ['zh-cn', 'zh-tw'], 'chi': ['zh-cn', 'zh-tw'], 'zh': ['zh-cn', 'zh-tw'],
    'eng': ['en'], 'fra': ['fr'], 'fre': ['fr'], 'ita': ['it'],
    'deu': ['de'], 'ger': ['de'], 'rus': ['ru'], 'tur': ['tr'],
    'ara': ['ar'], 'hin': ['hi'], 'jpn': ['ja'], 'kor': ['ko'],
    'pol': ['pl'], 'nld': ['nl'], 'dut': ['nl'], 'ron': ['ro'], 'rum': ['ro'],
    'ell': ['el'], 'gre': ['el'], 'swe': ['sv'], 'dan': ['da'], 'fin': ['fi'],
    'hun': ['hu'], 'ces': ['cs'], 'cze': ['cs'], 'ukr': ['uk'], 'bul': ['bg'],
  };
  final known = table[p];
  if (known != null) return known;
  if (RegExp(r'^[a-z]{2}(-[a-z]{2,3})?$').hasMatch(p)) return [p.split('-').first];
  return const [];
}
