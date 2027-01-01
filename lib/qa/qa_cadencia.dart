/// Interruptores de la app de pruebas para medir en una TV de dónde sale la
/// cadencia irregular de los canales a 29,97 por el plano directo. Fuera de la
/// app de pruebas nada de esto se lee.
library;

/// Las únicas opciones de mpv que se dejan escribir con `qa_mpv`: sincronía
/// del vídeo con la pantalla y cola de fotogramas ya decodificados.
const qaMpvAllowed = {
  'video-sync',
  'override-display-fps',
  'interpolation',
  'video-timing-offset',
  'video-latency-hacks',
  'framedrop',
  'hwdec-extra-frames',
  'vd-queue-enable',
  'vd-queue-max-samples',
  'vd-queue-max-secs',
  // El reloj de audio, que es el que marca cuándo sale cada imagen.
  'ao',
  'audio-buffer',
  'opensles-frames-per-enqueue',
  'opensles-buffer-size-in-ms',
  'autosync',
  'mc',
  'correct-pts',
  'initial-audio-sync',
};

/// `clave=valor;clave=valor` → solo las de [qaMpvAllowed], con valor corto y
/// sin rarezas. Lo demás se ignora. Se separa con `;` porque `qa_pref` ya
/// parte por comas.
Map<String, String> qaMpvOptions(String raw) {
  final out = <String, String>{};
  for (final part in raw.split(RegExp('[;,]'))) {
    final at = part.indexOf('=');
    if (at <= 0) continue;
    final key = part.substring(0, at).trim();
    final value = part.substring(at + 1).trim();
    if (!qaMpvAllowed.contains(key)) continue;
    if (!RegExp(r'^[a-z0-9.\-]{1,24}$').hasMatch(value)) continue;
    out[key] = value;
  }
  return out;
}

/// La pista de cadencia que el plano da al sistema para un vídeo de [fps]
/// según `qa_plane_hint`: vacío = la del vídeo (lo de siempre), `off` = ninguna
/// (0 la retira), `30` = 30 exactos.
double qaPlaneHint(String pref, double fps) => switch (pref.trim()) {
      'off' => 0,
      '30' => 30,
      _ => fps,
    };
