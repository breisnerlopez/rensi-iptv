/// Cuentas de la medida del sonido: puras, para poder probarlas sin aparato.
/// Los tonos son los de los clips de `scripts/make_sound_clips.sh`.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// Canal → frecuencia. La del frontal izquierdo cambia con cada pista: así se
/// sabe CUÁL suena por lo que sale, no por lo que dice mpv.
const Map<String, int> kChannelTones = {
  'FR': 800, 'FC': 1100, 'LFE': 60, 'SL': 1700, 'SR': 2300, //
};
const Map<String, int> kTrackTones = {
  'eac3': 500, 'ac3': 560, 'dts': 620, 'aac': 3000, //
};
const int kBeepHz = 1000;

/// Por debajo de esto no se oye junto a los demás.
const double kAudibleDb = -60;

/// Amplitud de [hz] en dB respecto a un seno a plena escala. [pcm] son muestras
/// de 16 bits entrelazadas. Se usan segundos enteros: con tonos de Hz enteros,
/// ninguno se cuela en otro.
double toneDb(Int16List pcm, int hz,
    {required int channel, required int channels, int rate = 48000, int from = 0, int? count}) {
  final frames = pcm.length ~/ channels - from;
  final n = count ?? frames ~/ rate * rate;
  if (n <= 0 || n > frames) return double.negativeInfinity;
  final w = 2 * math.pi * hz / rate, k = 2 * math.cos(w);
  var s1 = 0.0, s2 = 0.0;
  for (var i = 0; i < n; i++) {
    final s = pcm[(from + i) * channels + channel] + k * s1 - s2;
    s2 = s1;
    s1 = s;
  }
  final power = s1 * s1 + s2 * s2 - k * s1 * s2;
  return _db(2 * math.sqrt(math.max(power, 0)) / n);
}

double rmsDb(Int16List pcm, {int from = 0, int? to}) {
  final end = math.min(to ?? pcm.length, pcm.length);
  if (end <= from) return double.negativeInfinity;
  var sum = 0.0;
  for (var i = from; i < end; i++) {
    sum += pcm[i] * pcm[i];
  }
  return _db(math.sqrt(sum / (end - from)));
}

double _db(double amplitude) =>
    amplitude <= 0 ? double.negativeInfinity : 20 * math.log(amplitude / 32768) / math.ln10;

double? round1(double v) => v.isFinite ? (v * 10).round() / 10 : null;

/// Qué canales de origen hay en una grabación estéreo y qué pista suena.
Map<String, Object?> analyzeTones(Int16List pcm) {
  double level(int hz, int ch) => toneDb(pcm, hz, channel: ch, channels: 2);
  final tracks = {
    for (final MapEntry(key: name, value: hz) in kTrackTones.entries)
      name: math.max(level(hz, 0), level(hz, 1)),
  };
  final loudest = tracks.entries.reduce((a, b) => a.value >= b.value ? a : b);
  final playing = loudest.value > kAudibleDb ? loudest.key : null;
  final front = playing == null ? null : kTrackTones[playing]!;
  Map<String, Object?> channel(int hz) {
    final l = level(hz, 0), r = level(hz, 1);
    return {
      'izq': round1(l),
      'der': round1(r),
      'seOye': math.max(l, r) > kAudibleDb,
    };
  }

  return {
    'pista': playing,
    'rms': round1(rmsDb(pcm)),
    'canales': {
      if (front != null) 'FL': channel(front),
      if (playing == 'aac')
        'FR': channel(3500)
      else
        for (final MapEntry(key: name, value: hz) in kChannelTones.entries)
          name: channel(hz),
    },
  };
}

/// Hora (ns) a la que empieza cada pitido: primera muestra fuerte tras al menos
/// 300 ms en calma.
List<int> beepOnsets(Int16List pcm, {required int channels, required int startNs, int rate = 48000}) {
  var peak = 0;
  for (final v in pcm) {
    if (v.abs() > peak) peak = v.abs();
  }
  if (peak < 60) return const []; // −55 dB: silencio
  final threshold = peak ~/ 4, quiet = rate * 3 ~/ 10;
  final out = <int>[];
  var last = 0;
  for (var i = 0; i * channels < pcm.length; i++) {
    if (pcm[i * channels].abs() < threshold) continue;
    if (i - last > quiet) out.add(startNs + i * 1000000000 ~/ rate);
    last = i;
  }
  return out;
}

/// Hora de cada destello: el paso de oscuro a claro, entre la última copia oscura
/// y la primera clara. [points] alterna hora y brillo.
List<int> flashOnsets(List<int> points) {
  final out = <int>[];
  for (var i = 2; i + 1 < points.length; i += 2) {
    if (points[i - 1] < 128 && points[i + 1] >= 128) {
      out.add((points[i - 2] + points[i]) ~/ 2);
    }
  }
  return out;
}

/// Desfase entre pitidos y destellos, que en el clip empiezan a la vez y se
/// repiten cada segundo. Positivo: el sonido va por detrás de la imagen.
({int? medianMs, int spreadMs, int pairs}) offsetMs(List<int> beeps, List<int> flashes) {
  final diffs = <int>[];
  for (final b in beeps) {
    if (flashes.isEmpty) break;
    final near = flashes.reduce((x, y) => (x - b).abs() <= (y - b).abs() ? x : y);
    final d = (b - near) ~/ 1000000;
    if (d.abs() < 500) diffs.add(d);
  }
  if (diffs.length < 3) return (medianMs: null, spreadMs: 0, pairs: diffs.length);
  diffs.sort();
  return (
    medianMs: diffs[diffs.length ~/ 2],
    spreadMs: diffs.last - diffs.first,
    pairs: diffs.length,
  );
}

/// Cuánto se aparta, en la mediana, cada hora de [seen] de la más próxima de
/// [truth]. Null con menos de tres parejas.
int? biasMs(List<int> seen, List<int> truth) => offsetMs(seen, truth).medianMs;

/// Separación entre lo que se vio u oyó y cuando mpv cree que toca. [clock] son
/// lecturas (hora, segundo del vídeo) y [phase] el momento de cada segundo en
/// que el clip pita y destella. Positivo: sale más tarde de lo que mpv cree.
int? clockErrorMs(List<int> onsets, List<(int, double)> clock, {double phase = .48}) {
  if (clock.length < 5 || onsets.length < 3) return null;
  final zeros = [for (final (t, pts) in clock) t - (pts * 1e9).round()]..sort();
  final zero = zeros[zeros.length ~/ 2];
  final errors = [
    for (final t in onsets)
      () {
        final e = (t - zero) / 1e9 - phase;
        return ((e - e.roundToDouble()) * 1000).round();
      }(),
  ]..sort();
  return errors[errors.length ~/ 2];
}

/// Desfase sin lo que añade el método: la captura llega [audioBias] tarde y la
/// copia de imagen ve el cuadro [imageBias] después de pintarlo.
int? correctedMs(int? raw, {int? audioBias, int? imageBias}) =>
    raw == null || audioBias == null || imageBias == null
        ? null
        : raw - audioBias + imageBias;
