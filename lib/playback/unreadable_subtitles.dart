import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';

/// ¿Trae el título subtítulos, pero ninguno que el motor sepa leer?
bool hasOnlyUnreadableSubtitles(Iterable<SubtitleTrack> tracks) {
  final real = tracks.where((t) => t.id != 'auto' && t.id != 'no');
  return real.isNotEmpty &&
      !real.any((t) => EngineFeatures.current.canShowSubtitle(t.codec));
}
