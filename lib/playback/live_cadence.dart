/// En las TV MediaTek, con señales progresivas de 29,97 o 30 imágenes por
/// segundo de hasta 1080 líneas, el decodificador por hardware devuelve marcas
/// de tiempo repetidas para una imagen de cada cuatro o cinco. mpv presenta
/// según esas marcas y, directo al plano (`mediacodec_embed`), las suelta sin
/// hora: dos caen en el mismo refresco y una se pisa (medido: unas 23 por
/// segundo, a tirones). Detalle y medidas: `docs/PLANO-VIDEO.md`, regla 21.
///
/// Aquí, la regla entera. Para cambiar de remedio basta [liveCadenceDefault]
/// (y [liveCadencePathDefault]).
library;

import 'package:flutter/foundation.dart';

/// Qué se hace con un canal al que le pasa.
enum LiveCadenceRemedy {
  /// Nada: se queda directo al plano.
  none('nada'),

  /// Pinta mpv ([PlaneEngine.hardware]).
  copy('copia'),

  /// Se ignoran las marcas de tiempo que devuelve el decodificador (son las
  /// que salen irregulares) y las imágenes se reparten a cadencia constante
  /// (`correct-pts=no` de mpv), por el camino [liveCadencePath].
  retime('retemporiza'),

  /// Sigue directo al plano, a [liveCadenceSlowRate]: las imágenes salen
  /// mejor repartidas, a costa de ir quedándose atrás del directo.
  slow('ritmo');

  const LiveCadenceRemedy(this.label);

  /// Como sale en el registro (`cadencia remedio=…`).
  final String label;
}

/// El remedio de fábrica para los canales que cumplen [liveCadenceAffected].
/// ESTA es la constante que se cambia para elegir otro.
const liveCadenceDefault = LiveCadenceRemedy.retime;

/// Por dónde va la imagen con [LiveCadenceRemedy.retime].
enum LiveCadencePath {
  /// Directo al plano (`mediacodec_embed`).
  direct('plano'),

  /// Pinta mpv ([PlaneEngine.hardware]).
  copy('copia');

  const LiveCadencePath(this.label);
  final String label;
}

/// El camino de fábrica al re-temporizar. ESTA es la otra constante.
const liveCadencePathDefault = LiveCadencePath.direct;

@visibleForTesting
LiveCadencePath? liveCadencePathOverride;

LiveCadencePath get liveCadencePath =>
    liveCadencePathOverride ?? liveCadencePathDefault;

/// ¿El remedio en vigor pasa el canal a que pinte mpv?
bool get liveCadenceByCopy =>
    liveCadenceRemedy == LiveCadenceRemedy.copy ||
    (liveCadenceRemedy == LiveCadenceRemedy.retime &&
        liveCadencePath == LiveCadencePath.copy);

/// Al re-temporizar manda la cadencia con la que el reproductor creó el
/// decodificador ([container], su `container-fps`): solo se hace si es la de
/// la cabecera ([declared]). Sin ella mpv repartiría a 25.
bool liveRetimeAgrees(double declared, double? container) =>
    container != null && (declared - container).abs() <= 0.02;

/// Desfase entre audio e imagen a partir del cual se vuelve a anclar.
const liveRetimeMaxAvsync = 0.08;

/// Vigila el desfase que dice el reproductor, con una lectura por segundo:
/// avisa cuando lleva dos segundos seguidos por encima de
/// [liveRetimeMaxAvsync].
class LiveRetimeWatch {
  int _over = 0;

  /// True si toca volver a anclar. [avsync] en segundos, `null` si no se sabe.
  bool add(double? avsync) {
    if (avsync == null || avsync.abs() <= liveRetimeMaxAvsync) {
      _over = 0;
      return false;
    }
    if (++_over < 3) return false;
    _over = 0;
    return true;
  }

  /// Imágenes que el decodificador ha tirado sin contarlas ([count] es el
  /// total de `decoder-frame-drop-count`): cada una descoloca el reparto.
  /// True si han subido desde la última lectura.
  bool dropped(int? count) {
    if (count == null) return false;
    final more = _drops != null && count > _drops!;
    _drops = count;
    return more;
  }

  int? _drops;

  void reset() {
    _over = 0;
    _drops = null;
  }
}

/// Solo para probar las otras ramas.
@visibleForTesting
LiveCadenceRemedy? liveCadenceOverride;

/// Lo que pide la app de pruebas (`qa_cadence_remedy`), para comparar en una
/// TV con y sin remedio. Fuera de ella nadie lo escribe.
LiveCadenceRemedy? liveCadenceQa;

/// `nada`, `copia`, `ritmo` o `retemporiza`; otra cosa, `null` (el de fábrica).
LiveCadenceRemedy? liveCadenceParse(String name) {
  for (final r in LiveCadenceRemedy.values) {
    if (r.label == name.trim()) return r;
  }
  return null;
}

/// El remedio en vigor.
LiveCadenceRemedy get liveCadenceRemedy =>
    liveCadenceOverride ?? liveCadenceQa ?? liveCadenceDefault;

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

/// Cada cuántos segundos se vuelve a anclar por si acaso: nada dice cuánto se
/// ha ido de verdad la imagen respecto al audio (cada imagen que falte son
/// 33 ms, y la cadencia del contenedor puede no ser exacta: hasta 40 ms por
/// minuto con el margen de [liveRetimeAgrees]). Cada ancla puede costar un
/// hueco de 67 ms: una por minuto son 0,017 por segundo.
const liveRetimePeriod = 60;

/// Tope de anclas por minuto. Pasado, el remedio se quita en ese canal.
const liveRetimeMaxAnchors = 6;

/// Cuenta las anclas del último minuto.
class LiveRetimeBudget {
  final _at = <int>[];

  /// ¿Cabe otra en el segundo [second] (un contador que solo sube)?
  bool allow(int second) {
    _at.removeWhere((s) => second - s >= 60);
    if (_at.length >= liveRetimeMaxAnchors) return false;
    _at.add(second);
    return true;
  }

  void reset() => _at.clear();
}

/// Por qué NO se re-temporiza un canal, para el registro: toda negativa deja
/// su motivo. `null` si sí toca. [here]: es una TV de las medidas y el plano
/// es su salida de fábrica. [container]: el `container-fps` del reproductor.
String? liveRetimeWhyNot({
  required bool here,
  required bool isLive,
  required String decoder,
  required bool interlaced,
  required double? fps,
  required int height,
  required double? container,
}) {
  if (!isLive) return 'no_directo';
  if (!here) return 'plano';
  if (decoder != 'auto') return 'decodificador';
  if (interlaced) return 'entrelazado';
  if (fps == null) return 'sin_cadencia';
  if (height <= 0 || height > liveCadenceMaxHeight) return 'alto';
  if (!liveCadenceAffected(interlaced: false, fps: fps, height: height)) {
    return 'cadencia';
  }
  if (container == null) return 'sin_fps_contenedor';
  if (!liveRetimeAgrees(fps, container)) return 'fps_contenedor';
  return null;
}
