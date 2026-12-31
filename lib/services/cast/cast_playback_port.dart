// Costura entre el receptor de casting y lo que reproduce en la TV.
//
// CastReceiverSession solo habla con esta interfaz: en la app la implementa
// PlayerWidgetCastPort sobre el reproductor real; en los tests y en
// tool/cast_probe.dart, un reproductor simulado. Dart puro.
import 'cast_protocol_v2.dart';
import 'cast_receiver_server.dart';

sealed class CastPortEvent {
  const CastPortEvent();
}

/// Posición y duración actuales (ms). Puede llegar varias veces por segundo.
class CastPortPosition extends CastPortEvent {
  final int posMs;
  final int durMs;
  final int bufferedMs;
  const CastPortPosition(this.posMs, this.durMs, {this.bufferedMs = 0});
}

class CastPortPlaying extends CastPortEvent {
  final bool playing;
  const CastPortPlaying(this.playing);
}

class CastPortBuffering extends CastPortEvent {
  final bool buffering;
  const CastPortBuffering(this.buffering);
}

/// El reproductor pasó a otro elemento de la cola que se le dio.
class CastPortItemChanged extends CastPortEvent {
  final String itemId;
  const CastPortItemChanged(this.itemId);
}

/// Se acabó el último elemento que el reproductor tenía en su cola.
class CastPortCompleted extends CastPortEvent {
  const CastPortCompleted();
}

class CastPortTracksChanged extends CastPortEvent {
  const CastPortTracksChanged();
}

class CastPortVolume extends CastPortEvent {
  final double volume;
  const CastPortVolume(this.volume);
}

class CastPortRate extends CastPortEvent {
  final double rate;
  const CastPortRate(this.rate);
}

class CastPortError extends CastPortEvent {
  final String code;
  const CastPortError(this.code);
}

/// El reproductor se cerró (ATRÁS en la TV o [CastPlaybackPort.close]).
class CastPortClosed extends CastPortEvent {
  const CastPortClosed();
}

abstract class CastPlaybackPort {
  /// Capacidades reales ([CastCap]) en este momento.
  Set<String> get caps;

  Stream<CastPortEvent> get events;

  /// Avisa de cuándo carga ([CastPortBuffering]). Si no, una imagen quieta puede
  /// ser solo una red lenta.
  bool get reportsBuffering;

  List<CastTrackInfo> get audioTracks;
  List<CastTrackInfo> get subtitleTracks;

  /// Abre (o sustituye en el mismo sitio) la reproducción de [queue] desde
  /// [index] en [startMs]. [startMs] null = lo decide el historial de la TV.
  Future<void> open(CastLoadRequest load, List<CastQueueItem> queue, int index,
      {int? startMs});

  /// Salta a [index] dentro de la cola dada en [open]/[replaceQueue].
  void jump(int index);

  /// Cambia la cola sin interrumpir lo que suena. false = el reproductor no
  /// sabe hacerlo y conserva la que tenía.
  bool replaceQueue(CastLoadRequest load, List<CastQueueItem> queue, int index);

  void togglePlay();
  void seek(int ms);
  void setVolume(double v);
  void selectAudio(String id);

  /// '' = sin subtítulos.
  void selectSubtitle(String id);
  void setRate(double x);
  void setSubtitleDelay(int ms);
  void setAudioDelay(int ms);
  void loadSubtitle(String url, String title);

  /// Cierra el reproductor de verdad (sin confirmación de doble ATRÁS).
  void close();
}
