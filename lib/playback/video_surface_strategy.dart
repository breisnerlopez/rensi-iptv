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

/// Decisión pura, sin mirar la imagen. El plano exige TV, pantalla completa y un
/// decodificador directo a superficie: con `software` pinta mpv, y solo se ha visto
/// bien en TV MediaTek ([softwareOnPlane]); con
/// `hw_copy` el usuario ha pedido justo lo contrario. [autoUsesPlane]: ver
/// `isMediaTekTv`; lo mismo decide `VideoPlaneHost.activoPara` al nacer la ventana.
VideoSurfaceStrategy resolveVideoSurface({
  required VideoSurfaceMode mode,
  required bool isTelevision,
  required bool fullscreen,
  required bool planeAvailable,
  String decoderMode = 'auto',
  bool titleNeedsTexture = false,
  bool autoUsesPlane = false,
  bool softwareOnPlane = false,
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
              softwareOnPlane && decoderMode == 'software')
      ? VideoSurfaceStrategy.hardwarePlane
      : VideoSurfaceStrategy.texture;
}

Future<VideoSurfaceMode> loadVideoSurfaceMode() async =>
    VideoSurfaceMode.parse(await UserPreferences.getVideoSurface());
