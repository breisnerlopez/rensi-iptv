import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';

import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';

/// Pure "is there a next episode?" predicate, shared by the player widget's
/// `_hasNextEpisode` getter and this button so both agree on visibility.
///
/// True only for a series episode that has a queue and is not already sitting
/// on the last item. Live streams and movies have no "next episode", a null
/// queue means there is nothing to advance into, and the last item has no
/// successor.
bool hasNextEpisode({
  required ContentType? contentType,
  required List<ContentItem>? queue,
  required int currentIndex,
}) {
  if (contentType != ContentType.series) return false;
  if (queue == null) return false;
  return currentIndex >= 0 && currentIndex < queue.length - 1;
}

/// Mobile/desktop player-control button that jumps to the next queue item
/// (next episode) without waiting for the current one to finish.
///
/// It renders only when [hasNextEpisode] is true. Advancing reuses the exact
/// same path the in-app episode picker uses: it emits
/// `player_content_item_index_changed`, which PlayerWidget turns into a
/// `_player.jump(index)` for non-live content — the same media_kit playlist
/// advance that the end-of-file auto-advance drives — so index, contentItem,
/// history and PlayerState all update through one consistent code path.
class VideoNextEpisodeWidget extends StatefulWidget {
  const VideoNextEpisodeWidget({super.key});

  @override
  State<VideoNextEpisodeWidget> createState() => _VideoNextEpisodeWidgetState();
}

class _VideoNextEpisodeWidgetState extends State<VideoNextEpisodeWidget> {
  StreamSubscription<int>? _indexSub;
  StreamSubscription<ContentItem>? _itemSub;

  @override
  void initState() {
    super.initState();
    // The current index/content changes as the queue advances; rebuild so the
    // button hides once the last item is reached.
    _indexSub = EventBus()
        .on<int>('player_content_item_index')
        .listen((_) => _rebuild());
    _itemSub = EventBus()
        .on<ContentItem>('player_content_item')
        .listen((_) => _rebuild());
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _indexSub?.cancel();
    _itemSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasNext = hasNextEpisode(
      contentType: PlayerState.currentContent?.contentType,
      queue: PlayerState.queue,
      currentIndex: PlayerState.currentIndex,
    );
    if (!hasNext) return const SizedBox.shrink();

    return IconButton(
      tooltip: context.loc.next_episode,
      icon: const Icon(Icons.skip_next, color: Colors.white),
      onPressed: () {
        EventBus().emit(
          'player_content_item_index_changed',
          PlayerState.currentIndex + 1,
        );
      },
    );
  }
}

/// Rótulo del aviso «Siguiente episodio» del móvil. Con los detalles
/// encendidos y la duración del siguiente conocida, añade debajo cuánto dura y
/// a qué hora acabarías («Siguiente: 43 min · acabarías a las 0:31»).
class NextEpisodePromptLabel extends StatelessWidget {
  const NextEpisodePromptLabel({
    super.key,
    required this.next,
    required this.remaining,
    this.speed = 1,
  });

  /// El episodio que sigue en la cola, si lo hay.
  final ContentItem? next;

  /// Lo que queda del episodio actual.
  final Duration remaining;
  final double speed;

  @override
  Widget build(BuildContext context) {
    // Sobre el vídeo: siempre la paleta oscura.
    final c = RensiColors.dark();
    final title = Text(
      context.loc.next_episode,
      style: TextStyle(color: c.text, fontWeight: FontWeight.w600),
    );
    // La compuerta (`alma_detalles`) va dentro de la fachada.
    final clock = Alma.of(context)
        .nextEpisode(next?.duration, remaining: remaining, speed: speed);
    if (clock == null) return title;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title,
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: AlmaVisible(
            child: Text(
              clock,
              key: const ValueKey('touch_next_clock'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: RensiType.of(context).caption.copyWith(color: c.text2),
            ),
          ),
        ),
      ],
    );
  }
}
