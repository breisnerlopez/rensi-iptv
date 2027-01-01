import 'package:rensi_iptv/repositories/user_preferences.dart';

/// Lo que el usuario elige en Ajustes (`video_surface`).
enum VideoSurfaceMode {
  /// Lo decide Rensi según el aparato (ver [resolveVideoSurface]).
  auto,

  /// Plano de vídeo de la TV, con respaldo a textura por título.
  plano,

  /// Textura de Flutter: el camino de siempre.
  textura;

  static VideoSurfaceMode parse(String? value) => VideoSurfaceMode.values
      .firstWhere((m) => m.name == value, orElse: () => VideoSurfaceMode.auto);
}

/// Cómo llega el fotograma a la pantalla.
enum VideoSurfaceStrategy {
  /// media_kit pinta en una textura que compone la GPU de Flutter.
  texture,

  /// `SurfaceView` nativa bajo la vista de Flutter: la compone el hardware de
  /// vídeo de la TV, con su escalador y su motor de imagen.
  hardwarePlane,
}

/// Quién decodifica y quién pinta en el plano. Las combinaciones, y cuáles se ven,
/// en `docs/PLANO-VIDEO.md`.
enum PlaneEngine {
  /// MediaCodec entrega el fotograma a la superficie; mpv no lo toca.
  direct('mediacodec_embed', 'mediacodec'),

  /// Decodifica MediaCodec y pinta mpv, sin copiar a memoria.
  hardware('gpu', 'mediacodec'),

  /// Decodifica el procesador y pinta mpv.
  software('gpu', 'no');

  const PlaneEngine(this.vo, this.hwdec);
  final String vo;
  final String hwdec;

  bool get mpvPaints => vo == 'gpu';

  /// Para un valor de `video_decoder_mode`. «Hardware con copia» no copia aquí: en
  /// las TV MediaTek la copia sale corrupta.
  static PlaneEngine of(String decoderMode) => switch (decoderMode) {
        'software' => software,
        'hw_copy' => hardware,
        _ => direct,
      };
}

/// Decisión pura, sin mirar la imagen. El plano exige TV, pantalla completa y un
/// decodificador directo a superficie: con `software` y `hw_copy` pinta mpv, que
/// en el plano solo se ha visto bien en TV MediaTek ([mpvPaintsOnPlane]).
/// [autoUsesPlane]: ver
/// `isMediaTekTv`; lo mismo decide `VideoPlaneHost.activoPara` al nacer la ventana.
VideoSurfaceStrategy resolveVideoSurface({
  required VideoSurfaceMode mode,
  required bool isTelevision,
  required bool fullscreen,
  required bool planeAvailable,
  String decoderMode = 'auto',
  bool titleNeedsTexture = false,
  bool autoUsesPlane = false,
  bool mpvPaintsOnPlane = false,
}) {
  final wanted = switch (mode) {
    VideoSurfaceMode.plano => true,
    VideoSurfaceMode.textura => false,
    VideoSurfaceMode.auto => autoUsesPlane,
  };
  return wanted &&
          isTelevision &&
          fullscreen &&
          planeAvailable &&
          !titleNeedsTexture &&
          (const {'auto', 'hw_direct'}.contains(decoderMode) ||
              mpvPaintsOnPlane)
      ? VideoSurfaceStrategy.hardwarePlane
      : VideoSurfaceStrategy.texture;
}

Future<VideoSurfaceMode> loadVideoSurfaceMode() async =>
    VideoSurfaceMode.parse(await UserPreferences.getVideoSurface());
