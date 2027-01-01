import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/interlaced_copy.dart';
import 'package:rensi_iptv/playback/live_cadence.dart';

void main() {
  test('el remedio de fábrica, en una constante', () {
    expect(liveCadenceDefault, LiveCadenceRemedy.copy);
    expect(liveCadenceRemedy, liveCadenceDefault);
    expect(LiveCadenceRemedy.slow.label, 'ritmo');
    expect(liveCadenceSlowRate, 0.96);
    expect(LiveCadenceRemedy.copy.label, 'copia');
    expect(liveCadenceReason(29.97), '29.97p');
    expect(liveCadenceReason(30), '30.00p');
  });

  test('qué señales entran: progresivo, 29,97 o 30 (±0,1), hasta 1080', () {
    const casos = [
      // (entrelazado, fps, alto, entra)
      (false, 29.97, 1088, true),
      (false, 30.0, 1088, true),
      (false, 29.87, 1088, true),
      (false, 30.1, 1088, true),
      (false, 29.97, 720, true),
      (false, 30.0, 576, true),
      (false, 29.86, 1088, false),
      (false, 30.11, 1088, false),
      (false, 25.0, 1088, false),
      (false, 23.976, 1088, false),
      (false, 50.0, 1088, false),
      (false, 59.94, 1088, false),
      (false, 60.0, 720, false),
      (false, 29.97, 2160, false),
      (false, 29.97, 1440, false),
      (false, 29.97, 0, false),
      (false, null, 1088, false),
      (true, 29.97, 1088, false),
      (true, 25.0, 1088, false),
    ];
    for (final (interlaced, fps, alto, entra) in casos) {
      expect(
          liveCadenceAffected(interlaced: interlaced, fps: fps, height: alto),
          entra,
          reason: '$interlaced $fps $alto');
    }
  });

  test('solo en directo y con el decodificador en automático', () {
    LiveCadenceRemedy para(
            {bool isLive = true,
            String decoder = 'auto',
            LiveCadenceRemedy? remedy}) =>
        liveCadenceFor(
            isLive: isLive,
            decoder: decoder,
            interlaced: false,
            fps: 29.97,
            height: 1088,
            remedy: remedy);
    expect(para(), LiveCadenceRemedy.copy);
    expect(para(isLive: false), LiveCadenceRemedy.none);
    for (final manual in const ['hw_direct', 'hw_copy', 'software']) {
      expect(para(decoder: manual), LiveCadenceRemedy.none, reason: manual);
    }
    // Cambiar de remedio es cambiar la constante.
    expect(para(remedy: LiveCadenceRemedy.none), LiveCadenceRemedy.none);
    expect(para(remedy: LiveCadenceRemedy.slow), LiveCadenceRemedy.slow);
    expect(para(remedy: LiveCadenceRemedy.slow, decoder: 'hw_copy'),
        LiveCadenceRemedy.none);
    expect(
        liveCadenceFor(
            isLive: true,
            decoder: 'auto',
            interlaced: false,
            fps: 25,
            height: 1088),
        LiveCadenceRemedy.none);
  });

  test('memoria: la marca de cadencia no se confunde con la de entrelazado',
      () {
    final m = InterlacedChannels();
    expect(m.remember('a', tag: InterlacedChannels.cadence), isTrue);
    expect(m.has('a'), isFalse);
    expect(m.has('a', tag: InterlacedChannels.cadence), isTrue);
    expect(m.remember('a'), isTrue);
    expect(m.entries, hasLength(2));
    expect(m.forget('a', tag: InterlacedChannels.cadence), isTrue);
    expect(m.has('a'), isTrue);
    expect(m.remember('', tag: InterlacedChannels.cadence), isFalse);
  });
}
