import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/event_bus.dart';

/// El usuario marcó o desmarcó algo como visto (película, episodio, temporada o
/// serie), o deshizo haberlo hecho. Lo escucha `TraktService`; ver una cosa o
/// quitarla del historial no pasa por aquí.
class WatchedMark {
  const WatchedMark({
    this.watched = const [],
    this.unwatched = const [],
    this.undo = false,
  });

  static const event = 'watched_marked';

  final List<WatchHistory> watched;
  final List<WatchHistory> unwatched;

  /// Solo se deshace en Trakt lo que la marca anterior llegó a cambiar allí.
  final bool undo;

  void emit() {
    if (watched.isEmpty && unwatched.isEmpty) return;
    EventBus().emit(event, this);
  }
}
