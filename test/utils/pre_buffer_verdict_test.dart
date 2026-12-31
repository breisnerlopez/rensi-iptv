import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/pre_buffer_verdict.dart';

void main() {
  late PreBufferJudge j;
  setUp(() => j = PreBufferJudge());

  PreBufferOutcome tick(double secs,
          {double? buf,
          double? speed,
          bool real = false,
          bool ready = false,
          bool stalled = false,
          bool minShown = true,
          double? required}) =>
      j.tick(
        elapsed: Duration(milliseconds: (secs * 1000).round()),
        bufferedSecs: buf,
        speedBps: speed,
        realPlayback: real,
        ready: ready,
        stalled: stalled,
        minShown: minShown,
        requiredBps: required,
      );

  test('servidor que tarda 11 s en abrir: nunca "conexión lenta"', () {
    for (var t = 0.5; t < 11; t += 0.5) {
      expect(tick(t), PreBufferOutcome.wait, reason: '$t s');
    }
    // Recién abierto y aún vacío: el reloj de "lento" empieza AHORA.
    expect(tick(11, buf: 0, speed: 100000), PreBufferOutcome.wait);
    expect(tick(11.5, buf: 0, speed: 100000), PreBufferOutcome.wait);
    expect(tick(12, buf: 8, speed: 900000, ready: true),
        PreBufferOutcome.proceed);
  });

  test('nunca abre → sin respuesta, no "lenta"', () {
    expect(tick(24.5), PreBufferOutcome.wait);
    expect(tick(25), PreBufferOutcome.noResponse);
  });

  test('conexión de verdad lenta: 8 s midiendo por debajo de lo necesario', () {
    var out = PreBufferOutcome.wait;
    var t = 1.0;
    for (; out == PreBufferOutcome.wait && t < 30; t += 0.5) {
      out = tick(t, buf: 0, speed: 20000, required: 35000);
    }
    expect(out, PreBufferOutcome.slowConnection);
    expect(t, inInclusiveRange(9, 11));
  });

  test('entra dato de sobra pero no arranca: no es la conexión', () {
    expect(tick(1, buf: 0, speed: 2e6), PreBufferOutcome.wait);
    expect(tick(9, buf: 0, speed: 2e6), PreBufferOutcome.proceed);
  });

  test('el bitrate del título fija el umbral', () {
    // 1 MB/s sobra en general, pero no para un título de 3 MB/s.
    tick(1, buf: 0, speed: 1e6, required: 3e6);
    tick(9, buf: 0, speed: 1e6, required: 3e6);
    expect(tick(9.5, buf: 0, speed: 1e6, required: 3e6),
        PreBufferOutcome.slowConnection);
  });

  test('con colchón parcial arranca al tope', () {
    expect(tick(7.5, buf: 2, speed: 20000), PreBufferOutcome.wait);
    expect(tick(8, buf: 2, speed: 20000), PreBufferOutcome.proceed);
  });

  test('ya reproduce: baja el overlay, respetando el mínimo visible', () {
    expect(tick(1, real: true, minShown: false), PreBufferOutcome.wait);
    expect(tick(1.5, real: true), PreBufferOutcome.proceed);
  });

  test('sin datos (stalled) cede al reproductor', () {
    expect(tick(6, buf: 0, speed: 0, stalled: true), PreBufferOutcome.proceed);
  });

  test('averageBytesPerSecond', () {
    expect(averageBytesPerSecond(1000, 10), 100);
    expect(averageBytesPerSecond(null, 10), isNull);
    expect(averageBytesPerSecond(1000, 0), isNull);
  });
}
