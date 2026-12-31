import 'package:flutter/material.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/screens/detail/detail_player_page.dart';
import 'package:rensi_iptv/screens/detail/detail_services.dart';
import 'package:rensi_iptv/screens/detail/series_detail_model.dart';
import 'package:rensi_iptv/screens/detail/series_detail_screen.dart'
    show episodeItem;

/// Reproduce un episodio directamente («Seguir viendo»), con la serie detrás en
/// orden de visionado para que el siguiente encadene.
class EpisodeScreen extends StatefulWidget {
  const EpisodeScreen({
    super.key,
    required this.seriesInfo,
    required this.seasons,
    required this.episodes,
    required this.contentItem,
    this.watchHistory,
  });

  final SeriesInfosData? seriesInfo;
  final List<SeasonsData> seasons;
  final List<EpisodesData> episodes;
  final ContentItem contentItem;
  final WatchHistory? watchHistory;

  @override
  State<EpisodeScreen> createState() => _EpisodeScreenState();
}

class _EpisodeScreenState extends State<EpisodeScreen> {
  List<ContentItem>? _queue;
  late ContentItem _item = widget.contentItem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_queue != null) return;
    final loc = context.loc;
    final detail = DetailServices.instance.seriesFromParts(
      ContentItem(widget.contentItem.seriesId ?? '', '', '', ContentType.series),
      widget.seriesInfo,
      widget.episodes,
    );
    final i =
        detail.episodes.indexWhere((e) => e.id == widget.contentItem.id);
    // El episodio ya no está en la lista del proveedor: se reproduce suelto.
    if (i < 0) {
      _queue = [widget.contentItem];
      return;
    }
    _queue = [
      for (final e in playbackQueue(detail.episodes, detail.episodes[i]))
        episodeItem(loc, detail.name, e),
    ];
    _item = _queue!.firstWhere((q) => q.id == widget.contentItem.id);
  }

  @override
  Widget build(BuildContext context) =>
      DetailPlayerPage(item: _item, queue: _queue!);
}
