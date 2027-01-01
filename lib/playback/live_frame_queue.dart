/// Fotogramas que mpv deja decodificados por adelantado en un canal en directo
/// que va por el plano directo (`vo=mediacodec_embed`). 0 lo apaga.
///
/// Por qué: de fábrica mpv pide cada imagen al decodificador justo cuando le
/// toca, y el MediaCodec de las TV MediaTek las entrega a tandas (medido:
/// 17-17-33-67 ms). La que llega tarde se pinta en el acto y la siguiente, que
/// ya toca, también: dos en el mismo refresco, y el compositor se queda con
/// una. En un canal 1080p a 29,97 en pantalla de 60,00 Hz se perdía 1 de cada
/// 4–5 (23 imágenes/s en vez de 30) sin que mpv contara ningún descarte. Con
/// el decodificador en su hilo y unas pocas imágenes de adelanto, las tandas
/// dejan de llegar justas.
///
/// Solo en directo y solo por plano directo: por copia o por software pinta
/// mpv y no pasa; en cine no se ha medido y no se toca.
const kLiveFrameQueue = 3;

/// Las opciones de mpv de esa cola para lo que se va a reproducir.
/// [directPlane]: el decodificador entrega directo a la superficie (no pinta
/// mpv).
Map<String, String> liveFrameQueueOptions({
  required bool isLive,
  required bool directPlane,
  int frames = kLiveFrameQueue,
}) {
  final on = isLive && directPlane && frames > 0;
  return {
    'vd-queue-enable': on ? 'yes' : 'no',
    if (on) 'vd-queue-max-samples': '$frames',
  };
}
