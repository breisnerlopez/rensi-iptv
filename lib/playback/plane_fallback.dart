/// Por qué un título no puede ir en el plano y hay que reabrirlo con textura.
enum PlaneFallbackReason {
  /// La superficie nativa no llegó a crearse o mpv no la aceptó.
  surfaceUnavailable,

  /// MediaCodec no admite el códec (H.264 de 10 bits, MPEG-4 ASP, VC-1…): sin
  /// búfer de hardware no hay nada que dar al plano.
  codecUnsupported,

  /// Suena, pero la imagen no llega o se perdió dos veces sin que mpv dé error.
  noPicture,

  /// Se paró dos veces con datos por delante.
  stalled,

  /// El vídeo viene girado: `mediacodec_embed` no gira.
  rotated,

  /// Pista de subtítulos de imagen (PGS, VobSub, DVB): los pinta mpv, y en el
  /// plano mpv no puede pintar.
  imageSubtitles;

  /// Reabrir por textura no basta: con `mediacodec_embed` la textura tiene los
  /// mismos dos límites que el plano, y copiar el fotograma desde MediaCodec sale
  /// corrupto en MediaTek. Solo queda decodificar por software (`vo=gpu`,
  /// `hwdec=no`), con su coste de procesador: por eso el aviso lo dice.
  bool get needsSoftware => this == codecUnsupported || this == imageSubtitles;
}

/// Foto de las propiedades de mpv que bastan para decidir.
class PlaneSnapshot {
  const PlaneSnapshot({
    required this.attached,
    required this.videoTracks,
    required this.vid,
    required this.hwdecCurrent,
    this.rotate = 0,
    this.subtitleCodec,
    this.codecErrorWithoutFrame = false,
    this.software = false,
  });

  /// mpv tiene la superficie puesta en este momento.
  final bool attached;
  final int videoTracks;

  /// Propiedad `vid`: un número, `auto` o `no`.
  final String vid;

  /// Propiedad `hwdec-current`: `mediacodec`, `no` o vacía (aún sin abrir).
  final String hwdecCurrent;
  final int rotate;
  final String? subtitleCodec;

  /// mpv no pudo abrir un códec y sigue sin haber imagen. Hace falta aparte: en
  /// un título sin audio mpv cierra el archivo entero y ya no quedan pistas que
  /// mirar. (Si el que falló es el de audio, la imagen llega y esto es falso.)
  final bool codecErrorWithoutFrame;

  /// Se decodifica por software a propósito y pinta mpv: gira y no usa hardware.
  final bool software;
}

/// ¿Puede el procesador de una TV con [pixels] por fotograma? Los subtítulos de
/// imagen obligan a decodificar por software, y por encima de 1080p una TV de 32
/// bits no llega: mejor el vídeo bueno sin ellos que una película a saltos.
bool softwareCanHandle(num pixels) => pixels <= 1920 * 1088;

const Set<String> _imageSubtitleCodecs = {
  'hdmv_pgs_subtitle',
  'pgssub',
  'dvd_subtitle',
  'dvdsub',
  'dvb_subtitle',
  'dvbsub',
  'xsub',
};

bool isImageSubtitleCodec(String? codec) =>
    codec != null && _imageSubtitleCodecs.contains(codec.toLowerCase());

/// `null` = todo bien (o todavía sin datos).
///
/// Mientras la superficie está suelta (`attached` falso) nunca hay motivo: ahí
/// `vid=no` lo ha puesto Rensi, no un fallo del decodificador.
PlaneFallbackReason? planeFallbackFor(PlaneSnapshot s) {
  if (isImageSubtitleCodec(s.subtitleCodec)) {
    return PlaneFallbackReason.imageSubtitles;
  }
  if (!s.attached) return null;
  if (s.codecErrorWithoutFrame) return PlaneFallbackReason.codecUnsupported;
  if (s.videoTracks == 0) return null;
  if (!s.software && s.rotate % 360 != 0) return PlaneFallbackReason.rotated;
  // mpv quita la pista cuando ni el decodificador ni la salida se entienden.
  if (s.vid == 'no') return PlaneFallbackReason.codecUnsupported;
  // «no» = cayó a decodificar por software, que `mediacodec_embed` no sabe pintar.
  if (!s.software && s.hwdecCurrent == 'no') return PlaneFallbackReason.codecUnsupported;
  return null;
}
