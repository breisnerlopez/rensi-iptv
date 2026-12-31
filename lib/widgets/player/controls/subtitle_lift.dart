import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Sube los subtítulos [lift] dp mientras las barras tapan la parte baja del
/// vídeo (0 = su sitio). Busca el `Video` bajo [context]: su `SubtitleView`
/// guarda el margen inicial y solo lo cambia por esta orden, no por la
/// configuración.
void liftSubtitles(BuildContext context, EdgeInsets base, double lift) {
  void visit(Element e) {
    if (e is StatefulElement && e.state is VideoState) {
      (e.state as VideoState)
          .setSubtitleViewPadding(base + EdgeInsets.only(bottom: lift));
    } else {
      e.visitChildren(visit);
    }
  }

  (context as Element).visitChildren(visit);
}
