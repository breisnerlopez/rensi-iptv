// Eventos de lo visto por casting, para el historial y Trakt (F6.3).
//
// Contrato para Trakt:
//
//  - Cada reproducción tiene un [CastPlaybackEvent.playId], igual en la TV y en
//    el teléfono. La TV decide al recibir el envío quién la registra y se lo dice
//    al teléfono; no cambia durante la sesión. Exactamente uno de los dos emite
//    sus eventos con `reportsToTrakt` a true: la TV si tiene Trakt conectado Y la
//    lista del título (sin ella no podría identificarlo); si no, el teléfono.
//  - El historial lo guarda cada aparato en su propia base de datos: en la TV el
//    reproductor; en el teléfono, el controlador de casting.
//
// Quien integre Trakt debe:
//  1. asignar [CastTrakt.isConnected] al arrancar;
//  2. escuchar [CastEvents.stream] y enviar solo los de `reportsToTrakt`, con
//     `watchedAt` como hora de visionado; y
//  3. descartar los avisos genéricos (reproductor, historial) mientras
//     [CastEvents.sessionActive] sea true: cuentan lo mismo.
// Lo hace lib/services/trakt/trakt_cast_events.dart con trakt_cast.dart.
import 'dart:async';

import 'cast_protocol_v2.dart';

enum CastEventType { started, paused, resumed, progress, stopped, completed }

enum CastRole { tv, phone }

class CastPlaybackEvent {
  /// Siempre `cast`: distingue este origen de la reproducción local.
  static const String origin = 'cast';

  final CastEventType type;

  /// Identifica este visionado en los dos aparatos.
  final String playId;
  final CastRole role;
  final bool reportsToTrakt;

  /// La TV está en incógnito, o el título es de una categoría que allí está
  /// oculta, bloqueada o es de adultos: no lo registra ninguno de los dos.
  final bool private;
  final CastQueueItem item;
  final String contentType; // 'live' | 'vod' | 'series' | 'file'
  final String seriesId;

  /// Lista local a la que pertenece ('' si este aparato no la tiene).
  final String playlistId;

  /// De la película o de la serie, si el teléfono los resolvió.
  final int? tmdbId;
  final int? year;
  final int posMs;
  final int durMs;
  final DateTime watchedAt;

  const CastPlaybackEvent({
    required this.type,
    required this.playId,
    required this.role,
    required this.reportsToTrakt,
    this.private = false,
    required this.item,
    required this.contentType,
    this.seriesId = '',
    this.playlistId = '',
    this.tmdbId,
    this.year,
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

  /// true mientras la TV reproduce una sesión recibida. El cierre tardío del
  /// reproductor lo descarta el adaptador de Trakt, por título; alargarlo aquí
  /// taparía lo que se empiece a ver justo después.
  static bool sessionActive = false;
}

class CastTrakt {
  CastTrakt._();

  /// Lo asigna la integración de Trakt. Sin asignar = no conectado.
  static bool Function()? isConnected;
  static bool get connected => isConnected?.call() ?? false;
}
