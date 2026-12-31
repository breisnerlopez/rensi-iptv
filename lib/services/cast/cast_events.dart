// Eventos de lo visto por casting, para el historial y Trakt (F6.3).
//
// Regla: por cada sesión registra en Trakt UN solo aparato. La TV si tiene Trakt
// conectado; si no, el teléfono con el estado que recibe. Los dos emiten estos
// eventos, pero solo uno con [CastPlaybackEvent.reportsToTrakt] a true.
//
// Quien integre Trakt debe:
//  1. asignar [CastTrakt.isConnected] al arrancar, y
//  2. escuchar [CastEvents.stream] y enviar solo los que lleven
//     `reportsToTrakt`, usando `watchedAt` como hora de visionado, e
//  3. ignorar los eventos genéricos de reproducción mientras
//     [CastEvents.sessionActive] sea true (son los mismos visionados).
import 'dart:async';

import 'cast_protocol_v2.dart';

enum CastEventType { started, paused, resumed, progress, stopped, completed }

enum CastRole { tv, phone }

class CastPlaybackEvent {
  /// Siempre `cast`: distingue este origen de la reproducción local.
  static const String origin = 'cast';

  final CastEventType type;
  final CastRole role;
  final bool reportsToTrakt;
  final CastQueueItem item;
  final String contentType; // 'live' | 'vod' | 'series' | 'file'
  final String seriesId;

  /// Lista local a la que pertenece ('' si este aparato no la tiene).
  final String playlistId;
  final int posMs;
  final int durMs;
  final DateTime watchedAt;

  const CastPlaybackEvent({
    required this.type,
    required this.role,
    required this.reportsToTrakt,
    required this.item,
    required this.contentType,
    this.seriesId = '',
    this.playlistId = '',
    required this.posMs,
    required this.durMs,
    required this.watchedAt,
  });

  double get progress => durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0;
}

class CastEvents {
  CastEvents._();

  static final _controller = StreamController<CastPlaybackEvent>.broadcast();
  static Stream<CastPlaybackEvent> get stream => _controller.stream;
  static void emit(CastPlaybackEvent e) => _controller.add(e);

  /// true mientras la reproducción en curso en ESTE aparato la gobierna una
  /// sesión de casting recibida.
  static bool sessionActive = false;
}

class CastTrakt {
  CastTrakt._();

  /// Lo asigna la integración de Trakt. Sin asignar = no conectado.
  static bool Function()? isConnected;
  static bool get connected => isConnected?.call() ?? false;
}
