import 'package:flutter/material.dart';

import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/widgets/tmdb_cast_rail.dart';
import 'package:rensi_iptv/widgets/tmdb_lookup.dart';

export 'package:rensi_iptv/widgets/tmdb_lookup.dart' show resolveTmdbDetail;

/// Weaves TMDb enrichment (cast photos, a richer overview, a trailer-key
/// fallback) into an IPTV movie/series detail screen.
///
/// It NEVER blocks the host screen and NEVER surfaces an error: while it
/// resolves, and on any failure (no key, rejected key, rate-limited, http,
/// network, or simply no confident match), it renders [SizedBox.shrink]. The
/// host's own content and its play button are entirely independent of this.
///
/// Matching:
///  * If [tmdbId] is present it is trusted directly (movies carry it in the raw
///    VOD info).
///  * Otherwise it falls back to a title+year search against the typed endpoint
///    and picks a CONFIDENT match only — an exact normalized-title match, or a
///    fuzzy title whose year also matches. No confident match → renders nothing,
///    so the wrong film's cast is never shown.
class TmdbEnrichment extends StatefulWidget {
  const TmdbEnrichment({
    super.key,
    required this.title,
    required this.mediaType,
    required this.locale,
    this.year,
    this.tmdbId,
    this.existingOverview,
    this.onTrailerKey,
    this.onActorTap,
    this.onResolved,
  });

  final String title;
  final TmdbMediaType mediaType;
  final Locale locale;
  final int? year;
  final int? tmdbId;

  /// The overview the host already renders (from the IPTV plot). When it is
  /// empty, this widget fills the gap with the TMDb overview; when the host
  /// already has one, the TMDb overview is not repeated.
  final String? existingOverview;

  /// Invoked once with the best TMDb YouTube trailer key (or null) so the host's
  /// existing trailer button can use it as a fallback source.
  final ValueChanged<String?>? onTrailerKey;

  /// Forwarded to the [TmdbCastRail]: tapping a cast member opens their
  /// filmography. Null (the default) leaves the avatars inert/non-focusable.
  final ValueChanged<TmdbCredit>? onActorTap;

  /// Invoked once after the TMDb future resolves, with whether a non-empty cast
  /// was found (`detail != null && detail.cast.isNotEmpty`). Lets the host hide
  /// its own native cast block when this rail will render one — and keep it when
  /// enrichment renders nothing (no key / no match).
  final ValueChanged<bool>? onResolved;

  @override
  State<TmdbEnrichment> createState() => _TmdbEnrichmentState();
}

class _TmdbEnrichmentState extends State<TmdbEnrichment> {
  late Future<TmdbDetailResult?> _future;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant TmdbEnrichment old) {
    super.didUpdateWidget(old);
    // Only re-resolve (and re-notify the trailer key) when the match inputs
    // actually change. A parent setState triggered by our own onTrailerKey
    // callback keeps the inputs identical, so this must NOT restart the fetch.
    if (old.tmdbId != widget.tmdbId ||
        old.title != widget.title ||
        old.year != widget.year ||
        old.mediaType != widget.mediaType ||
        old.locale != widget.locale) {
      _start();
    }
  }

  void _start() {
    _future = resolveTmdbDetail(
      title: widget.title,
      mediaType: widget.mediaType,
      locale: widget.locale,
      year: widget.year,
      tmdbId: widget.tmdbId,
    );
    _future.then((detail) {
      if (!mounted) return;
      widget.onTrailerKey?.call(detail?.bestTrailer?.key);
      final hasCast =
          detail != null && detail.cast.any((c) => c.name.isNotEmpty);
      widget.onResolved?.call(hasCast);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TmdbDetailResult?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final detail = snapshot.data;
        if (detail == null) return const SizedBox.shrink();

        final cast =
            detail.cast.where((c) => c.name.isNotEmpty).take(20).toList();
        final hostOverview = widget.existingOverview?.trim() ?? '';
        final tmdbOverview = detail.overview?.trim() ?? '';
        final showOverview = hostOverview.isEmpty && tmdbOverview.isNotEmpty;

        if (cast.isEmpty && !showOverview) return const SizedBox.shrink();

        final theme = Theme.of(context);
        // Own the bottom gap so the host can drop the widget in unconditionally:
        // when nothing renders it is a zero-size shrink with no phantom spacing.
        return Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showOverview) ...[
              Text(
                context.loc.description,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tmdbOverview,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: Colors.white,
                  height: 1.5,
                ),
              ),
              if (cast.isNotEmpty) const SizedBox(height: 24),
            ],
            if (cast.isNotEmpty) ...[
              Text(
                context.loc.cast,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 12),
              // Same rail, now shared with the global-search detail sheet.
              // Explicit white keeps the exact look on this dark backdrop.
              TmdbCastRail(
                cast: cast,
                nameColor: Colors.white,
                characterColor: Colors.white54,
                onActorTap: widget.onActorTap,
              ),
            ],
          ],
          ),
        );
      },
    );
  }
}

