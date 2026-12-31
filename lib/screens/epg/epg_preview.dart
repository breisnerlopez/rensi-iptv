import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Reproductor pequeño y mudo de la vista previa. Interfaz para los tests.
abstract class EpgPreviewPlayer {
  /// True cuando hay imagen: hasta entonces se ve el logo.
  ValueListenable<bool> get visible;
  Widget build(BuildContext context);
  Future<void> open(String url);

  /// Suelta el descodificador y la conexión con el proveedor.
  Future<void> close();
}

/// Vista previa del canal enfocado (224×126 en la TV).
///
/// Es UNA conexión y UN descodificador, y nunca a la vez que un reproductor:
/// arranca tras [settle] quieto en un canal, se corta al cambiar de canal, al
/// abrir algo encima, al salir y ANTES de sintonizar ([release]). Recorrer la
/// lista no abre nada.
class EpgPreviewController {
  EpgPreviewController({
    required this.resolve,
    EpgPreviewPlayer Function()? player,
    bool Function()? isBusy,
    this.settle = const Duration(milliseconds: 1200),
    this.giveUp = const Duration(seconds: 12),
  })  : _create = player ?? MediaKitPreviewPlayer.new,
        _isBusy = isBusy ?? (() => PlayerState.isPlayerActive || PlayerState.replacing);

  /// Dirección del canal, o null si ya no existe.
  final Future<String?> Function(String channelId) resolve;
  final EpgPreviewPlayer Function() _create;
  final bool Function() _isBusy;
  final Duration settle, giveUp;

  /// El reproductor con el que pintar, o null: el logo.
  final ValueNotifier<EpgPreviewPlayer?> player = ValueNotifier(null);

  String? _wanted;
  Timer? _timer;
  Future<void> _tail = Future.value();
  bool _disposed = false;

  /// Canal que se quiere ver; null = ninguno. Se puede llamar en cada fotograma.
  void want(String? channelId) {
    if (_disposed || channelId == _wanted) return;
    _wanted = channelId;
    _timer?.cancel();
    if (player.value != null) unawaited(_close());
    if (channelId != null) _timer = Timer(settle, () => _open(channelId));
  }

  /// Corta y espera a que todo quede libre. Con [want] vuelve a empezar.
  /// Sigue teniendo su conexión (o cerrándola).
  bool get isOpen => sideConnections.containsKey(this);

  Future<void> release({Duration within = const Duration(seconds: 2)}) {
    _wanted = null;
    _timer?.cancel();
    return _close().timeout(within, onTimeout: () {});
  }

  void _open(String id) {
    _tail = _tail.then((_) async {
      if (_disposed || _wanted != id || _isBusy()) return;
      final String? url;
      try {
        url = await resolve(id);
      } catch (_) {
        return;
      }
      if (url == null || _disposed || _wanted != id || _isBusy()) return;
      // Una descarga de la misma cuenta puede tener su única conexión.
      sideConnections[this] = url;
      try {
        await DownloadService.instance
            .yieldTo(url)
            .timeout(const Duration(seconds: 5));
      } catch (_) {/* se intenta igual */}
      if (_disposed || _wanted != id || _isBusy()) {
        sideConnections.remove(this);
        return;
      }
      final p = _create();
      player.value = p;
      try {
        await p.open(url);
      } catch (_) {
        await _drop(p);
        return;
      }
      // Sin imagen en un rato: se suelta la conexión y se queda el logo.
      if (_wanted == id) {
        _timer = Timer(giveUp, () {
          if (!p.visible.value) unawaited(_close());
        });
      }
    });
  }

  Future<void> _close() => _tail = _tail.then((_) async {
        final p = player.value;
        if (p != null) await _drop(p);
      });

  Future<void> _drop(EpgPreviewPlayer p) async {
    if (!_disposed && player.value == p) player.value = null;
    try {
      await p.close();
    } catch (_) {}
    sideConnections.remove(this);
  }

  void dispose() {
    _timer?.cancel();
    _wanted = null;
    final p = player.value;
    _disposed = true;
    if (p != null) _tail = _tail
          .then((_) => p.close())
          .catchError((_) {})
          .whenComplete(() => sideConnections.remove(this));
    player.dispose();
  }
}

class MediaKitPreviewPlayer implements EpgPreviewPlayer {
  final ValueNotifier<bool> _visible = ValueNotifier(false);
  Player? _player;
  VideoController? _video;
  VideoDecoderSession? _decoder;
  bool _closed = false;

  @override
  ValueListenable<bool> get visible => _visible;

  @override
  Future<void> open(String url) async {
    final mode = await UserPreferences.getVideoDecoder();
    await VideoDecoderSession.previousReleased();
    if (_closed) return;
    // Un solo decodificador, y no responde: se queda el logo.
    if (VideoDecoderSession.processStuck) throw StateError('decodificador');
    final player = _player = Player(
        configuration: const PlayerConfiguration(bufferSize: 8 * 1024 * 1024));
    final platform = player.platform;
    if (platform is NativePlayer) {
      for (final (k, v) in const [
        ('cache-on-disk', 'no'),
        ('demuxer-max-bytes', '8MiB'),
        ('demuxer-max-back-bytes', '0'),
        ('demuxer-readahead-secs', '2'),
        ('aid', 'no'), // muda: ni siquiera se descodifica el audio
        ('sid', 'no'),
      ]) {
        try {
          // Orden asíncrona: `setProperty` y `getProperty` paran el hilo de la
          // interfaz hasta que mpv responde, y en la TV congelan la app.
          await platform.command(['set', k, v]);
        } catch (_) {}
      }
    }
    // Las mismas reglas que el reproductor: en «Automático» hay televisores donde
    // el modo de copia entrega imagen corrupta sin dar error.
    final started = await startVideoDecoderSession(
      player: player,
      preference: mode,
      isTelevision: ResponsiveHelper.isTelevisionDevice,
      titleKey: () => '',
      isLive: () => true,
      reopen: (_) async {
        if (!_closed) await player.open(Media(url));
      },
      onFallback: () {},
      onExhausted: (_, {required dead}) {
        if (!_closed) _visible.value = false;
      },
    );
    _decoder = started?.$1;
    if (_closed) return unawaited(_decoder?.close());
    final video = _video = started?.$2 ??
        VideoController(
          player,
          configuration: VideoControllerConfiguration(
              enableHardwareAcceleration: mode != 'software'),
        );
    unawaited(video.waitUntilFirstFrameRendered.then((_) {
      if (!_closed) _visible.value = true;
    }));
    await player.setVolume(0);
    if (_closed) return;
    await player.open(Media(url));
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    return video == null
        ? const SizedBox.expand()
        : Video(
            controller: video,
            controls: NoVideoControls,
            fit: BoxFit.cover,
            wakelock: false,
          );
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _decoder?.close();
    // Con mpv atascado esto no termina, y la guía tiene que poder seguir.
    final gone = _player?.dispose();
    if (VideoDecoderSession.processStuck) {
      gone?.ignore();
    } else {
      await gone;
    }
    _visible.dispose();
  }
}

/// El vídeo encima de [logo] cuando ya hay imagen.
class EpgPreviewBox extends StatelessWidget {
  const EpgPreviewBox({super.key, required this.controller, required this.logo});
  final EpgPreviewController controller;
  final Widget logo;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: controller.player,
        builder: (context, player, _) => Stack(
          fit: StackFit.expand,
          children: [
            logo,
            if (player != null)
              ValueListenableBuilder(
                valueListenable: player.visible,
                builder: (context, on, _) => on
                    ? ClipRRect(
                        key: const ValueKey('epg:video'),
                        borderRadius: RensiRadius.controlAll,
                        child: ExcludeSemantics(child: player.build(context)),
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
      );
}
