import 'package:flutter/material.dart';

import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Resuelve la ficha TMDb (con reparto y vídeos) de un título del catálogo.
/// Nunca lanza: sin clave, sin red o sin coincidencia segura devuelve null.
Future<TmdbDetailResult?> resolveTmdbDetail({
  required String title,
  required TmdbMediaType mediaType,
  required Locale locale,
  int? year,
  int? tmdbId,
  TmdbService? service,
}) async {
  final tmdb = service ?? TmdbService();
  try {
    final id = tmdbId;
    if (id != null && id > 0) {
      return await tmdb.detail(
        id,
        mediaType,
        locale: locale,
        withCredits: true,
      );
    }
    final raw = title.trim();
    if (raw.isEmpty) return null;
    // Provider VOD names are dirty — "Horizonte profundo Desastre en el golfo
    // (2016).mp4" returns NOTHING from TMDb. Clean it, then progressively drop
    // trailing words so an appended subtitle/junk suffix can't block the match
    // (verified: the full string → 0 hits, "Horizonte profundo" → the film).
    for (final query in _searchCandidates(raw)) {
      final results = await tmdb.searchTitle(
        query,
        year: year,
        mediaType: mediaType,
        locale: locale,
      );
      final best = _pickBest(results, query, year, mediaType);
      if (best != null) {
        return await tmdb.detail(
          best.id,
          mediaType,
          locale: locale,
          withCredits: true,
        );
      }
    }
    return null;
  } on TmdbException {
    // Typed failures (noKey/rejected/rateLimited/httpError/network) degrade
    // silently — this is enrichment, not a feature the user asked for.
    return null;
  } catch (e) {
    // Scrub before logging: a raw SocketException/timeout can embed the
    // request URI, and the v3 api_key rides in that query string.
    debugPrint('TMDb enrichment failed: ${scrubCredentials(e)}');
    return null;
  }
}

/// Strips a provider VOD filename down to a searchable title: file extension,
/// bracketed/parenthesised tags, a bare year, and common quality/release
/// tokens ("4K", "1080p", "DUAL", "60 FPS", …).
String _cleanTitle(String s) {
  var t = s;
  t = t.replaceAll(
      RegExp(r'\.(mp4|mkv|avi|ts|m3u8|mov|flv|wmv|webm)$',
          caseSensitive: false),
      ' ');
  t = t.replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');
  t = t.replaceAll(RegExp(r'\b(19|20)\d{2}\b'), ' ');
  t = t.replaceAll(
      RegExp(
          r'\b(4k|uhd|fhd|hd|sd|2160p?|1080p?|720p?|480p?|dual|lat(ino)?|'
          r'sub(s|titulad[oa])?|cam|hdrip|bdrip|web[\s-]?dl|x264|x265|hevc|'
          r'\d{2,3}\s?fps)\b',
          caseSensitive: false),
      ' ');
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Search queries to try in order: the cleaned full title, then its first 3
/// and first 2 words. The real title almost always LEADS the provider name
/// ("Horizonte profundo" + subtitle "Desastre en el golfo"), so trying the
/// leading words after the full string lets an appended subtitle stop
/// blocking the match. Capped at 3 so a miss costs a few (cached) TMDb calls;
/// _pickBest's year gate keeps a short prefix from matching the wrong film.
List<String> _searchCandidates(String raw) {
  final cleaned = _cleanTitle(raw);
  final words =
      cleaned.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final out = <String>[];
  void add(String q) {
    if (q.isNotEmpty && !out.contains(q)) out.add(q);
  }

  add(cleaned);
  if (words.length > 3) add(words.take(3).join(' '));
  if (words.length > 2) add(words.take(2).join(' '));
  return out.isEmpty ? [raw.trim()] : out;
}

/// Picks a confident match, or null. Accepts on EITHER of two signals, and
/// rejects only when there is neither a title nor a year signal:
///
///  1. A title match (fuzzy or exact) against the TMDb result's localized
///     title OR its original-language title — ranked exact-first, then
///     year-confirmed, then by TMDb's own relevance order.
///  2. No title match at all → trust TMDb's own search relevance for its TOP
///     result, but ONLY when the release year confirms it (±1). This lets a
///     localized catalogue title (e.g. "Horizonte Profundo") reconcile with a
///     differently-named TMDb title ("Marea negra") that TMDb's search already
///     surfaced as the best hit. Requiring the year here keeps the wrong film
///     out when the title gives no signal.
TmdbSearchResult? _pickBest(
  List<TmdbSearchResult> results,
  String title,
  int? year,
  TmdbMediaType mediaType,
) {
  final typed =
      results.where((r) => r.mediaType == mediaType).toList();
  if (typed.isEmpty) return null;

  bool exactMatch(TmdbSearchResult r) =>
      GlobalSearchService.isExactTitleMatch(title, r.title) ||
      (r.originalTitle != null &&
          GlobalSearchService.isExactTitleMatch(title, r.originalTitle!));
  bool fuzzyMatch(TmdbSearchResult r) =>
      GlobalSearchService.isFuzzyTitleMatch(title, r.title) ||
      (r.originalTitle != null &&
          GlobalSearchService.isFuzzyTitleMatch(title, r.originalTitle!));
  bool yearMatch(TmdbSearchResult r) {
    final y = _yearOf(r);
    return year != null && y != null && (y - year).abs() <= 1;
  }

  // 1) Title signal present: rank exact-first, then year-confirmed, then keep
  //    TMDb's popularity/relevance order as the tie-break.
  final titled = typed.where(fuzzyMatch).toList();
  if (titled.isNotEmpty) {
    int rank(TmdbSearchResult r) =>
        (exactMatch(r) ? 2 : 0) + (yearMatch(r) ? 1 : 0);
    titled.sort((a, b) {
      final byRank = rank(b).compareTo(rank(a));
      if (byRank != 0) return byRank;
      return typed.indexOf(a).compareTo(typed.indexOf(b));
    });
    final best = titled.first;
    // A FUZZY-only title with no year is too weak to enrich with — a bare
    // substring ("Halloween" ~ "Halloween Kills") would show the wrong film's
    // cast. Trust it only when the title is exact OR the year confirms it;
    // otherwise fall through to the year-gated top-hit branch below.
    if (exactMatch(best) || yearMatch(best)) return best;
  }

  // 2) No title signal: accept TMDb's top hit only if the year confirms it.
  final top = typed.first;
  if (yearMatch(top)) return top;

  return null;
}

int? _yearOf(TmdbSearchResult r) {
  final y = r.releaseYear;
  return y == null ? null : int.tryParse(y);
}
