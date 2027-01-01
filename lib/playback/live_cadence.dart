/// En las TV MediaTek, con el decodificador directo al plano
/// (`mediacodec_embed`) el reproductor suelta cada imagen a la pantalla sin
/// hora de presentación. Con señales progresivas de 29,97 o 30 imágenes por
/// segundo de hasta 1080 líneas, una de cada cuatro no llega a verse (medido:
/// unas 23 por segundo, a tirones). Si pinta mpv (`vo=gpu` con
/// `hwdec=mediacodec`, lo mismo que con los entrelazados, `InterlacedCopy`) se
/// ven las 30, aunque no perfectamente espaciadas: es el mal menor.
///
/// Aquí, la regla entera. Para cambiar de remedio basta [liveCadenceRemedy].
library;

import 'package:flutter/foundation.dart';

/// Qué se hace con un canal al que le pasa.
enum LiveCadenceRemedy {
  /// Nada: se queda directo al plano.
  none('nada'),

  /// Pinta mpv ([PlaneEngine.hardware]).
  copy('copia'),

  /// Sigue directo al plano, a [liveCadenceSlowRate]: las imágenes salen
  /// mejor repartidas, a costa de ir quedándose atrás del directo.
  slow('ritmo');

  const LiveCadenceRemedy(this.label);

  /// Como sale en el registro (`cadencia remedio=…`).
  final String label;
}

/// El remedio de fábrica para los canales que cumplen [liveCadenceAffected].
/// ESTA es la constante que se cambia para elegir otro.
const liveCadenceDefault = LiveCadenceRemedy.copy;

/// Solo para probar las otras ramas.
@visibleForTesting
LiveCadenceRemedy? liveCadenceOverride;

/// El remedio en vigor.
LiveCadenceRemedy get liveCadenceRemedy =>
    liveCadenceOverride ?? liveCadenceDefault;

/// Velocidad con el remedio [LiveCadenceRemedy.slow].
const liveCadenceSlowRate = 0.96;

/// Margen alrededor de 29,97 y 30.
const liveCadenceTolerance = 0.1;

/// Alto codificado máximo: 1080 líneas se codifican como 1088.
const liveCadenceMaxHeight = 1088;

/// ¿Es una de las señales que pierden imágenes? [fps] y [height] son los de la
/// cabecera del vídeo (`null` o 0 = no se sabe: no). Solo progresivo: los
/// entrelazados ya van por copia por lo suyo. 4K y 50/59,94 quedan fuera.
bool liveCadenceAffected({
  required bool interlaced,
  required double? fps,
  required int height,
}) =>
    !interlaced &&
    fps != null &&
    height > 0 &&
    height <= liveCadenceMaxHeight &&
    fps >= 29.97 - liveCadenceTolerance &&
    fps <= 30 + liveCadenceTolerance;

/// El remedio para un canal, con [remedy] como elección. Solo en directo y con
/// el decodificador en «Automático»: quien eligió un modo a mano manda.
LiveCadenceRemedy liveCadenceFor({
  required bool isLive,
  required String decoder,
  required bool interlaced,
  required double? fps,
  required int height,
  LiveCadenceRemedy? remedy,
}) =>
    isLive &&
            decoder == 'auto' &&
            liveCadenceAffected(interlaced: interlaced, fps: fps, height: height)
        ? remedy ?? liveCadenceRemedy
        : LiveCadenceRemedy.none;

/// `29.97p`, para el registro.
String liveCadenceReason(double fps) => '${fps.toStringAsFixed(2)}p';
