import 'dart:ui';

import 'package:meta/meta.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series_response.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/m3u_repository.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/repositories/search_text.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/database_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';

/// Cruce del catálogo propio con TMDb.
///
/// Una sola instancia en toda la app (`GlobalSearchService()` devuelve siempre
/// la misma): Inicio, Buscar, Explorar y Mi lista tenían cada uno la suya, con
/// su propia copia del catálogo en memoria. La parte local la responde
/// [SearchRepository] en SQL.
class GlobalSearchService {
  factory GlobalSearchService({TmdbService? tmdbService}) =>
      tmdbService == null
          ? _shared ??= GlobalSearchService._(TmdbService())
          : GlobalSearchService._(tmdbService);

  GlobalSearchService._(this._tmdbService);

  static GlobalSearchService? _shared;

  final TmdbService _tmdbService;

  // --- Title matching ------------------------------------------------------

  /// Classifies the relationship between a local title and a TMDb title.
  /// Picks the strongest applicable label.
  static MatchStrength classify(String local, String tmdb) {
    final normalizedLocal = _normalizeTitle(local);
    final normalizedTmdb = _normalizeTitle(tmdb);
    if (normalizedLocal.isEmpty || normalizedTmdb.isEmpty) {
      return MatchStrength.none;
    }
    if (normalizedLocal == normalizedTmdb) return MatchStrength.exact;
    if (normalizedLocal.contains(normalizedTmdb) ||
        normalizedTmdb.contains(normalizedLocal)) {
      return MatchStrength.fuzzy;
    }
    return MatchStrength.none;
  }

  /// The strongest classification of [local] against a TMDb result's localized
  /// title AND its original-language title (lower [MatchStrength.index] wins).
  static MatchStrength _bestClassify(String local, TmdbSearchResult tmdb) {
    var best = classify(local, tmdb.title);
    final original = tmdb.originalTitle;
    if (original != null && original.isNotEmpty) {
      final alt = classify(local, original);
      // Only let the original title UPGRADE the match to EXACT. A fuzzy
      // substring on the original ("It" ~ "It Chapter Two", "Up" ~ "7 Up")
      // would add false positives on top of what the localized title already
      // risks; an exact original-title match (an English-original catalogue vs
      // a localized TMDb title) is the legitimate win.
      if (alt == MatchStrength.exact && alt.index < best.index) best = alt;
    }
    return best;
  }

  static bool isExactTitleMatch(String local, String tmdb) =>
      classify(local, tmdb) == MatchStrength.exact;

  static bool isFuzzyTitleMatch(String local, String tmdb) {
    final c = classify(local, tmdb);
    return c == MatchStrength.fuzzy || c == MatchStrength.exact;
  }

  /// Connector/coordination words that different catalogues write differently
  /// for the SAME title — "Rick & Morty" (symbol), "Rick y Morty" (es),
  /// "Rick and Morty" (en original), "Tom et Jerry" (fr). Canonicalized to one
  /// shared token by [_normalizeTitle] so all spellings fold to one key.
  static const _connectorTokens = {'y', 'and', 'e', 'et'};

  /// Public entry point for the YEAR-AWARE title grouping key [_titleKey] —
  /// the SAME key search/browse dedup with — so "Mi lista" collapses the same
  /// title favourited in two playlists into one card WITHOUT the bare-normalized
  /// form's data loss: a bracketed release year is folded back IN, so
  /// "The Lion King (1994)" and "(2019)" stay TWO cards (neither hidden) while a
  /// bare-titled "Blade Runner 2049" is never split (only bracketed years count).
  static String titleDedupKey(String name, ContentType type, {String? year}) =>
      _titleKey(name, type, year: year);

  static String _normalizeTitle(String value) {
    // Provider tags go first: "4K - Dune" and "ES| Dune HD" are "Dune".
    final squashed = splitProviderTags(value)
        .title
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|\[[^]]*\]'), ' ')
        .replaceAll(RegExp(r'\b(19|20)\d{2}\b'), ' ')
        // Symbol connectors ("&", "+") become the canonical connector word
        // BEFORE the squash below turns them into blank space and their signal
        // is lost. Done regardless of surrounding whitespace ("AT&T",
        // "Fast+Furious") so the canonical form is consistent.
        .replaceAll(RegExp(r'[&+]'), ' and ')
        // Keep letters and digits of ANY script, not just a-z0-9. The old class
        // stripped Cyrillic, Arabic, CJK and Devanagari to nothing, so
        // classify() returned `none` for every non-Latin title: a Russian or
        // Arabic user saw their OWN owned film duplicated — once playable in
        // "your IPTV", once as a non-playable "not in your lists" discovery.
        // This app ships those locales, and it reproduces on mobile with an IME,
        // so it is a correctness defect, not the TV-keyboard ceiling.
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    if (squashed.isEmpty) return squashed;
    // Canonicalize the WORD connectors to ONE shared token, now that the string
    // is clean space-separated tokens. Mapping to a shared token (not DROPPING
    // the connector) is the over-grouping guard: "X and Y" stays distinct from
    // an unrelated "X Y" because only the former still carries the connector
    // token — so two short titles differing solely by a connector never merge,
    // while every spelling of a genuine connector title ("rick & morty" /
    // "rick y morty" / "rick and morty") collapses to "rick and morty".
    // Accents fold too: a list that writes "Invasion" owns "Invasión".
    final tokens = foldSearchText(squashed).split(' ');
    for (var i = 0; i < tokens.length; i++) {
      if (_connectorTokens.contains(tokens[i])) tokens[i] = 'and';
    }
    return tokens.join(' ');
  }

  /// A release year TAGGED in a title via parentheses or brackets — "The Lion
  /// King (1994)", "El Rey León [2019]". Deliberately ONLY the bracketed form:
  /// a bare trailing 4-digit token is often PART of the title ("Blade Runner
  /// 2049", "2001: A Space Odyssey", "Space Jam 2"), so treating that as a
  /// release year would wrongly split a film from its own TMDb card. Returns
  /// null when no bracketed 19xx/20xx year is present, so titles WITHOUT a
  /// tagged year group EXACTLY as before — the over-split guard.
  static final RegExp _taggedYearRe =
      RegExp(r'[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]');
  static String? _taggedYear(String value) =>
      _taggedYearRe.firstMatch(value)?.group(1);

  /// The type-scoped title grouping key. When the raw title carries a bracketed
  /// release year the year is folded IN, so two DISTINCT same-name/different-year
  /// films ("The Lion King (1994)" vs "(2019)") land on different keys and do
  /// NOT collapse into one card. A title WITHOUT a tagged year uses the bare
  /// normalized key, so genuine same-title copies (every connector spelling of
  /// "Rick y Morty", quality-encode variants) still group as one. Year folded
  /// AFTER [_normalizeTitle] (which itself strips the "(1994)" token), so the
  /// key is "the lion king (1994)" — a clean, stable, script-agnostic form.
  static String _titleKey(String name, ContentType type, {String? year}) {
    final base = _normalizeTitle(name);
    final y = year ?? _taggedYear(name);
    return y == null ? 'title:$base|$type' : 'title:$base ($y)|$type';
  }

  /// The grouping keys that make two local streams "the same logical title":
  /// its (year-aware, see [_titleKey]) normalized title AND, when the stream
  /// carries a persisted tmdb id, that id — both, so a copy matched only by id
  /// and a copy matched only by title still land in the same group. The content
  /// type is folded into each key so a movie and a show sharing a name never
  /// group. Used by [_crossReference] to attach a title's scattered owned copies
  /// to the one card that represents it.
  ///
  /// An id-tagged copy also emits the BARE (yearless) title key: its id already
  /// separates distinct works definitively, so it should still fold with a
  /// title-only sibling of the SAME film regardless of a year tag. Only the
  /// id-LESS path relies on the year to keep same-name/different-year films apart.
  static List<String> _variantKeys(LocalContentMatch m) {
    final type = m.content.contentType;
    final id = m.tmdbId;
    if (id != null && id > 0) {
      return [
        'title:${_normalizeTitle(m.content.name)}|$type',
        'id:$id|$type',
      ];
    }
    return [_titleKey(m.content.name, type)];
  }

  /// The grouping keys that identify a withLocal CARD, so a copy in any playlist
  /// can be recognised as belonging to it: the card's TMDb id, its (localized)
  /// title AND its ORIGINAL-language title — the last is what catches an English
  /// "Rick and Morty" copy when the card itself is the localized "Rick y Morty"
  /// — plus the keys of every copy already attached. Keyed in the same shape as
  /// [_variantKeys] (type-scoped) so the two meet.
  static Iterable<String> _cardVariantKeys(GlobalSearchResult card) {
    final keys = _tmdbTitleIdKeys(card.tmdb);
    for (final m in card.localMatches) {
      keys.addAll(_variantKeys(m));
    }
    return keys;
  }

  /// A bare TMDb result's grouping keys: its id, its (localized) title AND its
  /// ORIGINAL-language title, each type-scoped in the same shape as
  /// [_variantKeys]. Split out of [_cardVariantKeys] so the filmography views
  /// ([searchByPerson], [searchByCompany]) can key an actor/studio's credits
  /// against the local catalogue by id + exact-title-in-both-languages, exactly
  /// as the main search folds cross-language copies — without wrapping each
  /// credit in a card.
  static Set<String> _tmdbTitleIdKeys(TmdbSearchResult t) {
    final type = t.mediaType == TmdbMediaType.tv
        ? ContentType.series
        : ContentType.vod;
    // The card emits BOTH forms of its title key: the bare one (so a yearless
    // owned copy still folds onto it) AND, when TMDb gives a release year, the
    // year-qualified one (so a tagged "The Lion King (1994)" copy folds onto the
    // 1994 card and NOT the 2019 one). A tagged-year local copy only ever emits
    // the year form (see [_variantKeys]), so it can never meet the WRONG card's
    // bare key — the two years stay on distinct cards.
    final year = t.releaseYear;
    final keys = <String>{
      'id:${t.id}|$type',
      _titleKey(t.title, type),
    };
    if (year != null) keys.add(_titleKey(t.title, type, year: year));
    final original = t.originalTitle;
    if (original != null && original.trim().isNotEmpty) {
      keys.add(_titleKey(original, type));
      if (year != null) keys.add(_titleKey(original, type, year: year));
    }
    return keys;
  }

  // --- Search --------------------------------------------------------------

  Future<UnifiedSearchResults> search(
    String query, {
    SearchFilter filter = SearchFilter.all,
    Locale? locale,
  }) async {
    if (filter == SearchFilter.wishlist) {
      return _wishlistAsResults(query);
    }

    final wishlistFuture = TmdbWishlistService.getKeys();
    final localFuture = _searchAllLocal(query);

    // TMDb must never take the local buckets down with it. A missing/rejected
    // key, a 429, a 5xx or an offline device now degrade to "local only" with
    // a typed reason, instead of throwing out of the whole search — which is
    // exactly what the bare `await tmdbFuture` used to do, leaving a user with
    // no key seeing nothing at all, not even their own catalogue.
    List<TmdbSearchResult> tmdbRaw = const [];
    TmdbFailure? failure;
    // The live filter is local-only (_filterTmdb discards TMDb for it), so skip
    // the network call entirely rather than fetch results we would throw away.
    if (filter != SearchFilter.live) {
      try {
        tmdbRaw = await _tmdbService.search(query, locale: locale);
      } on TmdbException catch (e) {
        failure = e.reason;
      } catch (_) {
        failure = TmdbFailure.network;
      }
    }

    final tmdbResults =
        _filterTmdb(tmdbRaw, filter).toList(growable: false);
    final wishlistKeys = await wishlistFuture;
    final localResults = _filterLocal(await localFuture, filter)
        .toList(growable: false);

    // A copy in another playlist may carry a name the typed query never matches
    // (an English "Rick and Morty" in another list): look those up by TMDb id
    // and by exact title in both languages, straight in SQL.
    final crossPlaylist =
        tmdbResults.isEmpty ? null : await _ownedCandidates(tmdbResults);

    return _crossReference(
      tmdbResults,
      localResults,
      wishlistKeys,
      failure: failure,
      crossPlaylistCatalogue: crossPlaylist,
    );
  }

  /// The TMDb half alone: what [query] means outside the text of the local
  /// titles. `withLocal` holds owned copies that go by another name (search "the
  /// godfather", own "El padrino"); `tmdbOnly`, what is not in any list. The
  /// search screen pairs it with [SearchRepository.search], which answers first.
  /// Never throws: a failure comes back typed in `tmdbFailure`.
  Future<UnifiedSearchResults> discover(
    String query, {
    SearchFilter filter = SearchFilter.all,
    Locale? locale,
  }) async {
    List<TmdbSearchResult> raw = const [];
    TmdbFailure? failure;
    try {
      raw = await _tmdbService.search(query, locale: locale);
    } on TmdbException catch (e) {
      failure = e.reason;
    } catch (_) {
      failure = TmdbFailure.network;
    }
    final items = _filterTmdb(raw, filter).toList(growable: false);
    return _crossReference(
      items,
      items.isEmpty ? const [] : await _ownedCandidates(items),
      await TmdbWishlistService.getKeys(),
      failure: failure,
      tmdbOnlyCap: 20,
    );
  }

  /// The shared cross-reference: given TMDb results, the local matches to test
  /// them against, and the wishlist keys, produces the three reproducible-first
  /// buckets (withLocal / tmdbOnly / localOnly) with owner-dedup. Extracted so
  /// [search] (search/multi) and [searchByPerson] (a person's filmography) build
  /// buckets through ONE implementation — the matching, franchise owner-dedup
  /// and bucketing live here only. Caps default to the search/multi values so
  /// that path is byte-identical; the filmography view raises them since a
  /// prolific actor's credits overflow the 10/15 search caps.
  UnifiedSearchResults _crossReference(
    List<TmdbSearchResult> tmdbResults,
    List<LocalContentMatch> localResults,
    Set<String> wishlistKeys, {
    TmdbFailure? failure,
    int withLocalCap = 15,
    int tmdbOnlyCap = 10,
    int localOnlyCap = 100,
    List<LocalContentMatch>? crossPlaylistCatalogue,
  }) {
    final withLocal = <GlobalSearchResult>[];
    final tmdbOnly = <GlobalSearchResult>[];
    final localOnly = <LocalContentMatch>[];

    final matchedKeys = <String>{};

    for (final tmdbItem in tmdbResults) {
      final matches = _findMatchesFor(tmdbItem, localResults);
      final isWishlisted =
          wishlistKeys.contains('${tmdbItem.id}|${tmdbItem.mediaType.name}');

      for (final m in matches) {
        matchedKeys.add(m.dedupKey);
      }

      if (matches.isNotEmpty) {
        withLocal.add(
          GlobalSearchResult(
            tmdb: tmdbItem,
            localMatches: matches,
            isWishlisted: isWishlisted,
          ),
        );
      } else {
        tmdbOnly.add(
          GlobalSearchResult(
            tmdb: tmdbItem,
            localMatches: const [],
            isWishlisted: isWishlisted,
          ),
        );
      }
    }

    // A single owned stream can match several TMDb results — a franchise: owning
    // "Dune" fuzzy-matches "Dune", "Dune: Part Two", "Dune: Prophecy"… Left as
    // is, that one file appears once under each, so "your library" repeats it
    // (caught on a real TV: two identical "Dune 2021" cards). Assign each owned
    // stream to its STRONGEST match (exact over fuzzy); a TMDb result whose only
    // matches were claimed by stronger ones has no owned copy, so it drops to a
    // Discover (tmdbOnly) result instead of duplicating an owned title.
    if (withLocal.length > 1) {
      MatchStrength strengthFor(GlobalSearchResult e, String key) =>
          e.localMatches.firstWhere((m) => m.dedupKey == key).strength;
      final owner = <String, GlobalSearchResult>{};
      for (final entry in withLocal) {
        for (final m in entry.localMatches) {
          final cur = owner[m.dedupKey];
          if (cur == null ||
              strengthFor(entry, m.dedupKey).index <
                  strengthFor(cur, m.dedupKey).index) {
            owner[m.dedupKey] = entry;
          }
        }
      }
      final keptWithLocal = <GlobalSearchResult>[];
      for (final entry in withLocal) {
        final owned = entry.localMatches
            .where((m) => identical(owner[m.dedupKey], entry))
            .toList(growable: false);
        if (owned.isEmpty) {
          tmdbOnly.add(GlobalSearchResult(
            tmdb: entry.tmdb,
            localMatches: const [],
            isWishlisted: entry.isWishlisted,
          ));
        } else {
          keptWithLocal.add(GlobalSearchResult(
            tmdb: entry.tmdb,
            localMatches: owned,
            isWishlisted: entry.isWishlisted,
          ));
        }
      }
      withLocal
        ..clear()
        ..addAll(keptWithLocal);
    }

    // Fold same-title local variants into the card a sibling already claimed.
    // A single logical title is often owned as several DISTINCT streams: two
    // playlists that both carry it, or several series_ids inside ONE playlist
    // that pack different season ranges (a 1-, a 6- and a 7-season copy of the
    // same show). Only some of those copies string-match the TMDb result — a
    // sibling may have matched only by its persisted tmdb_id, or by the TMDb
    // original-language title, so a copy with a slightly different local name
    // (a "(Latino)" suffix, a localized-vs-original spelling) matches nothing
    // and scatters into localOnly as a separate card, vanishing from the owned
    // title's "Reproducir desde" list. Group the still-unmatched local streams
    // by the SAME keys search dedups by — normalized title AND persisted tmdb id
    // (both, so an id-matched sibling and a title-only variant still meet) — and
    // when a withLocal card already owns a stream in that group, attach the rest
    // to it. Marked matched so they are not ALSO emitted as a duplicate
    // localOnly/Discover row. Type is baked into the key so a movie "Rick" never
    // folds into a show "Rick".
    if (withLocal.isNotEmpty) {
      final cardForKey = <String, GlobalSearchResult>{};
      for (final entry in withLocal) {
        for (final k in _cardVariantKeys(entry)) {
          cardForKey.putIfAbsent(k, () => entry);
        }
      }
      final folded = <GlobalSearchResult, List<LocalContentMatch>>{};
      // Query results first (already loaded), THEN the full cross-playlist
      // catalogue when supplied: a copy can live in a playlist whose local name
      // never matched what the user typed — an English "Rick and Morty" in list
      // 5 does not contain "rick y", so the typed search never returns it, yet
      // it must still surface under the card. Scanning the whole catalogue (only
      // series/movies; [globalCatalogue] already drops live) and matching on the
      // card's id/title/original-title keys attaches it. NB: a playlist that was
      // never synced has no rows in the DB, so neither the query nor this scan
      // can reach it — an unsynced list's copies simply cannot be attached.
      final candidates = crossPlaylistCatalogue == null
          ? localResults
          : <LocalContentMatch>[...localResults, ...crossPlaylistCatalogue];
      for (final result in candidates) {
        if (matchedKeys.contains(result.dedupKey)) continue;
        if (result.content.contentType == ContentType.liveStream) continue;
        GlobalSearchResult? card;
        for (final k in _variantKeys(result)) {
          card = cardForKey[k];
          if (card != null) break;
        }
        if (card == null) continue;
        (folded[card] ??= <LocalContentMatch>[])
            .add(result.withStrength(MatchStrength.fuzzy));
        matchedKeys.add(result.dedupKey);
      }
      if (folded.isNotEmpty) {
        for (var i = 0; i < withLocal.length; i++) {
          final add = folded[withLocal[i]];
          if (add == null) continue;
          withLocal[i] = GlobalSearchResult(
            tmdb: withLocal[i].tmdb,
            localMatches: [...withLocal[i].localMatches, ...add],
            isWishlisted: withLocal[i].isWishlisted,
          );
        }
      }
    }

    // tmdb-id dedup: the id-vs-title reconciliation is done inside
    // [_findMatchesFor] — a local stream whose persisted tmdb_id equals a TMDb
    // result's id is matched (MatchStrength.id, stronger than any title match)
    // even when the localized titles don't string-match, so its dedupKey lands
    // in matchedKeys and it is dropped from localOnly below AND never emitted as
    // a duplicate Discover card. Streams without a stored id fall back to title
    // matching, unchanged.
    for (final result in localResults) {
      if (!matchedKeys.contains(result.dedupKey)) {
        localOnly.add(result);
      }
    }

    return UnifiedSearchResults(
      withLocal: withLocal.take(withLocalCap).toList(),
      tmdbOnly: tmdbOnly.take(tmdbOnlyCap).toList(),
      localOnly: localOnly.take(localOnlyCap).toList(),
      tmdbFailure: failure,
    );
  }

  // --- Search by actor -----------------------------------------------------

  /// People matching [query] (name + photo), for the person picker. Thin
  /// pass-through to [TmdbService.searchPerson]; may throw [TmdbException] which
  /// the UI maps to the same typed degradation banner as a text search.
  Future<List<TmdbPerson>> searchPeople(
    String query, {
    Locale? locale,
  }) =>
      _tmdbService.searchPerson(query, locale: locale);

  /// A selected person's filmography, cross-referenced against the local
  /// catalogue. Pulls `combined_credits`, cross-references them against the full
  /// local catalogue by id + exact-title-in-both-languages (see
  /// [_localMatchesForCredits]), and runs the SAME [_crossReference]
  /// buckets/owner-dedup as search/multi. TMDb failures degrade to a typed
  /// [UnifiedSearchResults.tmdbFailure] instead of throwing, so the person view
  /// never crashes on a missing/rejected key or offline device.
  Future<UnifiedSearchResults> searchByPerson(
    TmdbPerson person, {
    Locale? locale,
  }) async {
    List<TmdbSearchResult> credits = const [];
    TmdbFailure? failure;
    try {
      credits = await _tmdbService.getPersonCredits(person.id, locale: locale);
    } on TmdbException catch (e) {
      failure = e.reason;
    } catch (_) {
      failure = TmdbFailure.network;
    }

    final localResults = await _localMatchesForCredits(credits);
    final wishlistKeys = await TmdbWishlistService.getKeys();
    return _crossReference(
      credits,
      localResults,
      wishlistKeys,
      failure: failure,
      // A filmography is larger than a title search; raise the caps so a
      // prolific actor's credits are not clipped to the search/multi 10/15.
      withLocalCap: 40,
      tmdbOnlyCap: 60,
      localOnlyCap: 100,
    );
  }

  /// The owned streams that reconcile with any of [tmdbItems] by the SAME robust
  /// keys the main search dedups by — a persisted tmdb_id OR an exact normalized
  /// title in BOTH languages (localized + original) — deduped by dedupKey, so a
  /// copy named in another language than the credit ("The Invasion" vs "La
  /// invasión") is still recovered.
  Future<List<LocalContentMatch>> _localMatchesForCredits(
    List<TmdbSearchResult> tmdbItems,
  ) async {
    if (tmdbItems.isEmpty) return const [];
    final creditKeys = <String>{
      for (final t in tmdbItems) ..._tmdbTitleIdKeys(t),
    };
    return [
      for (final local in await _ownedCandidates(tmdbItems))
        if (_variantKeys(local).any(creditKeys.contains)) local,
    ];
  }

  /// Superset of the owned copies of [items], by id or title. The exact keys are
  /// decided by the caller; this only spares reading the catalogue.
  Future<List<LocalContentMatch>> _ownedCandidates(
    List<TmdbSearchResult> items,
  ) =>
      SearchRepository.instance.findOwned(
        tmdbIds: [for (final t in items) t.id],
        titles: [
          for (final t in items) ...[
            t.title,
            if (t.originalTitle != null) t.originalTitle!,
          ],
        ],
      );

  // --- Search by studio ----------------------------------------------------

  /// Companies/networks matching [query] (name + logo), for the studio picker.
  /// Thin pass-through to [TmdbService.searchCompany]; may throw
  /// [TmdbException] which the UI maps to the same typed degradation banner as a
  /// person/text search.
  Future<List<TmdbCompany>> searchCompanies(
    String query, {
    Locale? locale,
  }) =>
      _tmdbService.searchCompany(query, locale: locale);

  /// A selected studio's filmography, cross-referenced against the local
  /// catalogue. The exact shape of [searchByPerson]: pulls the studio's discover
  /// page, cross-references it against the full local catalogue by id +
  /// exact-title-in-both-languages (see [_localMatchesForCredits]), and runs the
  /// SAME [_crossReference] buckets/owner-dedup as search/multi (owned titles
  /// play, the rest become Discover). TMDb failures degrade to a typed
  /// [UnifiedSearchResults.tmdbFailure] instead of throwing.
  Future<UnifiedSearchResults> searchByCompany(
    TmdbCompany company, {
    Locale? locale,
  }) async {
    List<TmdbSearchResult> films = const [];
    TmdbFailure? failure;
    try {
      films = await _tmdbService.discoverByCompany(company, locale: locale);
    } on TmdbException catch (e) {
      failure = e.reason;
    } catch (_) {
      failure = TmdbFailure.network;
    }

    final localResults = await _localMatchesForCredits(films);
    final wishlistKeys = await TmdbWishlistService.getKeys();
    return _crossReference(
      films,
      localResults,
      wishlistKeys,
      failure: failure,
      // A studio's filmography is larger than a title search; raise the caps to
      // match the person-filmography view rather than the search/multi 10/15.
      withLocalCap: 40,
      tmdbOnlyCap: 60,
      localOnlyCap: 100,
    );
  }

  // --- Search by genre -----------------------------------------------------

  /// The distinct genre names present in the CURRENT playlist's VOD + series
  /// catalogue, sorted case-insensitively. LOCAL-ONLY: no TMDb call, no failure
  /// surface. Empty (never throws) without a current Xtream playlist — M3U items
  /// carry no `genre`.
  Future<List<String>> enumerateLocalGenres() async {
    final playlist = AppState.currentPlaylist;
    if (playlist == null || playlist.type != PlaylistType.xtream) {
      return const [];
    }
    return SearchRepository.instance.genres(playlist.id);
  }

  /// A page of owned titles in the CURRENT playlist that carry [genre] as one of
  /// its tokens (exact match: "Drama" never brings "Melodrama").
  Future<LocalSearchPage> localByGenre(
    String genre, {
    int offset = 0,
    int limit = 60,
  }) async {
    final playlist = AppState.currentPlaylist;
    if (playlist == null || playlist.type != PlaylistType.xtream) {
      return LocalSearchPage.empty;
    }
    return SearchRepository.instance
        .byGenre(playlist, genre, offset: offset, limit: limit);
  }

  // Memoized GLOBAL catalogue (every playlist), keyed by the set of playlist
  // ids. Browse fans out over ALL playlists' full VOD+series catalogue; without
  // this each Browse rebuild would re-read every row of every playlist on the UI
  // isolate. The key is the playlist-id set, NOT the active playlist: the global
  // catalogue is the same regardless of which playlist is active, so merely
  // switching the active playlist does not invalidate it. Adding/removing a
  // playlist changes the key → reload. (A content re-sync of an existing
  // playlist does NOT change the key — same staleness contract as
  // [_currentPlaylistCatalogue].)
  List<LocalContentMatch>? _globalCatalogueCache;
  AppDatabase? _globalCatalogueDb;
  String? _globalCatalogueCacheKey;

  /// The FULL VOD + series catalogue across ALL playlists, each item wrapped as
  /// a [LocalContentMatch] carrying its ORIGIN playlist — the exact shape
  /// [_searchAllLocal] returns, so a caller can play any item through
  /// [openLocalMatch] with the origin playlist's credentials. Fans out per
  /// playlist exactly like [_searchAllLocal] (Xtream reads the DB directly by
  /// playlist id; M3U reads its stored items), and memoizes the merged result.
  ///
  /// Cost: O(sum of every playlist's VOD+series rows) DB reads on first call,
  /// then cached. Live channels are excluded — Browse is movies+series only.
  /// Returns an empty list (never throws) when there are no playlists.
  Future<List<LocalContentMatch>> globalCatalogue() async {
    final playlists = await PlaylistService.getPlaylists();
    final key = playlists.map((p) => p.id).join('|');
    final db = DatabaseService.database;
    if (_globalCatalogueCacheKey == key &&
        identical(_globalCatalogueDb, db) &&
        _globalCatalogueCache != null) {
      return _globalCatalogueCache!;
    }
    final jobs = <Future<List<LocalContentMatch>>>[];
    for (final playlist in playlists) {
      jobs.add(playlist.type == PlaylistType.xtream
          ? _xtreamCatalogue(playlist)
          : _m3uCatalogue(playlist));
    }
    final results = await Future.wait(jobs);
    final out = results.expand((e) => e).toList();
    _globalCatalogueCache = out;
    _globalCatalogueDb = db;
    _globalCatalogueCacheKey = key;
    return out;
  }

  /// Drops the memoized global catalogue so the next [globalCatalogue] call
  /// re-reads every playlist from the DB. Called when a playlist's catalogue is
  /// re-synced (rows added/removed with the SAME playlist-id set, which the
  /// id-set cache key alone can't detect) so Browse never shows a title whose
  /// stream was deleted upstream until an app restart.
  void invalidateGlobalCatalogue() {
    _globalCatalogueCache = null;
    _globalCatalogueCacheKey = null;
  }

  /// One playlist's full Xtream VOD + series catalogue, wrapped as
  /// [LocalContentMatch] exactly like [_currentPlaylistCatalogue] and
  /// [_searchXtream] (so genre/date/tmdbId read the same `vodStream`/
  /// `seriesStream` the rest of the app builds). Reads the DB directly by
  /// playlist id, so it does NOT require the origin playlist to be the active
  /// one — the fan-out never repoints AppState.
  Future<List<LocalContentMatch>> _xtreamCatalogue(Playlist playlist) async {
    final db = DatabaseService.database;
    return [
      for (final m in await db.getVodStreamsByPlaylistId(playlist.id))
        SearchRepository.matchVod(playlist, m),
      for (final s in await db.getSeriesStreamsByPlaylistId(playlist.id))
        SearchRepository.matchSeries(playlist, s),
    ];
  }

  /// One M3U playlist's VOD + series items, wrapped as [LocalContentMatch] via
  /// the same builder the search path uses. Live channels are dropped
  /// (Browse is movies+series). M3U items carry no genre/tmdbId/createdAt, so
  /// downstream they degrade gracefully (no genre chip, no id-dedup, no date
  /// sort) — they still show and still play through the same M3U route.
  Future<List<LocalContentMatch>> _m3uCatalogue(Playlist playlist) async {
    final items =
        await DatabaseService.database.getM3uItemsByPlaylist(playlist.id);
    return [
      for (final item in items)
        if (item.contentType != ContentType.liveStream)
          SearchRepository.matchM3u(playlist, item),
    ];
  }

  /// The instant, local-only first paint of a progressive search. Everything
  /// found locally lands in `localOnly` (there is no TMDb yet to promote a row
  /// into `withLocal`), with `tmdbPending: true` so the UI shows a discover
  /// skeleton rather than concluding there are no TMDb results. The follow-up
  /// [search] call returns the reshuffled, final three buckets.
  Future<UnifiedSearchResults> searchLocalFirst(
    String query, {
    SearchFilter filter = SearchFilter.all,
  }) async {
    if (filter == SearchFilter.wishlist) {
      // Wishlist is a browse of saved TMDb items; there is no instant local
      // phase to show, so skip straight to the real result.
      return _wishlistAsResults(query);
    }
    final localResults = _filterLocal(await _searchAllLocal(query), filter)
        .toList(growable: false);
    return UnifiedSearchResults(
      withLocal: const [],
      tmdbOnly: const [],
      localOnly: localResults.take(15).toList(),
      tmdbPending: true,
    );
  }

  Iterable<TmdbSearchResult> _filterTmdb(
    Iterable<TmdbSearchResult> items,
    SearchFilter filter,
  ) {
    switch (filter) {
      case SearchFilter.movies:
        return items.where((t) => t.mediaType == TmdbMediaType.movie);
      case SearchFilter.tv:
        return items.where((t) => t.mediaType == TmdbMediaType.tv);
      case SearchFilter.live:
        // Live channels have no TMDb counterpart; the live filter is
        // local-only. Return nothing so no Discover row is built for it.
        return const [];
      case SearchFilter.all:
      case SearchFilter.wishlist:
      case SearchFilter.people:
      case SearchFilter.studio:
      // Genre is a local-only mode: it never runs the TMDb text pipeline, so
      // whatever reaches here (it won't in practice) is passed through like all.
      case SearchFilter.genre:
        return items;
    }
  }

  Iterable<LocalContentMatch> _filterLocal(
    Iterable<LocalContentMatch> items,
    SearchFilter filter,
  ) {
    switch (filter) {
      case SearchFilter.movies:
        return items.where((m) => m.content.contentType == ContentType.vod);
      case SearchFilter.tv:
        return items.where((m) => m.content.contentType == ContentType.series);
      case SearchFilter.live:
        return items
            .where((m) => m.content.contentType == ContentType.liveStream);
      case SearchFilter.all:
      case SearchFilter.wishlist:
      case SearchFilter.people:
      case SearchFilter.studio:
      // Genre mode filters the catalogue by genre itself (searchLocalByGenre),
      // not by content type, so it does not narrow here — passes through.
      case SearchFilter.genre:
        return items;
    }
  }

  /// Builds match objects already labelled with the strongest strength
  /// between [tmdb] and each candidate. Attaches a local copy to the card ONLY
  /// on a CONFIDENT match — a shared tmdb id, or an EXACT normalized title in
  /// either language — never on a mere substring. Ordered exact/id-first.
  List<LocalContentMatch> _findMatchesFor(
    TmdbSearchResult tmdb,
    List<LocalContentMatch> localResults,
  ) {
    final out = <LocalContentMatch>[];
    for (final match in localResults) {
      // A live channel whose name happens to look like a film/show title must
      // never be promoted into the TMDb "in your library" (withLocal) bucket:
      // it has no TMDb counterpart and plays through LiveStreamScreen. Skipping
      // it here means it is never added to matchedKeys, so it falls through to
      // the localOnly bucket in _crossReference.
      if (match.content.contentType == ContentType.liveStream) continue;
      // ID match takes precedence over any title match: a stored tmdb_id equal
      // to this result's id (same media type) is a title-independent, definitive
      // reconciliation. This is what fixes a translated-title owned movie
      // (e.g. local "Duna" vs TMDb "Dune") being duplicated as an un-owned
      // Discover card — the title classify() would return none there.
      if (_isIdMatch(match, tmdb)) {
        out.add(match.withStrength(MatchStrength.id));
        continue;
      }
      // A title-only match must ALSO agree on media type: a TMDb movie must not
      // claim a local series (or vice-versa) merely because a common leading word
      // makes the titles fuzzy-overlap. Without this, searching the FIRST word of
      // an owned show ("Rick" for "Rick y Morty") pulls in a TMDb movie literally
      // titled "Rick"; the owned series then fuzzy-matches that movie
      // ("rick y morty".contains("rick")), is hijacked into the movie's Discover
      // card, and vanishes as itself — so the first token appears to "find
      // nothing" while a later, unambiguous token ("morty") still hits. The id
      // match above is exempt: a persisted tmdb_id is a definitive, title- and
      // type-checked reconciliation on its own.
      if (!_typesLineUp(match.content.contentType, tmdb.mediaType)) continue;
      // Fallback for streams without a stored id: compare the local title
      // against BOTH the localized TMDb title and its original-language title,
      // taking the STRONGER (lowest-index) result. An English-original catalogue
      // reconciles with a localized TMDb title, and vice-versa.
      //
      // Only an EXACT normalized title (in either language) attaches — the loose
      // substring (fuzzy) branch is deliberately NOT accepted here. A short or
      // common title is a substring of many unrelated ones ("Invasión" ⊂
      // "Invasión Zombie", ⊂ "La invasión de los ladrones de cuerpos"), so a
      // substring rule vacuumed every one of them into the card's "Reproducir
      // desde" list even though they are DIFFERENT films. Genuine same-title
      // copies in another language or playlist are still recovered — by id, by
      // the original-language title, or by the exact-title/id variant-fold in
      // [_crossReference] — none of which need the substring branch.
      final strength = _bestClassify(match.content.name, tmdb);
      if (strength != MatchStrength.exact) continue;
      // Year-disambiguation for id-LESS copies: when the local title carries a
      // bracketed release year AND this TMDb result carries one, they must AGREE
      // to attach. Two distinct same-name films — "The Lion King (1994)" and
      // "(2019)" — both normalize-match the yearless TMDb title "The Lion King",
      // so without this each attaches to BOTH year-cards and the franchise
      // owner-dedup then collapses them onto ONE card, losing a film. Requiring
      // the tagged years to match routes each copy to its OWN year-card. Guarded
      // to fire only when BOTH sides expose a year: a yearless local title (the
      // common case) or a TMDb result with no release date attaches exactly as
      // before. The id branch above is exempt — a persisted tmdb_id is
      // definitive and needs no year check.
      final localYear = _taggedYear(match.content.name);
      if (localYear != null &&
          tmdb.releaseYear != null &&
          localYear != tmdb.releaseYear) {
        continue;
      }
      out.add(match.withStrength(strength));
    }
    out.sort((a, b) => a.strength.index.compareTo(b.strength.index));
    return out;
  }

  /// True when [match]'s persisted TMDb id equals [tmdb]'s id and the media
  /// types line up (movie↔vod, tv↔series). Streams without a stored id (id null
  /// or <= 0) never id-match, so they route to the title fallback.
  static bool _isIdMatch(LocalContentMatch match, TmdbSearchResult tmdb) {
    final localId = match.tmdbId;
    if (localId == null || localId <= 0 || localId != tmdb.id) return false;
    return _typesLineUp(match.content.contentType, tmdb.mediaType);
  }

  /// True when a local content type and a TMDb media type describe the same kind
  /// of work: movie ↔ vod, tv ↔ series. Live streams (and any other type) never
  /// line up with a TMDb film/show. Used to gate BOTH the id and the title
  /// reconciliation so a cross-type fuzzy title overlap can't claim a stream.
  static bool _typesLineUp(ContentType ct, TmdbMediaType mediaType) =>
      (mediaType == TmdbMediaType.movie && ct == ContentType.vod) ||
      (mediaType == TmdbMediaType.tv && ct == ContentType.series);

  /// The best local matches of every type for [query], most relevant first.
  Future<List<LocalContentMatch>> _searchAllLocal(String query) async {
    final repository = SearchRepository.instance;
    return [
      for (final (type, limit) in const [
        (ContentType.vod, 60),
        (ContentType.series, 60),
        (ContentType.liveStream, 20),
      ])
        ...(await repository.search(query, type: type, limit: limit)).items,
    ];
  }

  /// Wishlist as if it were a search result set. Useful for the "show me
  /// my saved titles" view. When [query] is non-empty we also filter
  /// in-memory by normalized title prefix/contains.
  Future<UnifiedSearchResults> _wishlistAsResults(String query) async {
    final wishlist = await TmdbWishlistService.getItems();
    final filtered = query.isEmpty
        ? wishlist
        : wishlist.where(
            (t) =>
                classify(t.title, query) != MatchStrength.none ||
                t.title.toLowerCase().contains(query.toLowerCase()),
          );

    final withLocal = <GlobalSearchResult>[];
    final tmdbOnly = <GlobalSearchResult>[];
    final items = filtered.toList(growable: false);
    // One lookup for the whole wishlist, by id and title.
    final localForItem = await _ownedCandidates(items);
    for (final t in items) {
      final matches = _findMatchesFor(t, localForItem);
      if (matches.isNotEmpty) {
        withLocal.add(
          GlobalSearchResult(
            tmdb: t,
            localMatches: matches,
            isWishlisted: true,
          ),
        );
      } else {
        tmdbOnly.add(
          GlobalSearchResult(
            tmdb: t,
            localMatches: const [],
            isWishlisted: true,
          ),
        );
      }
    }
    return UnifiedSearchResults(
      withLocal: withLocal,
      tmdbOnly: tmdbOnly,
      localOnly: const [],
    );
  }

  // --- Popular (Home rail) -------------------------------------------------

  /// The Home "Popular" rail, cross-referenced against the local catalogue but
  /// RANK-PRESERVING: unlike [_crossReference] (which reshuffles into three
  /// buckets and would lose TMDb's popularity order), this walks
  /// [TmdbService.popularMovies] in order and, for each title, cross-references
  /// against a local search. Owned titles (localMatches non-empty) play; the
  /// rest become Discover cards — the exact matching as search, minus the
  /// bucketing. A TMDb failure degrades to an empty list (the rail hides) rather
  /// than throwing, so Home never shows an error banner for this optional rail.
  Future<List<GlobalSearchResult>> popular(
    PopularWindow window, {
    int? year,
    Locale? locale,
  }) async {
    List<TmdbSearchResult> movies;
    try {
      movies =
          await _tmdbService.popularMovies(window, year: year, locale: locale);
    } on TmdbException {
      return const [];
    }
    return _rankPreservingCrossRef(movies);
  }

  /// Browse's "Populares por género": [popular], scoped to one genre chip.
  /// Resolves the localized [genreName] to a TMDb MOVIE genre id, then runs the
  /// SAME rank-preserving cross-reference as [popular]. MOVIES-ONLY, exactly
  /// like the Home rail (see [TmdbService.popularMovies]); a series-only genre
  /// name simply resolves to no movie id and degrades. Degrades to an EMPTY list
  /// — which the Browse section renders as "no popular row, just the local grid"
  /// — on every soft-failure path: no TMDb key, a chip name that maps to no TMDb
  /// genre in this language, an empty TMDb page, or any [TmdbException].
  Future<List<GlobalSearchResult>> popularByGenre(
    String genreName,
    PopularWindow window, {
    int? year,
    Locale? locale,
  }) async {
    int? genreId;
    try {
      genreId = await _tmdbService.genreIdForName(
        genreName,
        mediaType: TmdbMediaType.movie,
        locale: locale,
      );
    } on TmdbException {
      return const [];
    }
    if (genreId == null) return const [];

    List<TmdbSearchResult> movies;
    try {
      movies = await _tmdbService.popularMovies(
        window,
        year: year,
        genreId: genreId,
        locale: locale,
      );
    } on TmdbException {
      return const [];
    }
    return _rankPreservingCrossRef(movies);
  }

  /// Cross-references an ORDERED TMDb list against the local catalogue WITHOUT
  /// reshuffling (unlike [_crossReference]): each title keeps its TMDb rank,
  /// gains its owned local matches (if any) and its wishlist flag. Shared by
  /// [popular] and [popularByGenre] so both rails match identically.
  Future<List<GlobalSearchResult>> _rankPreservingCrossRef(
    List<TmdbSearchResult> tmdbItems,
  ) async {
    if (tmdbItems.isEmpty) return const [];
    final wishlistKeys = await TmdbWishlistService.getKeys();
    // One SQL lookup for the whole rail; it used to be a full search per title.
    final local = await _ownedCandidates(tmdbItems);
    final out = <GlobalSearchResult>[];
    for (final tmdb in tmdbItems) {
      final matches = _findMatchesFor(tmdb, local);
      out.add(GlobalSearchResult(
        tmdb: tmdb,
        localMatches: _foldSameTitleVariants(matches, local),
        isWishlisted:
            wishlistKeys.contains('${tmdb.id}|${tmdb.mediaType.name}'),
      ));
    }
    return out;
  }

  /// Attaches to [matched] the still-unmatched local streams that are the SAME
  /// logical title (share a [_variantKeys] key with a matched copy). The Popular
  /// rails cross-reference each title on its OWN local search, so unlike
  /// [_crossReference] they had no variant-folding step: a title owned as
  /// several distinct streams (two playlists, or several season-pack series_ids)
  /// showed only the copy that string/id-matched, and the others vanished from
  /// the detail sheet's "Reproducir desde" list. Fold them in the same way so a
  /// sheet opened from "Populares por género" lists ALL owned copies, exactly
  /// like search. Live streams are never folded (no TMDb counterpart).
  List<LocalContentMatch> _foldSameTitleVariants(
    List<LocalContentMatch> matched,
    List<LocalContentMatch> local,
  ) {
    if (matched.isEmpty) return matched;
    final keys = <String>{for (final m in matched) ..._variantKeys(m)};
    final have = <String>{for (final m in matched) m.dedupKey};
    final out = List<LocalContentMatch>.from(matched);
    for (final cand in local) {
      if (cand.content.contentType == ContentType.liveStream) continue;
      if (have.contains(cand.dedupKey)) continue;
      if (_variantKeys(cand).any(keys.contains)) {
        out.add(cand.withStrength(MatchStrength.fuzzy));
        have.add(cand.dedupKey);
      }
    }
    return out;
  }

  Future<List<TmdbSearchResult>> getWishlist() =>
      TmdbWishlistService.getItems();

  // Per-variant season-count cache, keyed by playlist id + series id (NOT by
  // title): a logical title can be owned as several series_ids that each pack a
  // different season range, so the count is fetched and cached per stream. A
  // cached null means "fetched, but unknown" — it is not refetched.
  final Map<String, int?> _seasonCountCache = {};

  /// The number of seasons an owned SERIES variant packs, read from the origin
  /// playlist's Xtream `get_series_info`. Lets the search detail sheet label
  /// each "Reproducir desde" row with its season count so a user can tell the
  /// 7-season copy from the 1-season one and pick deliberately. Returns null — an
  /// unknown count the row renders as a plain playlist label — for movies, M3U
  /// or live content, an empty query, or ANY fetch that fails or comes back
  /// empty; it NEVER throws, so a slow or dead provider leaves the row playable
  /// instead of blocking the sheet. Cached per playlist+series id, so reopening
  /// the sheet (or a second variant of the same stream) does not refetch.
  Future<int?> seasonCountFor(LocalContentMatch match) async {
    if (match.content.contentType != ContentType.series) return null;
    if (match.playlist.type != PlaylistType.xtream) return null;
    final seriesId = match.content.id.toString();
    if (seriesId.isEmpty) return null;
    final key = '${match.playlist.id}|$seriesId';
    if (_seasonCountCache.containsKey(key)) return _seasonCountCache[key];
    int? count;
    try {
      final repo = IptvRepository(
        ApiConfig(
          baseUrl: match.playlist.url ?? '',
          username: match.playlist.username ?? '',
          password: match.playlist.password ?? '',
        ),
        match.playlist.id,
      );
      count = _seasonCount(await repo.getSeriesInfo(seriesId));
    } catch (_) {
      count = null;
    }
    _seasonCountCache[key] = count;
    return count;
  }

  /// The season count for a fetched series-info response, drawn from BOTH the
  /// declared `seasons` and the loaded `episodes`. Null when neither carries a
  /// real season.
  static int? _seasonCount(SeriesDetailResponse? info) {
    if (info == null) return null;
    return seasonCountFromNumbers(
      info.episodes.map((e) => e.season),
      info.seasons.map((s) => s.seasonNumber),
    );
  }

  /// Robust season count from the season numbers a provider exposes on its
  /// episodes and its declared seasons. Two failure modes of a naive
  /// "distinct episode seasons" count are fixed here:
  ///  - **Season 0 (specials)** is excluded, so a specials entry never inflates
  ///    "9 temporadas" to 10 nor is mistaken for a real season.
  ///  - **Gaps / an announced-but-empty last season**: a provider can declare 9
  ///    seasons while only 1..8 have episodes loaded in get_series_info, which
  ///    made the old `episodes.toSet().length` report 8. Taking the MAX of the
  ///    distinct episode-season count, the distinct declared-season count and
  ///    the HIGHEST season number seen anywhere reflects the provider's real
  ///    number (9) and is robust to non-contiguous numbering.
  /// Returns null when no real (>=1) season is present in either source.
  @visibleForTesting
  static int? seasonCountFromNumbers(
    Iterable<int> episodeSeasons,
    Iterable<int> declaredSeasonNumbers,
  ) {
    final eps = episodeSeasons.where((n) => n >= 1).toSet();
    final declared = declaredSeasonNumbers.where((n) => n >= 1).toSet();
    if (eps.isEmpty && declared.isEmpty) return null;
    final highest =
        [...eps, ...declared].fold<int>(0, (m, n) => n > m ? n : m);
    return [eps.length, declared.length, highest]
        .reduce((a, b) => a > b ? a : b);
  }

  Future<TmdbDetailResult> getDetail(
    TmdbSearchResult item, {
    Locale? locale,
    bool withCredits = false,
  }) =>
      _tmdbService.detail(
        item.id,
        item.mediaType,
        locale: locale,
        withCredits: withCredits,
      );

  /// Switches the global AppState so [navigateByContentType] will use the
  /// correct repository when the caller navigates next. This is a synchronous
  /// method by design — the caller is expected to call it and navigate in
  /// the same event-loop tick so two rapid taps cannot interleave.
  void openLocalMatch(LocalContentMatch match) => repointTo(match.playlist);

  /// Points the global AppState (current playlist + its repository) at
  /// [playlist]. Extracted from [openLocalMatch] so a caller that temporarily
  /// repointed to an item's ORIGIN playlist to play it can RESTORE the active
  /// playlist afterwards (rebuilding the repo too) — e.g. Browse restores the
  /// user's active playlist when the player route pops, so Home's
  /// continue-watching reload and a favorite toggle target the right list.
  void repointTo(Playlist playlist) {
    AppState.currentPlaylist = playlist;
    if (playlist.type == PlaylistType.xtream) {
      AppState.xtreamCodeRepository = IptvRepository(
        ApiConfig(
          baseUrl: playlist.url ?? '',
          username: playlist.username ?? '',
          password: playlist.password ?? '',
        ),
        playlist.id,
      );
    } else {
      AppState.m3uRepository = M3uRepository();
    }
  }
}
