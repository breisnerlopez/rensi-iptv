import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/diagnostics/glyph_probe.dart';

/// Destruye y vuelve a crear la superficie de dibujo de Android, como al ir al
/// Inicio de la TV y volver. Impeller guarda las letras ya dibujadas con ella: al
/// recrearla se dibujan otra vez. Se nota como un parpadeo; no usar con vídeo.
Future<bool> refreshDrawingSurface() async {
  final done = await const MethodChannel('info.breisner.rensi.iptv/pip')
      .invokeMethod<bool>('refreshSurface');
  if (done ?? false) GlyphSheet.sabotaged = false;
  WidgetsBinding.instance.scheduleForcedFrame();
  await WidgetsBinding.instance.endOfFrame;
  return done ?? false;
}
