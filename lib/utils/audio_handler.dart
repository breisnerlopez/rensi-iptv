import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart' hide Playlist;
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/security/public_media.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

Future<MyAudioHandler> initAudioService() async {
  return await AudioService.init(
    builder: () => MyAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'info.breisner.rensi.iptv',
      androidNotificationChannelName: 'Rensi IPTV',
      androidNotificationIcon: 'drawable/ic_stat_rensi',
      androidNotificationOngoing: false,
      androidShowNotificationBadge: true,
      androidStopForegroundOnPause: true,
    ),
  );
}

class MyAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  MyAudioHandler() {
    _initAudioSession();
    AppLock.locked.addListener(_onAppLock);
  }

  /// Con la app cerrada con PIN la sesión multimedia desaparece: ni tecla, ni
  /// notificación, ni asistente pueden devolver el sonido.
  void _onAppLock() {
    if (_player == null) return;
    if (AppLock.locked.value) {
      playbackState.add(PlaybackState());
    } else {
      _publish(_player!.state.playing);
    }
  }

  Player? _player;

  /// La pausa que hay la puso el sistema (perdió el foco o la salida de
  /// audio, o lo pidió por la sesión de medios), no quien ve con el mando de
  /// la app. Al apagar la TV llega antes de que la app pase detrás.
  bool systemPaused = false;

  /// Solo si sonaba: la pausa que ya había puesto quien ve sigue siendo suya.
  void _markSystemPause() {
    if (_player?.state.playing ?? false) systemPaused = true;
  }
  StreamSubscription? _positionSubscription;
  StreamSubscription? _playbackStateSubscription;
  StreamSubscription? _durationSubscription;
  StreamSubscription? _playlistSubscription;

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;

      await session.configure(
        AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.none,
          avAudioSessionMode: AVAudioSessionMode.defaultMode,
          avAudioSessionRouteSharingPolicy:
              AVAudioSessionRouteSharingPolicy.defaultPolicy,
          avAudioSessionSetActiveOptions: AVAudioSessionSetActiveOptions.none,
          androidAudioAttributes: const AndroidAudioAttributes(
            contentType: AndroidAudioContentType.music,
            flags: AndroidAudioFlags.none,
            usage: AndroidAudioUsage.media,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
          androidWillPauseWhenDucked: true,
        ),
      );

      await session.setActive(true);

      session.interruptionEventStream.listen((event) {
        if (event.begin) {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player?.setVolume(_player!.state.volume * 0.2);
              break;
            case AudioInterruptionType.pause:
            case AudioInterruptionType.unknown:
              _markSystemPause();
              _player?.pause();
              break;
          }
        } else {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player?.setVolume(_player!.state.volume / 0.2);
              break;
            case AudioInterruptionType.pause:
              play();
              break;
            case AudioInterruptionType.unknown:
              break;
          }
        }
      });

      session.becomingNoisyEventStream.listen((_) {
        _markSystemPause();
        _player?.pause();
      });
    } catch (e) {
      debugPrint('Audio session configuration error: ${scrubCredentials(e)}');
    }
  }

  void setPlayer(Player? player) {
    _clearPlayerListeners();
    _player = player;
    systemPaused = false;
    if (_player != null) {
      _setupPlayerListeners();
    }
  }

  void _clearPlayerListeners() {
    _positionSubscription?.cancel();
    _playbackStateSubscription?.cancel();
    _durationSubscription?.cancel();
    _playlistSubscription?.cancel();
  }

  void dispose() {
    AppLock.locked.removeListener(_onAppLock);
    _clearPlayerListeners();
  }

  void _setupPlayerListeners() {
    if (_player == null) return;

    _positionSubscription?.cancel();
    _playbackStateSubscription?.cancel();
    _durationSubscription?.cancel();
    _playlistSubscription?.cancel();

    _positionSubscription = _player!.stream.position.listen((position) {
      if (AppLock.locked.value) return;
      playbackState.add(
        playbackState.value.copyWith(
          updatePosition: position,
          bufferedPosition: position,
        ),
      );
    });

    _playbackStateSubscription = _player!.stream.playing.listen((playing) {
      if (playing) systemPaused = false;
      _publish(playing);
    });

    _durationSubscription = _player!.stream.duration.listen((duration) {
      if (mediaItem.value != null) {
        mediaItem.add(mediaItem.value!.copyWith(duration: duration));
      }
    });

    _playlistSubscription = _player!.stream.playlist.listen((playlist) {
      if (playlist.medias.isNotEmpty && playlist.index < queue.value.length) {
        final currentItem = queue.value[playlist.index];
        mediaItem.add(currentItem);
      }
    });
  }

  void _publish(bool playing) {
    if (AppLock.locked.value) return;
    final state = PlaybackState(
      controls: [
        if (queue.value.length > 1) MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        if (queue.value.length > 1) MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
      },
      processingState: AudioProcessingState.ready,
      playing: playing,
      updatePosition: _player!.state.position,
      bufferedPosition: _player!.state.position,
      speed: _player!.state.rate,
      queueIndex: _getCurrentQueueIndex(),
    );

    playbackState.add(state);
  }

  Future<void> setQueue(
    List<MediaItem> newQueue, {
    int initialIndex = 0,
  }) async {
    // Lo que entra aquí lo puede leer otra app (ver [publicMediaItem]).
    queue.add([
      for (final (i, item) in newQueue.indexed) publicMediaItem(item, i),
    ]);

    if (newQueue.isNotEmpty) {
      await _updateQueueIndex(initialIndex);
    }
  }

  void setCurrentMediaItem({
    required String title,
    String? artist,
    String? artUri,
    Duration? duration,
  }) {
    final item = publicMediaItem(MediaItem(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      artist: artist ?? '',
      artUri: artUri != null ? Uri.tryParse(artUri) : null,
      duration: duration,
    ), 0);

    queue.add([item]);
    mediaItem.add(item);
  }

  Future<void> _updateQueueIndex(int index) async {
    if (index >= 0 && index < queue.value.length) {
      mediaItem.add(queue.value[index]);
    }
  }

  int? _getCurrentQueueIndex() {
    if (_player == null) return null;
    final currentIndex = _player!.state.playlist.index;
    return currentIndex >= 0 && currentIndex < queue.value.length
        ? currentIndex
        : null;
  }

  @override
  Future<void> play() async {
    if (await AppLock.blocksPlayback()) return;
    await _player?.play();
  }

  @override
  Future<void> pause() async {
    _markSystemPause();
    await _player?.pause();
  }

  @override
  Future<void> stop() async {
    // Al retirar la sesión por el PIN, el servicio de Android se cierra y pide
    // parar: soltar el vídeo lo dejaría en negro y en 0:00 tras desbloquear.
    if (AppLock.locked.value) {
      await _player?.pause();
    } else {
      await _player?.stop();
    }
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
  }

  @override
  Future<void> seek(Duration position) async {
    await _player?.seek(position);
  }

  @override
  Future<void> skipToNext() async {
    if (await AppLock.blocksPlayback()) return;
    _jumpRequested();
    await _player?.next();
  }

  @override
  Future<void> skipToPrevious() async {
    if (await AppLock.blocksPlayback()) return;
    _jumpRequested();
    await _player?.previous();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (await AppLock.blocksPlayback()) return;
    if (_player != null && index >= 0 && index < queue.value.length) {
      _jumpRequested();
      await _player!.jump(index);
    }
  }

  /// El reproductor distingue así un salto pedido de uno por fallo.
  void _jumpRequested() => EventBus().emit('player_jump_requested', null);

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    final newQueue = List<MediaItem>.from(queue.value)
      ..add(publicMediaItem(mediaItem, queue.value.length));
    queue.add(newQueue);
  }

  @override
  Future<void> removeQueueItem(MediaItem mediaItem) async {
    final newQueue = List<MediaItem>.from(queue.value)
      ..removeWhere((item) => item.id == mediaItem.id);
    queue.add(newQueue);
  }
}
