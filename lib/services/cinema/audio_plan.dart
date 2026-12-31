import 'package:flutter/foundation.dart';

import 'cinema_device.dart';

/// Lo que se le pide a mpv para el sonido.
@immutable
class AudioPlan {
  const AudioPlan(this.properties, {this.nightEffect = false});

  /// Lo que media_kit y mpv traen puesto: OpenSL ES, que solo da estéreo.
  static const Map<String, String> factory = {
    'ad-lavc-ac3drc': '0',
    'audio-swresample-o': '',
    'audio-normalize-downmix': 'no',
    'audio-spdif': '',
    'audio-channels': 'auto-safe',
    'af': '',
    'ao': 'opensles',
  };

  static const stereo = AudioPlan(factory);

  final Map<String, String> properties;

  /// Comprimir con el efecto del sistema (la sesión de `audiotrack`).
  final bool nightEffect;

  String get ao => properties['ao']!;

  /// Sale por un camino que puede no sonar: hay que vigilarlo.
  bool get needsWatch => ao != factory['ao'];
}

/// Decide cómo sale el sonido. [failed]: con este equipo ya se probó y no sonó.
///
/// - `audiotrack` es la única salida de mpv en Android que da más de dos canales;
///   detrás va `opensles`, por si no abre.
/// - El refuerzo de diálogos sube el canal central al mezclar 5.1 en estéreo, que
///   es donde están las voces, y baja los traseros en la misma medida: con todos
///   los canales a tope, el pico es el de siempre (1 + 0,707 + 0,707). No se
///   normaliza, porque eso baja también las voces.
/// - En lo que no se mezcla solo recorta graves y agudos ([dialogueFilter]).
AudioPlan planAudio({
  required String surround,
  required AudioOutput output,
  required bool canPassthrough,
  bool night = false,
  int dialogue = 0,
  int session = 0,
  bool failed = false,
  bool canFilter = true,
}) {
  final p = Map.of(AudioPlan.factory);
  final direct = surround == 'passthrough' &&
      canPassthrough &&
      output.iec61937 &&
      output.codecs.isNotEmpty &&
      !failed;
  final wide = surround != 'stereo' && output.isMultichannel && !failed;
  if (direct) p['audio-spdif'] = (output.codecs.toList()..sort()).join(',');
  if (wide) {
    p['audio-channels'] =
        output.maxChannels >= 8 ? '7.1,5.1,stereo' : '5.1,stereo';
  }
  // El efecto del sistema no llega a las salidas directas de varios canales.
  final effect = night && !wide && !direct && session > 0 && !failed;
  if (night && !effect) p['ad-lavc-ac3drc'] = '1';
  if (dialogue > 0 && !direct) {
    if (!wide) {
      p['audio-swresample-o'] = dialogue == 1
          ? 'center_mix_level=1.0,surround_mix_level=0.41'
          : 'center_mix_level=1.2,surround_mix_level=0.2';
    }
    if (canFilter) p['af'] = dialogueFilter(dialogue);
  }
  if (direct || wide || effect) {
    p['ao'] = 'audiotrack,opensles';
    if (session > 0) p['audiotrack-session-id'] = '$session';
  }
  return AudioPlan(Map.unmodifiable(p), nightEffect: effect);
}

/// Menos graves y agudos alrededor de la voz. Solo recorta, así que no satura. El libmpv de Android solo trae el
/// filtro `equalizer`, y sin conversor: por eso el formato va fijado antes.
String dialogueFilter(int level) {
  final (low, high) = level == 1 ? (-3, -2) : (-6, -4);
  return 'format=floatp,'
      'lavfi=[equalizer=f=100:t=o:w=2:g=$low,equalizer=f=10000:t=o:w=1.5:g=$high]';
}

/// Vigila que el sonido salga de verdad. Un equipo puede aceptar el formato y no
/// sonar, sin que mpv dé error.
class AudioWatch {
  static const maxBad = 3;
  static const enough = 10;
  int _bad = 0;
  int _good = 0;
  double? _last;

  bool get done => _good >= enough;

  /// Una lectura cada 2 s mientras se reproduce. `true` = no suena.
  bool beat({
    required String currentAo,
    required String audioTrack,
    required double? audioPts,
  }) {
    // Sin pista de audio (o apagada) no hay nada que oír.
    if (audioTrack.isEmpty || audioTrack == 'no') {
      _bad = 0;
      return false;
    }
    final last = _last;
    _last = audioPts;
    if (last == null && audioPts != null && currentAo.isNotEmpty) return false;
    final moving = audioPts != null && last != null && audioPts != last;
    if (currentAo.isNotEmpty && moving) {
      _bad = 0;
      _good++;
      return false;
    }
    return ++_bad >= maxBad;
  }
}
