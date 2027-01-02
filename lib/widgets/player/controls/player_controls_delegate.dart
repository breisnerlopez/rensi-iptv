// Contrato entre la capa de controles de TV y el reproductor.
//
// La capa NO conoce media_kit, ni el EventBus, ni `player_widget.dart`: solo
// lee dos `ValueListenable` (estado y progreso) y da órdenes. Así se prueba
// entera con un doble y sobrevive a la partición del reproductor o a un cambio
// de motor. La implementación real vive en `media_kit_controls_delegate.dart`.
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';

export 'package:rensi_iptv/playback/timeshift/live_shift.dart'
    show LiveShift, liveShiftEdge, liveShiftBehindLabel;

enum PlayerContentKind { movie, episode, live }

/// Cómo llena el vídeo la pantalla.
enum PlayerFit { contain, cover, fill }

/// Una pista (audio, subtítulos o vídeo) tal como la conoce el motor. Los
/// textos visibles los compone `track_labels.dart`.
@immutable
class PlayerTrack {
  const PlayerTrack({
    required this.id,
    this.title,
    this.language,
    this.codec,
    this.channels,
    this.width,
    this.height,
    this.fps,
    this.bitrate,
  });

  final String id;
  final String? title;
  final String? language;
  final String? codec;
  final int? channels;
  final int? width;
  final int? height;
  final double? fps;
  final int? bitrate;

  /// Identificadores reservados por el motor.
  static const String autoId = 'auto';
  static const String offId = 'no';

  bool get isAuto => id == autoId;
  bool get isOff => id == offId;

  @override
  bool operator ==(Object other) =>
      other is PlayerTrack &&
      other.id == id &&
      other.title == title &&
      other.language == language &&
      other.codec == codec &&
      other.channels == channels &&
      other.width == width &&
      other.height == height &&
      other.fps == fps &&
      other.bitrate == bitrate;

  @override
  int get hashCode => Object.hash(
      id, title, language, codec, channels, width, height, fps, bitrate);
}

/// Posición de reproducción. Va aparte de [PlayerSnapshot] porque cambia cada
/// segundo: quien no pinta tiempos no se reconstruye.
@immutable
class PlayerProgress {
  const PlayerProgress({
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
  });

  final Duration position;
  final Duration duration;

  /// Instante (absoluto) hasta el que hay datos descargados.
  final Duration buffered;

  Duration get remaining =>
      duration > position ? duration - position : Duration.zero;

  @override
  bool operator ==(Object other) =>
      other is PlayerProgress &&
      other.position == position &&
      other.duration == duration &&
      other.buffered == buffered;

  @override
  int get hashCode => Object.hash(position, duration, buffered);
}

/// Un elemento de la cola: canal, episodio o película.
@immutable
class PlayerQueueEntry {
  const PlayerQueueEntry({
    required this.index,
    required this.title,
    this.imageUrl = '',
    this.season,
    this.episode,
    this.isFavorite = false,
    this.number,
    this.duration,
  });

  /// Posición REAL en la cola de reproducción (la lista visible puede ir
  /// reordenada con los favoritos primero).
  final int index;
  final String title;
  final String imageUrl;
  final int? season;
  final int? episode;
  final bool isFavorite;

  /// Número de canal del proveedor; null si no lo da.
  final int? number;

  /// Cuánto dura (episodios), si el catálogo lo sabe; null si no.
  final Duration? duration;

  /// El que se enseña: el del proveedor o, si falta, el puesto en la lista.
  int get displayNumber => number ?? index + 1;
}

/// Un programa de la guía.
@immutable
class PlayerProgramme {
  const PlayerProgramme({
    required this.title,
    required this.start,
    required this.end,
    this.description = '',
  });

  final String title;
  final DateTime start;
  final DateTime end;
  final String description;

  double progressAt(DateTime now) {
    final total = end.difference(start).inSeconds;
    if (total <= 0) return 0;
    return (now.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }
}

/// Datos técnicos en vivo del stream. Todo opcional: lo que el motor no sabe no
/// se pinta.
@immutable
class PlayerStreamInfo {
  const PlayerStreamInfo({
    this.width,
    this.height,
    this.fps,
    this.videoCodec,
    this.videoBitrate,
    this.decoder,
    this.videoOutput,
    this.droppedFrames,
    this.audioCodec,
    this.audioChannels,
    this.sampleRate,
    this.audioBitrate,
    this.bufferSeconds,
    this.downloadBytesPerSecond,
    this.container,
  });

  final int? width;
  final int? height;
  final double? fps;
  final String? videoCodec;
  final int? videoBitrate;

  /// `hwdec-current` del motor; `no` = decodificación por software.
  final String? decoder;
  final String? videoOutput;
  final int? droppedFrames;
  final String? audioCodec;
  final int? audioChannels;
  final int? sampleRate;
  final int? audioBitrate;
  final double? bufferSeconds;
  final int? downloadBytesPerSecond;
  final String? container;
}

/// Qué tapa el vídeo ahora mismo.
enum PlayerPhase {
  /// Nada: los controles mandan.
  ready,

  /// «Preparando…» o su aviso de conexión lenta.
  loading,

  /// La pantalla de error con «Reintentar».
  error,
}

/// Secciones de la app a las que se puede ir desde el vídeo.
/// [lastChannel]: En vivo, con el último canal ya puesto.
enum PlayerDestination { live, movies, series, search, lastChannel }

/// Estado observable del reproductor, sin la posición.
@immutable
class PlayerSnapshot {
  const PlayerSnapshot({
    required this.kind,
    this.itemId = '',
    this.title = '',
    this.episodeTitle = '',
    this.season,
    this.episode,
    this.imageUrl = '',
    this.paused = false,
    this.buffering = false,
    this.completed = false,
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.videoTracks = const [],
    this.audioTrackId = PlayerTrack.autoId,
    this.resolvedAudioId,
    this.subtitleTrackId = PlayerTrack.offId,
    this.videoTrackId = PlayerTrack.autoId,
    this.videoWidth,
    this.videoHeight,
    this.videoFps,
    this.speed = 1.0,
    this.fit = PlayerFit.contain,
    this.audioDelay = Duration.zero,
    this.subtitleDelay = Duration.zero,
    this.subtitleSize = 32,
    this.subtitlePosition = 0,
    this.subtitleOutline = 0,
    this.nightMode,
    this.dialogueBoost,
    this.queueLength = 0,
    this.queueIndex = 0,
    this.queueRevision = 0,
    this.previousChannelIndex,
    this.nextEntry,
    this.isFavorite = false,
    this.canFavorite = false,
    this.sleepRemaining,
    this.canRecord = false,
    this.recordBlocked = false,
    this.recordSaving = false,
    this.recording = false,
    this.recordingSince,
    this.incognito = false,
    this.canOpenExternal = false,
    this.canExitAtEnd = false,
    this.seriesId,
  });

  final PlayerContentKind kind;

  /// Identidad del elemento en reproducción (cambia al pasar de episodio).
  final String itemId;

  /// Película, serie o canal.
  final String title;

  /// Título propio del episodio, ya sin serie ni numeración.
  final String episodeTitle;
  final int? season;
  final int? episode;
  final String imageUrl;

  /// Pausa REAL (del usuario, del temporizador o del móvil). No es verdadero en
  /// un re-buffer, en un salto ni al terminar.
  final bool paused;
  final bool buffering;
  final bool completed;

  final List<PlayerTrack> audioTracks;
  final List<PlayerTrack> subtitleTracks;
  final List<PlayerTrack> videoTracks;
  final String audioTrackId;

  /// Con «Auto», la pista que eligió el motor.
  final String? resolvedAudioId;
  final String subtitleTrackId;
  final String videoTrackId;
  final int? videoWidth;
  final int? videoHeight;
  final double? videoFps;
  final double speed;
  final PlayerFit fit;
  final Duration audioDelay;
  final Duration subtitleDelay;
  final double subtitleSize;

  /// Cuánto suben los subtítulos, en % del alto.
  final int subtitlePosition;

  /// Borde de las letras: 0 ninguno, 1 fino, 2 grueso.
  final int subtitleOutline;

  /// Modo noche y refuerzo de diálogos (0–2). Null si aquí no se puede cambiar.
  final bool? nightMode;
  final int? dialogueBoost;

  final int queueLength;
  final int queueIndex;

  /// Cambia cuando cambia el contenido de la cola (nombres, favoritos, orden).
  final int queueRevision;

  /// Índice del último canal visto, si sigue en la cola.
  final int? previousChannelIndex;

  /// El episodio que sigue, si el reproductor conoce la cola.
  final PlayerQueueEntry? nextEntry;

  final bool isFavorite;
  final bool canFavorite;
  final Duration? sleepRemaining;
  final bool canRecord;

  /// La app graba, pero este canal no se puede: la ficha sale apagada y dice
  /// por qué.
  final bool recordBlocked;

  /// Se está cerrando una grabación (el relevo tarda en soltarla): «Guardando…».
  final bool recordSaving;
  final bool recording;

  /// Cuándo empezó lo que se está grabando (para enseñar cuánto lleva).
  final DateTime? recordingSince;

  /// Sesión que no escribe historial.
  final bool incognito;
  final bool canOpenExternal;

  /// Al terminar el último elemento se puede volver a la pantalla de origen
  /// (falso cuando el reproductor es el receptor de un envío desde el móvil).
  final bool canExitAtEnd;
  final String? seriesId;

  bool get isLive => kind == PlayerContentKind.live;
  bool get isEpisode => kind == PlayerContentKind.episode;
  bool get hasNextEpisode => isEpisode && nextEntry != null;
  bool get hasPreviousEpisode => isEpisode && queueIndex > 0;
}

/// Preferencias de la capa de controles (viajan en la copia de seguridad).
@immutable
class PlayerControlsSettings {
  const PlayerControlsSettings({
    this.menuDuration = PlayerMenuDuration.normal,
    this.autoplayNext = true,
    this.nextCardSeconds = 30,
    this.stillThere = true,
    this.zapInvert = false,
    this.skipIntroBySeries = const {},
    this.confirmExit = false,
    this.longPressMs = 450,
    this.seekStep = const Duration(seconds: 10),
    this.seekStepLarge = const Duration(seconds: 30),
  });

  final PlayerMenuDuration menuDuration;
  final bool autoplayNext;

  /// Segundos antes del final en que aparece la tarjeta; 0 = nunca.
  final int nextCardSeconds;

  /// Preguntar «¿Sigues ahí?» tras varios episodios sin tocar el mando.
  final bool stillThere;
  final bool zapInvert;

  /// Segundos de intro que se saltan, por serie. Sin entrada = desactivado.
  final Map<String, int> skipIntroBySeries;

  /// Pedir dos veces ATRÁS para salir.
  final bool confirmExit;

  /// Umbral de pulsación larga: 300, 450 o 600.
  final int longPressMs;

  /// Lo que salta una pulsación de IZQUIERDA/DERECHA y una de avance rápido.
  final Duration seekStep;
  final Duration seekStepLarge;

  PlayerControlsSettings copyWith({
    PlayerMenuDuration? menuDuration,
    bool? autoplayNext,
    int? nextCardSeconds,
    bool? stillThere,
    bool? zapInvert,
    Map<String, int>? skipIntroBySeries,
    bool? confirmExit,
    int? longPressMs,
    Duration? seekStep,
    Duration? seekStepLarge,
  }) =>
      PlayerControlsSettings(
        menuDuration: menuDuration ?? this.menuDuration,
        autoplayNext: autoplayNext ?? this.autoplayNext,
        nextCardSeconds: nextCardSeconds ?? this.nextCardSeconds,
        stillThere: stillThere ?? this.stillThere,
        zapInvert: zapInvert ?? this.zapInvert,
        skipIntroBySeries: skipIntroBySeries ?? this.skipIntroBySeries,
        confirmExit: confirmExit ?? this.confirmExit,
        longPressMs: longPressMs ?? this.longPressMs,
        seekStep: seekStep ?? this.seekStep,
        seekStepLarge: seekStepLarge ?? this.seekStepLarge,
      );
}

/// Cuánto duran en pantalla las barras: (sin navegar, navegando).
enum PlayerMenuDuration {
  short(Duration(seconds: 3), Duration(seconds: 5)),
  normal(Duration(seconds: 4), Duration(seconds: 8)),
  long(Duration(seconds: 8), Duration(seconds: 15)),
  never(null, null);

  const PlayerMenuDuration(this.idle, this.navigating);
  final Duration? idle;
  final Duration? navigating;
}

/// Un subtítulo que se puede descargar, o que ya está guardado.
@immutable
class OnlineSubtitle {
  const OnlineSubtitle({
    required this.fileId,
    required this.language,
    this.release = '',
    this.downloads = 0,
    this.hearingImpaired = false,
    this.aiTranslated = false,
    this.saved = false,
  });

  final int fileId;

  /// Código de idioma (`es`, `pt-br`).
  final String language;
  final String release;
  final int downloads;
  final bool hearingImpaired;
  final bool aiTranslated;

  /// Ya está en el aparato: aplicarlo no gasta cupo.
  final bool saved;
}

enum OnlineSubtitlesError { network, rateLimited, quota, badKey }

class OnlineSubtitlesException implements Exception {
  const OnlineSubtitlesException(this.error);
  final OnlineSubtitlesError error;
}

/// Búsqueda en línea del título en reproducción.
abstract class OnlineSubtitles {
  /// Descargas que quedan hoy; null hasta la primera descarga.
  int? get remaining;

  /// Busca (no gasta cupo). Idioma preferido primero.
  Future<List<OnlineSubtitle>> search();

  /// Descarga o recupera del aparato y devuelve el texto del subtítulo.
  Future<String> fetch(OnlineSubtitle subtitle);
}

abstract class PlayerControlsDelegate {
  // --- Estado observable -------------------------------------------------
  ValueListenable<PlayerSnapshot> get snapshot;
  ValueListenable<PlayerProgress> get progress;
  ValueListenable<PlayerControlsSettings> get settings;

  /// Retroceso en directo: lo guardado del canal, o null si está apagado, no
  /// cabe o aún no hay nada.
  ValueListenable<LiveShift?> get liveShift;

  /// El ajuste del retroceso está encendido en este canal: IZQUIERDA y
  /// DERECHA son suyas aunque aún no haya nada guardado.
  bool get liveShiftEnabled;

  /// Qué hay ahora sobre el vídeo. Se lee en cada tecla y en cada cambio: no
  /// hace falta avisar.
  PlayerPhase get phase;

  /// La cola en el orden en que se muestra (en directo, favoritos primero).
  List<PlayerQueueEntry> queueEntries();

  /// El elemento de la posición [queueIndex] de la cola real.
  PlayerQueueEntry? queueEntryAt(int queueIndex);

  /// Falso si el control parental oculta su categoría: ni sale en la lista ni se
  /// llega a él cambiando de canal.
  bool showsQueueIndex(int queueIndex);

  /// Posición en la cola del canal (o episodio) con ese número.
  int? queueIndexOfNumber(int number);

  /// Programa en emisión y siguientes; vacío si no hay guía.
  /// [wanted]: se vuelve a preguntar justo antes de gastar una consulta que
  /// tuvo que esperar; si ya no, no sale.
  Future<List<PlayerProgramme>> programmesFor(int queueIndex,
      {bool Function()? wanted});
  Future<PlayerStreamInfo> streamInfo();

  // --- Órdenes -------------------------------------------------------------
  void play();
  void pause();
  void seekTo(Duration position);
  void playQueueIndex(int queueIndex);

  /// Quita el velo de carga: «Reproducir ahora», o «Reintentar» si el aviso es
  /// de conexión lenta.
  void startNow();

  /// Vuelve al borde del directo: con retroceso, sin reabrir el canal.
  void goLive();

  /// Pone la imagen [behind] por detrás del directo, dentro de lo guardado.
  void shiftTo(Duration behind);

  /// Falso: el reproductor se queda al final del elemento en vez de pasar solo
  /// al siguiente.
  void setAutoAdvance(bool enabled);
  void selectAudio(String trackId);
  void selectSubtitle(String trackId);
  void selectVideo(String trackId);
  void loadSubtitleUrl(String url);
  void loadSubtitleData(String data);
  void setSpeed(double speed);
  void setFit(PlayerFit fit);
  void setAudioDelay(Duration delay);
  void setSubtitleDelay(Duration delay);
  void setSubtitleSize(double size);
  void setSubtitlePosition(int percent);
  void setSubtitleOutline(int level);

  /// Falso si el motor no trae con qué leer esa pista (PGS en Android): se
  /// enseña, pero elegirla no haría nada.
  bool canShowSubtitle(PlayerTrack track);
  void setNightMode(bool on);
  void setDialogueBoost(int level);
  void toggleFavorite();
  void toggleRecording();
  void setIncognito(bool value);
  void setSleepTimer(Duration? duration);
  void openExternal();
  void updateSettings(PlayerControlsSettings settings);

  /// Hay a dónde ir («Ir a…»). Falso si nadie conectó la navegación.
  bool get canGoTo;

  /// Cierra el reproductor guardando la posición y abre esa sección.
  void goTo(PlayerDestination destination);

  /// Hay otra forma de pintar el vídeo que probar.
  bool get canTryVideoMode;

  /// Reabre el vídeo con el siguiente modo. Falso si ya no quedan.
  Future<bool> tryNextVideoMode();

  /// Búsqueda de subtítulos en línea; null si no hay clave configurada.
  OnlineSubtitles? get onlineSubtitles;

  /// Cierra el reproductor y vuelve a la pantalla de origen.
  void exit();
}
