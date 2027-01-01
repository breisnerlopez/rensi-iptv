import 'package:rensi_iptv/playback/interlaced_marks.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';

/// Variantes de cómo se le pide el vídeo al decodificador y cómo se entrega a la
/// pantalla, para medir en una TV cuál evita los reinicios de su cadena de imagen
/// con canales entrelazados (docs/PLANO-VIDEO.md, regla 20). Solo en la app de
/// pruebas, solo en directo y solo con el motor propio; de fábrica, ninguna.
abstract final class OutputTrials {
  /// `qa_formato`: lo que se añade al formato de MediaCodec.
  static const formats = {
    // La cadencia del vídeo (`frame-rate`): sin ella el decodificador la adivina.
    'cadencia': 'rensi_cadencia=1',
    // Lo que pone Media3 (ExoPlayer) y FFmpeg no.
    'media3': 'rensi_cadencia=1,rensi_formato=priority:0+max-width:ancho'
        '+max-height:alto+operating-rate:cadencia',
  };

  /// Propiedades de mpv que hay que escribir antes de abrir. Vacío si no toca.
  static Future<Map<String, String>> properties({required bool live}) async {
    if (!InterlacedMarks.available) return const {};
    final on = kRensiQa && live;
    final format = on ? formats[(await qaFormato.read()).trim()] : null;
    final timed = on && (await qaSalidaHora.read()).trim() == 'si';
    return {
      'vd-lavc-o': format ?? '',
      // El fotograma va a la superficie con su hora, no «cuanto antes».
      'mediacodec-embed-timed': timed ? 'yes' : 'no',
    };
  }
}
