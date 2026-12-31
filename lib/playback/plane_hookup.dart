import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show BoxFit;
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Resultado de intentar llevar un reproductor al plano de vídeo.
class PlaneAttempt {
  const PlaneAttempt._(this.controller, this.closed);

  /// Hay que seguir con textura, como siempre.
  static const texture = PlaneAttempt._(null, false);

  final MpvPlaneController? controller;

  /// El reproductor se cerró mientras tanto: no hay que crear nada.
  final bool closed;
}

/// Lleva [player] al plano si el ajuste, el aparato y el decodificador lo
/// permiten. Con el ajuste de fábrica devuelve textura sin tocar el reproductor
/// ni preguntar al lado nativo.
Future<PlaneAttempt> openOnPlane(
  Player player, {
  required String decoderMode,
  required BoxFit fit,
  required bool isLive,
  required Future<void> tuned,
}) async {
  if (!ResponsiveHelper.isTelevisionDevice) return PlaneAttempt.texture;
  final mode = await loadVideoSurfaceMode();
  final wanted = resolveVideoSurface(
    mode: mode,
    isTelevision: true,
    fullscreen: true,
    planeAvailable: true,
    decoderMode: decoderMode,
  );
  if (wanted == VideoSurfaceStrategy.texture) {
    logVideoOutput(mode, plane: false, reason: 'ajuste');
    return PlaneAttempt.texture;
  }
  // También sin el plano nativo si el ajuste se cambió con la app ya abierta.
  if (!await MpvPlaneController.isAvailable()) {
    logVideoOutput(mode, plane: false, reason: 'no_disponible');
    return PlaneAttempt.texture;
  }
  // Los ajustes de arranque del reproductor ponen `deinterlace=yes` y el plano
  // exige `no`: que no lleguen después.
  await tuned.timeout(const Duration(seconds: 4), onTimeout: () {});
  // El título anterior pudo ir por textura: un solo decodificador a la vez.
  await VideoDecoderSession.previousReleased();
  try {
    final plane = await MpvPlaneController.create(player, fit: fit);
    final platform = player.platform;
    if (isLive && platform is NativePlayer && !platform.disposed) {
      // En directo la app reserva 128 MiB; con el plano, en una TV de 32 bits,
      // el tope es 96. Como orden: `setProperty` pararía el hilo principal.
      unawaited(platform.command(['set', 'demuxer-max-bytes', '96MiB']));
    }
    logVideoOutput(mode, plane: true);
    return PlaneAttempt._(plane, false);
  } on PlaneUnavailable catch (e) {
    if (e.closed) return const PlaneAttempt._(null, true);
    logVideoOutput(mode, plane: false, reason: e.message);
    return PlaneAttempt.texture;
  }
}

/// Línea `RENSI_SALIDA` de logcat, también en release: qué se pidió y por dónde
/// va de verdad el vídeo. Sin títulos ni direcciones.
void logVideoOutput(VideoSurfaceMode mode,
        {required bool plane, String reason = ''}) =>
    debugPrint('RENSI_SALIDA pedida=${mode.name}'
        ' real=${plane ? 'plano' : 'textura'}'
        '${reason.isEmpty ? '' : ' motivo=${reason.replaceAll(' ', '_')}'}');
