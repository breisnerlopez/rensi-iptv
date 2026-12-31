import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_commands.dart';
import 'package:rensi_iptv/qa/qa_sound_math.dart';

/// Estéreo con cada tono (Hz → amplitud izquierda y derecha, sobre 1).
Int16List _stereo(Map<int, (double, double)> tones, {int seconds = 2}) {
  final out = Int16List(48000 * seconds * 2);
  for (var i = 0; i < out.length ~/ 2; i++) {
    var l = 0.0, r = 0.0;
    tones.forEach((hz, a) {
      final s = math.sin(2 * math.pi * hz * i / 48000 + hz);
      l += a.$1 * s;
      r += a.$2 * s;
    });
    out[2 * i] = (l * 32767).round();
    out[2 * i + 1] = (r * 32767).round();
  }
  return out;
}

void main() {
  test('cada canal de origen se reconoce en la mezcla, y el que falta también',
      () {
    final r = analyzeTones(_stereo({
      500: (.1, 0), 800: (0, .1), 1100: (.07, .07), 1700: (.07, 0), //
    }));
    expect(r['pista'], 'eac3');
    final c = r['canales']! as Map<String, Object?>;
    Map<String, Object?> ch(String n) => c[n]! as Map<String, Object?>;
    expect(ch('FL')['izq'], closeTo(-20, .2));
    expect(ch('FC')['izq'], closeTo(-23.1, .2));
    expect(ch('FC')['der'], closeTo(-23.1, .2));
    expect(ch('SL')['seOye'], isTrue);
    expect(ch('SR')['seOye'], isFalse);
    expect(ch('LFE')['seOye'], isFalse);
  });

  test('la pista se sabe por lo que suena; en silencio, ninguna', () {
    expect(analyzeTones(_stereo({620: (.1, 0)}))['pista'], 'dts');
    final aac = analyzeTones(_stereo({3000: (.1, 0), 3500: (0, .1)}));
    expect(aac['pista'], 'aac');
    expect((aac['canales']! as Map).keys, ['FL', 'FR']);
    expect(analyzeTones(Int16List(192000))['pista'], isNull);
  });

  test('desfase entre pitido y destello', () {
    const start = 5000000000;
    final pcm = Int16List(48000 * 5 * 2);
    for (var s = 0; s < 5; s++) {
      final at = (48000 * (s + .52)).round(); // 40 ms después del destello
      for (var i = at; i < at + 4800; i++) {
        pcm[2 * i] = pcm[2 * i + 1] =
            (12000 * math.sin(2 * math.pi * 1000 * i / 48000)).round();
      }
    }
    final light = <int>[
      for (var ms = 0; ms < 5000; ms += 20)
        ...[start + ms * 1000000, ms % 1000 >= 480 && ms % 1000 < 600 ? 235 : 16],
    ];
    final beeps = beepOnsets(pcm, channels: 2, startNs: start);
    final flashes = flashOnsets(light);
    expect(beeps, hasLength(5));
    expect(flashes, hasLength(5));
    final o = offsetMs(beeps, flashes);
    expect(o.pairs, 5);
    expect(o.medianMs, closeTo(50, 2)); // 40 + media copia (20 ms / 2)
    expect(o.spreadMs, lessThan(3));
    expect(offsetMs(beeps, const []).medianMs, isNull);
  });

  test('error frente al reloj de mpv y desfase sin lo que añade el método', () {
    const zero = 7000000000;
    final clock = [for (var i = 0; i < 40; i++) (zero + i * 250000000, i * .25)];
    List<int> at(double late) =>
        [for (var s = 1; s < 8; s++) zero + ((s + .48 + late) * 1e9).round()];
    expect(clockErrorMs(at(.12), clock), 120);
    expect(clockErrorMs(at(-.03), clock), -30);
    expect(clockErrorMs(at(0), const []), isNull);
    // La captura tarda 130 y la copia 10: de 165 quedan 45.
    expect(correctedMs(165, audioBias: 130, imageBias: 10), 45);
    expect(correctedMs(165, audioBias: null, imageBias: 10), isNull);
  });

  test('órdenes', () {
    QaCommand one(String cmd, [String? arg]) => parseQaIntent(
        extras: {'qa_cmd': cmd, if (arg != null) 'qa_arg': arg}).single;
    expect((one('sound-listen', '7|6|1') as QaSoundOrder).arg, '7|6|1');
    expect((one('sound-sync') as QaSoundOrder).order, 'sync');
    expect((one('sound-calibrate') as QaSoundOrder).order, 'calibrate');
    expect(one('sound-ao'), isA<QaInvalid>());
    expect(one('sound-track'), isA<QaInvalid>());
    expect(one('sound-otra'), isA<QaInvalid>());
  });
}
