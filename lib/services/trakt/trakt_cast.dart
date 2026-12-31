import 'dart:async';

import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/player_state.dart';

import 'playback_events.dart';
import 'trakt_clock.dart';

enum TraktCastEventType { started, playing, paused, stopped, completed }

/// Lo visto por casting, contado por la TV o por el teléfono.
class TraktCastEvent {
  const TraktCastEvent({
    required this.type,
    required this.streamId,
    required this.contentType,
    required this.playlistId,
    required this.position,
    required this.duration,
    required this.at,
    required this.reports,
    required this.onThisDevice,
    this.title = '',
    this.private = false,
  });
  final TraktCastEventType type;

  /// Clave con la que se guarda en el historial.
  final String streamId;

  /// `vod`, `series`, `live` o `file`.
  final String contentType;

  /// Vacía si este aparato no tiene la lista.
  final String playlistId;
  final Duration position;
  final Duration duration;

  /// Cuándo se vio: el teléfono puede enterarse más tarde.
  final DateTime at;

  /// De los dos aparatos, este es el que registra.
  final bool reports;

  /// Se reproduce aquí (TV) o en el otro aparato (teléfono).
  final bool onThisDevice;
  final String title;

  /// El otro aparato pide que no se registre: ni aquí ni allí.
  final bool private;
}

/// Lo que Trakt necesita del casting, sin depender de él.
abstract class TraktCastSource {
  Stream<TraktCastEvent> get events;

  /// La reproducción de este aparato la gobierna una sesión recibida.
  bool get receiving;

  /// Para que TV y teléfono acuerden quién registra.
  set isConnected(bool Function() value);
}

/// Junta la reproducción de aquí con la del casting, contando cada visionado
/// una sola vez: mientras hay casting, los avisos genéricos del reproductor y
/// del historial describen lo mismo y se descartan.
class CastAwarePlaybackEvents implements PlaybackEvents {
  CastAwarePlaybackEvents(this._local, this._cast,
      {this.elapsed = monotonic}) {
    _subs = [
      _local.events.listen(_onLocal),
      _cast.events.listen(_onCast),
    ];
  }

  final PlaybackEvents _local;
  final TraktCastSource _cast;
  final Elapsed elapsed;
  final _out = StreamController<PlaybackEvent>.broadcast(sync: true);
  late final List<StreamSubscription<dynamic>> _subs;

  /// Lo que se está viendo por casting (registre quien registre).
  (String, String)? _casting;

  /// Lo último que el reproductor de aquí mostró para una sesión recibida.
  PlaybackItem? _received;
  Duration _castAt = Duration.zero;
  bool _castPaused = false;

  /// La posición llega cada pocos segundos: más silencio que este es que la
  /// otra parte se fue sin despedirse.
  static const _silence = Duration(minutes: 1);

  @override
  Stream<PlaybackEvent> get events => _out.stream;

  void _onLocal(PlaybackEvent e) {
    if (_cast.receiving) {
      _received = e.item;
      return;
    }
    if (_received == e.item) {
      // El reproductor avisa de su cierre segundos después de la sesión.
      if (e.type != PlaybackEventType.started) return;
      _received = null;
    }
    if (_casting == (e.item.playlistId, e.item.streamId)) {
      if (_castPaused || elapsed() - _castAt < _silence) return;
      _casting = null; // se sigue viendo aquí
    }
    _out.add(e);
  }

  void _onCast(TraktCastEvent e) {
    final ended = e.type == TraktCastEventType.stopped ||
        e.type == TraktCastEventType.completed;
    final key = (e.playlistId, e.streamId);
    if (!ended) {
      _casting = key;
      _castAt = elapsed();
      _castPaused = e.type == TraktCastEventType.paused;
    } else if (_casting == key) {
      _casting = null;
    }
    final type = switch (e.contentType) {
      'vod' => ContentType.vod,
      'series' => ContentType.series,
      _ => null, // directo o archivo suelto
    };
    final private =
        e.private || (e.onThisDevice && PlayerState.incognito.value);
    // Lo privado se avisa aunque registre el otro: aquí pudo empezar a contarse.
    if (!e.reports && !private || type == null || e.playlistId.isEmpty) return;
    _out.add(PlaybackEvent(
      switch (e.type) {
        TraktCastEventType.started => PlaybackEventType.started,
        TraktCastEventType.playing => PlaybackEventType.progress,
        TraktCastEventType.paused => PlaybackEventType.paused,
        TraktCastEventType.stopped => PlaybackEventType.stopped,
        TraktCastEventType.completed => PlaybackEventType.completed,
      },
      PlaybackItem(
        playlistId: e.playlistId,
        streamId: e.streamId,
        type: type,
        title: e.title,
        private: private,
      ),
      position: e.position,
      duration: e.duration,
      at: e.at,
      summary: ended && !e.onThisDevice,
    ));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _local.dispose();
    _out.close();
  }
}
