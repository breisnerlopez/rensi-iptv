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
  // Con `correct-pts=no`, la cadencia con la que se reparten las imágenes.
  'fps',
  'container-fps-override',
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

/// Registro de cadencia de la app de pruebas: una línea por segundo con los
/// contadores de imágenes perdidas de mpv y el audio, para saber si las que
/// faltan las descarta mpv (llegan tarde) o las pisa la pantalla.
///
/// [everyMs] > 0 mira además de qué tipo (I/P/B) es la imagen en pantalla cada
/// tantos milisegundos, y cuenta las distintas vistas en el segundo. Va aparte
/// porque preguntar tan a menudo puede alterar lo que se mide.
class QaCadenceLog {
  QaCadenceLog(this.read, this.log, {this.everyMs = 0});

  final Future<String> Function(String name) read;
  final void Function(String line) log;
  final int everyMs;

  static const counters = {
    'frame-drop-count': 'descarta_vo',
    'decoder-frame-drop-count': 'descarta_dec',
    'vo-delayed-frame-count': 'tarde',
    'audio-params/samplerate': 'hz',
    'audio-out-params/samplerate': 'hz_salida',
    'audio-out-params/format': 'formato_salida',
  };

  final _types = <String, int>{};
  String _seen = '';
  bool _busy = false;
  bool _closed = false;

  /// Apunta el tipo de la imagen en pantalla, una vez por imagen ([pos]).
  void sample(String type, String pos) {
    if (type.isEmpty || pos.isEmpty || pos == _seen) return;
    _seen = pos;
    _types[type] = (_types[type] ?? 0) + 1;
  }

  /// La línea del segundo, y empieza a contar el siguiente.
  String line(Map<String, String> values) {
    String v(String s) => s.isEmpty ? '-' : s.replaceAll(' ', '_');
    final out = [
      for (final e in counters.entries) '${e.value}=${v(values[e.key] ?? '')}',
      if (everyMs > 0)
        'tipos=${v(['I', 'P', 'B'].where(_types.containsKey).map((t) => '$t${_types[t]}').join())}',
    ].join(' ');
    _types.clear();
    return 'RENSI_QA_CAD $out';
  }

  Future<void> tick() async {
    if (_busy || _closed) return;
    _busy = true;
    try {
      final values = {for (final k in counters.keys) k: await read(k)};
      if (!_closed) log(line(values));
    } finally {
      _busy = false;
    }
  }

  Future<void> look() async {
    if (_closed) return;
    sample(await read('video-frame-info/picture-type'), await read('time-pos'));
  }

  void close() => _closed = true;
}
