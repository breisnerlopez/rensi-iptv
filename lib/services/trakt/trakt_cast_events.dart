import 'package:rensi_iptv/services/cast/cast_events.dart';

import 'trakt_cast.dart';

/// El casting de la app como fuente para Trakt.
class CastEventsTraktSource implements TraktCastSource {
  @override
  late final Stream<TraktCastEvent> events =
      CastEvents.stream.map((e) => TraktCastEvent(
            type: switch (e.type) {
              CastEventType.started => TraktCastEventType.started,
              CastEventType.progress ||
              CastEventType.resumed =>
                TraktCastEventType.playing,
              CastEventType.paused => TraktCastEventType.paused,
              CastEventType.stopped => TraktCastEventType.stopped,
              CastEventType.completed => TraktCastEventType.completed,
            },
            streamId: e.item.historyKey,
            contentType: e.contentType,
            playlistId: e.playlistId,
            position: Duration(milliseconds: e.posMs),
            duration: Duration(milliseconds: e.durMs),
            at: e.watchedAt,
            reports: e.reportsToTrakt,
            onThisDevice: e.role == CastRole.tv,
            title: e.item.title,
            private: e.private,
          ));

  @override
  bool get receiving => CastEvents.sessionActive;

  @override
  set isConnected(bool Function() value) => CastTrakt.isConnected = value;
}
