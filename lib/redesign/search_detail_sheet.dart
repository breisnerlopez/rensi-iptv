import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/global_search_service.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';
import 'package:rensi_iptv/widgets/tmdb_cast_rail.dart';

/// Bottom sheet shown when a search result is tapped.
///
/// Two shapes, decided by [GlobalSearchResult.localMatches]:
///  - OWNED (matches present) -> a "Play from" list, one focusable row per
///    playlist that carries the title; tapping plays that copy and closes.
///  - NOT OWNED (tmdbOnly)    -> synopsis/rating and a single primary action:
///    the wishlist toggle. No play affordance.
///
/// The rich synopsis/genres come from [GlobalSearchService.getDetail], fetched
/// once; while it resolves (or if it throws) the header — poster, title, year,
/// rating, type — still renders from the already-known [TmdbSearchResult], so
/// the sheet is never a blank loader and never a hard error.
/// Collapses a title's owned matches to the DISTINCT playable copies, dropping
/// only truly-identical rows — never one row per playlist.
///
/// A single logical title is often owned as several distinct streams: two
/// playlists that both carry it, OR several series_ids inside ONE playlist that
/// pack different season ranges (a 1-, a 6- and a 7-season copy of the same
/// show). Each is independently playable and must appear as its own "Reproducir
/// desde" row so the user can pick the copy they want (e.g. the 7-season one);
/// collapsing to one-per-playlist hid the extras and the user could never reach
/// them. Only a stream reconciled into the list twice — same
/// [LocalContentMatch.dedupKey] (same playlist AND same stream id AND type) — is
/// folded. The service orders matches strongest-first, so the first occurrence
/// kept is the most playable. Pure and order-stable so it is unit-testable
/// without a widget pump.
List<LocalContentMatch> dedupMatchesByStream(List<LocalContentMatch> matches) {
  final seen = <String>{};
  final out = <LocalContentMatch>[];
  for (final m in matches) {
    if (seen.add(m.dedupKey)) out.add(m);
  }
  return out;
}

class SearchDetailSheet extends StatelessWidget {
  const SearchDetailSheet({
    super.key,
    required this.result,
    required this.service,
    required this.onPlayLocal,
    required this.onToggleWishlist,
    this.onActorTap,
  });

  final GlobalSearchResult result;
  final GlobalSearchService service;

  /// Play a chosen owned copy. The caller switches AppState + navigates.
  final void Function(LocalContentMatch) onPlayLocal;

  /// Toggle the wishlist for this TMDb title; resolves to the new saved state.
  /// Zero-arg by contract — the caller already closes over the result, and the
  /// sheet reflects the returned bool on its own icon.
  final Future<bool> Function() onToggleWishlist;

  /// Tapping a cast member opens their filmography. The sheet pops itself first
  /// (see [_SheetBodyState]) so search opens over the originating surface, not
  /// stacked behind a modal sheet. Null leaves the cast avatars inert.
  final ValueChanged<TmdbCredit>? onActorTap;

  static Future<void> show(
    BuildContext context, {
    required GlobalSearchResult result,
    required GlobalSearchService service,
    required void Function(LocalContentMatch) onPlayLocal,
    required Future<bool> Function() onToggleWishlist,
    ValueChanged<TmdbCredit>? onActorTap,
  }) {
    return remoteNavigable(context, () => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      // Dimmed scrim; the sheet paints its own rounded surface.
      barrierColor: RensiColors.of(context).scrim,
      builder: (_) => RensiTextScale(
        child: FocusTraversalGroup(
          policy: RensiTraversalPolicy(),
          child: SearchDetailSheet(
            result: result,
            service: service,
            onPlayLocal: onPlayLocal,
            onToggleWishlist: onToggleWishlist,
            onActorTap: onActorTap,
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    // The public type is StatelessWidget (fixed by the contract), but the body
    // owns a getDetail future and an optimistic wishlist flag, so it lives in a
    // private StatefulWidget.
    return _SheetBody(
      result: result,
      service: service,
      onPlayLocal: onPlayLocal,
      onToggleWishlist: onToggleWishlist,
      onActorTap: onActorTap,
    );
  }
}

class _SheetBody extends StatefulWidget {
  const _SheetBody({
    required this.result,
    required this.service,
    required this.onPlayLocal,
    required this.onToggleWishlist,
    this.onActorTap,
  });

  final GlobalSearchResult result;
  final GlobalSearchService service;
  final void Function(LocalContentMatch) onPlayLocal;
  final Future<bool> Function() onToggleWishlist;
  final ValueChanged<TmdbCredit>? onActorTap;

  @override
  State<_SheetBody> createState() => _SheetBodyState();
}

class _SheetBodyState extends State<_SheetBody> {
  late Future<TmdbDetailResult?> _detail;
  late bool _wishlisted;
  bool _toggling = false;

  bool _detailStarted = false;

  @override
  void initState() {
    super.initState();
    _wishlisted = widget.result.isWishlisted;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Fetch once, in didChangeDependencies so the app locale can be read from
    // the InheritedWidget (not available in initState). Threading the locale
    // makes getDetail() request the overview/genres in the app language instead
    // of defaulting to en-US. getDetail can throw on a TMDb failure; swallow it
    // to null so the sheet degrades to the header-only view rather than erroring.
    if (_detailStarted) return;
    _detailStarted = true;
    final locale = Localizations.localeOf(context);
    _detail = widget.service
        // withCredits: the sheet renders a cast rail, which needs the credits
        // block; detail() caches the withCredits variant separately.
        .getDetail(widget.result.tmdb, locale: locale, withCredits: true)
        .then<TmdbDetailResult?>((d) => d)
        .catchError((_) => null);
  }

  bool get _owned => widget.result.localMatches.isNotEmpty;

  Future<void> _toggleWishlist() async {
    if (_toggling) return;
    setState(() {
      _toggling = true;
      _wishlisted = !_wishlisted; // optimistic
    });
    try {
      final saved = await widget.onToggleWishlist();
      if (mounted) setState(() => _wishlisted = saved);
    } catch (_) {
      if (mounted) setState(() => _wishlisted = !_wishlisted); // revert
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  void _play(LocalContentMatch match) {
    // Close the sheet FIRST, THEN play. onPlayLocal pushes the movie/series
    // route on the same navigator this sheet lives on; popping AFTER the push
    // would pop the route we just opened, so the tap looked like a no-op. Same
    // pop-first ordering the cast-rail actor tap uses above.
    Navigator.of(context).maybePop();
    widget.onPlayLocal(match);
  }

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final media = MediaQuery.of(context);
    final tv = m.isTv;

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        // Cap the sheet so it never eats the whole screen; the visible scrim is
        // the implicit "tap outside / BACK to dismiss" affordance.
        constraints: BoxConstraints(
          maxHeight: media.size.height * (tv ? 0.9 : 0.86),
          maxWidth: tv ? 720 : RensiPanelWidth.tabletSheet,
        ),
        child: Material(
          color: c.surface,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: RensiRadius.sheetTopOnly,
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: RensiSpace.s5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FutureBuilder<TmdbDetailResult?>(
                    future: _detail,
                    builder: (context, snap) => _header(context, snap.data),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                    child: FutureBuilder<TmdbDetailResult?>(
                      future: _detail,
                      builder: (context, snap) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _titleBlock(context, snap.data),
                          const SizedBox(height: 12),
                          _synopsis(context, snap),
                          const SizedBox(height: 18),
                          // Actions before the cast: with a remote, the thing
                          // you came for must not sit below a row of actors.
                          if (_owned)
                            _playFromSection(context)
                          else
                            _wishlistOnlySection(context),
                          _castSection(context, snap.data),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --- pieces --------------------------------------------------------------

  /// Art faded into the sheet. On TV a strip, not 16:9: at 720 dp wide that
  /// would be 405 of the 540 dp available and push the actions off screen.
  Widget _header(BuildContext context, TmdbDetailResult? detail) {
    final t = widget.result.tmdb;
    final c = RensiColors.of(context);
    final tv = RensiFormFactor.of(context).isTv;
    // The search result only carries the vertical poster; the landscape backdrop
    // arrives with the detail.
    final hasBackdrop = detail?.backdropPath?.isNotEmpty ?? false;
    final art = hasBackdrop
        ? detail!.backdropUrl
        : (t.backdropPosterUrl.isNotEmpty ? t.backdropPosterUrl : null);
    final body = Stack(
      fit: StackFit.expand,
      children: [
        if (art == null)
          ColoredBox(color: RensiTitleArt.tintOf(t.title))
        else
          RensiArtwork(
            url: art,
            title: '',
            radius: 0,
            alignment: const Alignment(0, -0.5),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [c.surface.withValues(alpha: 0), c.surface],
              stops: const [0.4, 1],
            ),
          ),
        ),
      ],
    );
    return tv || art == null
        ? SizedBox(height: tv ? 150 : 96, child: body)
        : AspectRatio(aspectRatio: 16 / 9, child: body);
  }

  Widget _titleBlock(BuildContext context, TmdbDetailResult? detail) {
    final t = widget.result.tmdb;
    final loc = context.loc;
    final year = t.releaseYear;
    final genres = detail?.genres ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            t.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: RensiType.of(context)
                .display
                .copyWith(color: RensiColors.of(context).text),
          ),
        ),
        const SizedBox(height: 8),
        DetailMetaLine(
          rating: t.voteAverage > 0 ? t.voteAverage : null,
          texts: [
            if (year != null && year.isNotEmpty) year,
            t.mediaType == TmdbMediaType.movie
                ? loc.search_filter_movies
                : loc.search_filter_tv,
            if (genres.isNotEmpty) genres.join(', '),
          ],
        ),
      ],
    );
  }

  Widget _synopsis(
    BuildContext context,
    AsyncSnapshot<TmdbDetailResult?> snap,
  ) {
    final loading = snap.connectionState != ConnectionState.done;
    final overview = snap.data?.overview ?? widget.result.tmdb.overview;
    final text = overview == null || overview.trim().isEmpty ? null : overview;
    // Nothing to say and nothing coming: no "no synopsis" line here, the sheet
    // is about where to play it.
    if (text == null && !loading) return const SizedBox.shrink();
    return DetailSynopsis(
      text: text,
      loading: loading,
      maxLines: 4,
      style: RensiType.of(context).bodyLarge,
      onOpen: () => showDetailInfo(
        context,
        title: widget.result.tmdb.title,
        text: text,
      ),
    );
  }

  /// "Reparto" section: the shared [TmdbCastRail], shown only when the resolved
  /// detail carries a cast.
  Widget _castSection(BuildContext context, TmdbDetailResult? detail) {
    final cast = detail?.cast ?? const <TmdbCredit>[];
    if (cast.where((c) => c.name.isNotEmpty).isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.loc.cast, style: RensiType.of(context).heading),
          const SizedBox(height: 8),
          TmdbCastRail(
            cast: cast,
            onActorTap: widget.onActorTap == null
                ? null
                : (credit) {
                    // Pop the sheet FIRST, then let the host open search, so the
                    // filmography lands over the originating surface instead of
                    // behind this modal route.
                    final tap = widget.onActorTap!;
                    Navigator.of(context).maybePop();
                    tap(credit);
                  },
          ),
        ],
      ),
    );
  }

  Widget _playFromSection(BuildContext context) {
    // One row per DISTINCT owned copy — every season-pack variant within a
    // playlist AND every playlist that carries the title — so the user can pick
    // the exact copy (e.g. the 7-season one). Only a stream reconciled into the
    // list twice (identical dedupKey) is folded; the service orders matches
    // strongest-first, so the kept copy is the most playable.
    final matches = dedupMatchesByStream(widget.result.localMatches);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.loc.search_play_from,
          style: RensiType.of(context).heading,
        ),
        const SizedBox(height: 8),
        for (final (i, match) in matches.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _PlayFromRow(
              // Keyed by the stream identity so each variant keeps its own
              // async season-count state across rebuilds (two rows for the same
              // show must not share or overwrite each other's label).
              key: ValueKey(match.dedupKey),
              match: match,
              service: widget.service,
              // First row grabs focus on TV so the D-pad lands somewhere.
              autofocus: RensiFormFactor.of(context).isTv && i == 0,
              onTap: () => _play(match),
            ),
          ),
      ],
    );
  }

  Widget _wishlistOnlySection(BuildContext context) {
    final loc = context.loc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          // Reflect the actual saved state: once saved, the button offers to
          // remove, so the body must not still say "not in your lists, save it".
          _wishlisted
              ? loc.search_in_wishlist_body
              : loc.search_not_available_body,
          style: RensiType.of(context)
              .bodyLarge
              .copyWith(color: RensiColors.of(context).text2),
        ),
        const SizedBox(height: 14),
        RensiButton.primary(
          // `loading` and not a null callback: disabling it would drop the
          // focus while the save is in flight.
          loading: _toggling,
          autofocus: RensiFormFactor.of(context).isTv,
          icon: _wishlisted ? RensiIcons.myListOn : RensiIcons.myList,
          label: _wishlisted
              ? loc.search_remove_from_wishlist
              : loc.search_add_to_wishlist,
          onPressed: _toggleWishlist,
        ),
      ],
    );
  }
}

/// A single "play from `<playlist>`" row: focusable, RTL-safe.
///
/// The primary line is the origin playlist's name; a secondary line labels the
/// copy so two variants of the same show are distinguishable — for a SERIES it
/// shows the season count fetched lazily from the origin playlist's
/// `get_series_info` (a placeholder while it resolves, nothing when the count is
/// unknown). Movies/M3U carry no season line. The fetch is per-variant, cached
/// in the service, and resilient: a failure leaves the row playable with no
/// season label and never blocks the sheet.
class _PlayFromRow extends StatefulWidget {
  const _PlayFromRow({
    super.key,
    required this.match,
    required this.service,
    required this.onTap,
    this.autofocus = false,
  });

  final LocalContentMatch match;
  final GlobalSearchService service;
  final VoidCallback onTap;
  final bool autofocus;

  @override
  State<_PlayFromRow> createState() => _PlayFromRowState();
}

class _PlayFromRowState extends State<_PlayFromRow> {
  // null while a series count is still loading; resolved to the count or, on an
  // unknown/failed fetch, stays absent (no season line). Movies never load.
  int? _seasons;
  bool _loadingSeasons = false;

  bool get _isSeries =>
      widget.match.content.contentType == ContentType.series;

  @override
  void initState() {
    super.initState();
    // Kick off the per-variant season fetch lazily as the row mounts. Only for
    // series; the service short-circuits movies/M3U to null anyway, but avoiding
    // the await keeps the row from ever showing a spinner for a movie.
    if (_isSeries) {
      _loadingSeasons = true;
      widget.service.seasonCountFor(widget.match).then((count) {
        if (!mounted) return;
        setState(() {
          _seasons = count;
          _loadingSeasons = false;
        });
      });
    }
  }

  /// The secondary label: "N Temporadas" once known, a soft placeholder while a
  /// series count loads, and null (line hidden) for movies or an unknown count —
  /// so a failed fetch degrades to just the playlist name, never a stuck spinner.
  String? _seasonLabel(BuildContext context) {
    if (_seasons != null) return '$_seasons ${context.loc.seasons}';
    if (_isSeries && _loadingSeasons) return '… ${context.loc.seasons}';
    return null;
  }

  @override
  Widget build(BuildContext context) => RensiListRow(
        title: widget.match.playlist.name,
        subtitle: _seasonLabel(context),
        icon: RensiIcons.play,
        chevron: true,
        fill: RensiColors.of(context).surface2,
        autofocus: widget.autofocus,
        onPressed: widget.onTap,
      );
}
