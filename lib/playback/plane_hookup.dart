import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/mpv_plane_controller.dart';
import 'package:rensi_iptv/playback/plane_fallback.dart';
import 'package:rensi_iptv/playback/video_surface_strategy.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/player_state.dart' as rensi;
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

/// Resultado de intentar llevar un reproductor al plano de vídeo.
/// Por qué un título dejó el plano. Sirve para decidir si el siguiente vuelve.
typedef PlaneLoss = ({PlaneFallbackReason reason, String codec, String profile});

class PlaneAttempt {
  const PlaneAttempt._(this.controller, this.closed, [this.lost])
      : failed = false;
  const PlaneAttempt._failed()
      : controller = null,
        closed = false,
        lost = null,
        failed = true;

  /// Hay que seguir con textura, como siempre.
  static const texture = PlaneAttempt._(null, false);

  final MpvPlaneController? controller;

  /// El reproductor se cerró mientras tanto: no hay que crear nada.
  final bool closed;

  /// Va por textura, o por software, solo por este título: el siguiente puede volver.
  final PlaneLoss? lost;

  /// Tocaba el plano y no se pudo enganchar.
  final bool failed;
}

/// Por dónde fue el último vídeo, para Diagnóstico.
class VideoOutputStatus {
  const VideoOutputStatus(this.mode, {required this.plane, this.reason = ''});
  final VideoSurfaceMode mode;
  final bool plane;

  /// Por qué va por textura; en el plano, el motor si pinta mpv.
  final String reason;
}

VideoOutputStatus? lastVideoOutput;

/// Títulos en los que el plano falló desde que arrancó la app: van directos a
/// textura (en MediaTek, a software en el plano), sin repetir la espera.
final Map<String, PlaneLoss> _planeFailed = {};

@visibleForTesting
void resetPlaneHookupForTests() {
  _planeFailed.clear();
  lastVideoOutput = null;
}

/// ¿Va `auto` por el plano en este aparato? Son también las TV donde el
/// decodificador por software no da imagen en textura, pero sí en el plano.
Future<bool> planeIsDefaultHere() async =>
    isMediaTekTv(await VideoDecoderService.deviceFacts());

/// Lleva [player] al plano si el ajuste, el aparato y el decodificador lo
/// permiten. Si no, devuelve textura sin tocar el reproductor ni preguntar al
/// lado nativo. Con [software], en MediaTek, decodifica el procesador: el hardware ya
/// falló. Con [interlaced] (un canal entrelazado, `InterlacedCopy`), también en
/// MediaTek y solo si tocaba el decodificador directo, pinta mpv.
Future<PlaneAttempt> openOnPlane(
  Player player, {
  required String decoderMode,
  required String titleKey,
  required bool isLive,
  required Future<void> tuned,
  bool software = false,
  bool interlaced = false,
}) async {
  if (!ResponsiveHelper.isTelevisionDevice) return PlaneAttempt.texture;
  final mode = await loadVideoSurfaceMode();
  // En directo no se recuerda por canal: un fallo suelto lo condenaría.
  final failed = isLive ? null : _planeFailed[titleKey];
  final mediaTek = await planeIsDefaultHere();
  final autoUsesPlane = mode == VideoSurfaceMode.auto && mediaTek;
  Future<VideoSurfaceStrategy> choose(String key,
          {bool needsTexture = false}) async =>
      resolveVideoSurface(
    mode: mode,
    isTelevision: true,
    fullscreen: true,
    planeAvailable: true,
    decoderMode: mode == VideoSurfaceMode.textura
        ? decoderMode
        : await _decoderFor(decoderMode, key),
    titleNeedsTexture: needsTexture,
    autoUsesPlane: autoUsesPlane,
    mpvPaintsOnPlane: mediaTek,
  );
  final wanted =
      await choose(isLive ? '' : titleKey,
          needsTexture: failed != null && !mediaTek);
  if (wanted == VideoSurfaceStrategy.texture) {
    logVideoOutput(mode,
        plane: false,
        reason: failed != null ? 'titulo' : 'ajuste');
    // Sin contar lo aprendido de este título, ¿tocaría el plano?
    return failed != null &&
            await choose('') == VideoSurfaceStrategy.hardwarePlane
        ? PlaneAttempt._(null, false, failed)
        : PlaneAttempt.texture;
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
  // Con textura lo carga `VideoWidget`, que con el plano no existe.
  final fit = rensi.PlayerState.videoFitFromString(
      await UserPreferences.getVideoFit());
  rensi.PlayerState.videoFit.value = fit;
  final usual = !mediaTek
      ? PlaneEngine.direct
      : software || failed != null
          ? PlaneEngine.software
          : PlaneEngine.of(
              await _decoderFor(decoderMode, isLive ? '' : titleKey));
  final byCopy = interlaced && mediaTek && usual == PlaneEngine.direct;
  final engine = byCopy ? PlaneEngine.hardware : usual;
  // El título siguiente vuelve al hardware, salvo que el usuario eligiera esto.
  final lost = engine != PlaneEngine.software || decoderMode == 'software'
      ? null
      : failed ??
          (
            reason: PlaneFallbackReason.codecUnsupported,
            codec: '',
            profile: ''
          );
  Future<MpvPlaneController> attach() => MpvPlaneController.create(player,
      fit: fit,
      isLive: isLive,
      softwareWorks: !mediaTek,
      engine: engine,
      forInterlaced: byCopy);
  try {
    late final MpvPlaneController plane;
    try {
      plane = await attach();
    } on PlaneUnavailable catch (e) {
      // En MediaTek la textura se bloquea con HEVC: vale la pena insistir.
      if (!mediaTek || e.closed || VideoDecoderSession.processStuck) rethrow;
      debugPrint('RENSI_DEC reintento salida=plano motivo=enganche');
      plane = await attach();
    }
    final platform = player.platform;
    if (isLive && platform is NativePlayer && !platform.disposed) {
      // Con el plano, en una TV de 32 bits, el tope de la caché es 96 MiB.
      // Como orden: `setProperty` pararía el hilo principal.
      final most = LiveBuffer.forwardBytes(LiveBuffer.current, plane: true);
      unawaited(platform.command(
          ['set', 'demuxer-max-bytes', '${most ~/ (1024 * 1024)}MiB']));
    }
    logVideoOutput(mode, plane: true, reason: engine.mpvPaints ? '${engine.name}_gpu' : '');
    return PlaneAttempt._(plane, false, lost);
  } on PlaneUnavailable catch (e) {
    if (e.closed) return const PlaneAttempt._(null, true);
    logVideoOutput(mode, plane: false, reason: e.message);
    return const PlaneAttempt._failed();
  }
}

/// Modo de decodificación que tocaría en textura, con lo ya aprendido: si no es el
/// directo, el plano fallaría.
Future<String> _decoderFor(String preference, String titleKey) async {
  final facts = await VideoDecoderService.deviceFacts() ??
      const DeviceVideoFacts(isTelevision: true);
  final memory = DecoderMemory(facts.isKnown
      ? await UserPreferences.getVideoDecoderMemory(facts.fingerprint)
      : null);
  final choice = chooseDecoder(
    facts: facts,
    preference: preference,
    learned: memory.modeFor(title: titleKey, codec: ''),
  );
  // El emulador va por software en textura, pero su MediaCodec sirve al plano:
  // es donde se prueba.
  return choice.reason == 'emulador' ? 'auto' : choice.mode.id;
}

/// El plano falló con [titleKey]. Los subtítulos de imagen no cuentan:
/// los eligió el usuario y puede quitarlos.
/// Con [toSoftware] sigue en el plano y la salida la anota [openOnPlane].
Future<void> planeFailed(PlaneLoss loss,
    {required String titleKey, bool toSoftware = false}) async {
  final reason = loss.reason;
  if (reason != PlaneFallbackReason.imageSubtitles &&
      reason != PlaneFallbackReason.surfaceUnavailable) {
    _planeFailed[titleKey] = loss;
  }
  if (toSoftware) return;
  logVideoOutput(await loadVideoSurfaceMode(),
      plane: false, reason: reason.name);
}

/// Ni por software: el próximo intento empieza de nuevo por el hardware.
void forgetPlaneFailure(String titleKey) => _planeFailed.remove(titleKey);

/// Recuerda que [titleKey] no puede ir por hardware, para no fallar en cada
/// apertura. Solo si la tabla de códecs lo confirma: un fallo pasajero no debe
/// condenar el título a software.
Future<void> rememberPlaneFailure(
    {required String titleKey,
    required String codec,
    required String profile}) async {
  final facts = await VideoDecoderService.deviceFacts();
  if (facts == null || !facts.isKnown) return;
  if (canDecodeInHardware(facts, codec, profile)) return;
  final memory = DecoderMemory(
      await UserPreferences.getVideoDecoderMemory(facts.fingerprint))
    ..learn(VideoDecoderMode.software,
        title: titleKey, codec: codec, codecWide: false);
  await UserPreferences.setVideoDecoderMemory(
      facts.fingerprint, memory.entries);
}

/// Línea `RENSI_SALIDA` de logcat, también en release: qué se pidió y por dónde
/// va de verdad el vídeo. Sin títulos ni direcciones.
void logVideoOutput(VideoSurfaceMode mode,
    {required bool plane, String reason = ''}) {
  lastVideoOutput = VideoOutputStatus(mode, plane: plane, reason: reason);
  debugPrint('RENSI_SALIDA pedida=${mode.name}'
        ' real=${plane ? 'plano' : 'textura'}'
        '${reason.isEmpty ? '' : ' motivo=${reason.replaceAll(' ', '_')}'}');
}
