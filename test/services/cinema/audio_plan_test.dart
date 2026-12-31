import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cinema/audio_plan.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';

const _tv = AudioOutput(maxChannels: 8);
const _bar = AudioOutput(
    kind: 'arc', codecs: {'eac3', 'ac3'}, iec61937: true, maxChannels: 6);

void main() {
  AudioPlan plan(
    AudioOutput out, {
    String surround = 'auto',
    bool engine = true,
    bool night = false,
    int dialogue = 0,
    int session = 0,
    bool failed = false,
  }) =>
      planAudio(
          surround: surround,
          output: out,
          canPassthrough: engine,
          night: night,
          dialogue: dialogue,
          session: session,
          failed: failed);

  test('de fábrica, en los altavoces de la TV no se toca nada', () {
    final p = plan(_tv);
    expect(p.properties, AudioPlan.factory);
    expect(p.needsWatch, isFalse);
  });

  test('con un equipo de 5.1, Automático manda varios canales con respaldo', () {
    final p = plan(_bar);
    expect(p.ao, 'audiotrack,opensles');
    expect(p.properties['audio-channels'], '5.1,stereo');
    expect(p.properties['audio-spdif'], '');
    expect(p.needsWatch, isTrue);
  });

  test('Estéreo manda aunque el equipo admita más', () {
    expect(plan(_bar, surround: 'stereo').properties, AudioPlan.factory);
  });

  test('el paso directo pide motor, equipo y no haber fallado', () {
    expect(plan(_bar, surround: 'passthrough').properties['audio-spdif'],
        'ac3,eac3');
    // Con el libmpv de hoy en Android: varios canales, nunca una pista muda.
    final today = plan(_bar, surround: 'passthrough', engine: false);
    expect(today.properties['audio-spdif'], '');
    expect(today.properties['audio-channels'], '5.1,stereo');
    expect(plan(_tv, surround: 'passthrough').properties['audio-spdif'], '');
    expect(plan(_bar, surround: 'passthrough', failed: true).properties,
        AudioPlan.factory);
  });

  test('modo noche: efecto del sistema en estéreo, compresión Dolby si no', () {
    final effect = plan(_tv, night: true, session: 41);
    expect(effect.nightEffect, isTrue);
    expect(effect.ao, 'audiotrack,opensles');
    expect(effect.properties['audiotrack-session-id'], '41');
    expect(effect.properties['ad-lavc-ac3drc'], '0');
    for (final p in [
      plan(_tv, night: true),
      plan(_bar, night: true, session: 41),
      plan(_tv, night: true, session: 41, failed: true),
    ]) {
      expect(p.nightEffect, isFalse);
      expect(p.properties['ad-lavc-ac3drc'], '1');
    }
  });

  test('los diálogos suben el canal central al mezclar, sin salir de opensles',
      () {
    final p = plan(_tv, dialogue: 2);
    expect(p.properties['audio-swresample-o'], contains('center_mix_level=1.2'));
    // Normalizar bajaría también las voces.
    expect(p.properties['audio-normalize-downmix'], 'no');
    expect(p.properties['af'], startsWith('format=floatp,lavfi=[equalizer='));
    expect(p.ao, 'opensles');
    // Sin mezclar no hay canal central que repartir.
    expect(plan(_bar, dialogue: 2).properties['audio-swresample-o'], '');
    // Sin decodificar no hay nada que filtrar.
    expect(
        plan(_bar, surround: 'passthrough', dialogue: 2).properties['af'], '');
  });

  test('los diálogos suben de verdad y sin más pico que la mezcla normal', () {
    const normal = 0.7071; // de cada uno: centro y trasero
    double level(AudioPlan p, String name) => double.parse(
        RegExp('$name=([0-9.]+)').firstMatch(p.properties['audio-swresample-o']!)![1]!);
    var last = normal;
    for (final n in [1, 2]) {
      final p = plan(_tv, dialogue: n);
      final center = level(p, 'center_mix_level');
      final surround = level(p, 'surround_mix_level');
      expect(center, greaterThan(last));
      expect(surround, lessThan(normal));
      expect(1 + center + surround, lessThanOrEqualTo(1 + 2 * normal));
      last = center;
      final gains = RegExp(r':g=(-?\d+)').allMatches(p.properties['af']!);
      expect(gains, hasLength(2));
      expect(gains.every((g) => int.parse(g[1]!) <= 0), isTrue);
    }
  });

  group('vigilancia', () {
    test('tres lecturas sin avanzar son un equipo mudo', () {
      final w = AudioWatch();
      bool beat(double? pts, {String ao = 'audiotrack'}) =>
          w.beat(currentAo: ao, audioTrack: '1', audioPts: pts);
      expect(beat(1), isFalse);
      expect(beat(3), isFalse);
      expect(beat(3), isFalse);
      expect(beat(3), isFalse);
      expect(beat(3), isTrue);
    });
    test('sin salida abierta también, y con la pista apagada nunca', () {
      final w = AudioWatch();
      for (var i = 0; i < 9; i++) {
        expect(w.beat(currentAo: '', audioTrack: 'no', audioPts: null), isFalse);
      }
      expect(w.beat(currentAo: '', audioTrack: '1', audioPts: null), isFalse);
      expect(w.beat(currentAo: '', audioTrack: '1', audioPts: null), isFalse);
      expect(w.beat(currentAo: '', audioTrack: '1', audioPts: null), isTrue);
    });
    test('si avanza, deja de mirar', () {
      final w = AudioWatch();
      for (var i = 0; i <= AudioWatch.enough; i++) {
        w.beat(currentAo: 'audiotrack', audioTrack: '1', audioPts: i * 2.0);
      }
      expect(w.done, isTrue);
    });
  });
}
