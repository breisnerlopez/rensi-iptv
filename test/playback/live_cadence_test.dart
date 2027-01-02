import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/interlaced_copy.dart';
import 'package:rensi_iptv/playback/live_cadence.dart';

void main() {
  test('el remedio de fábrica, en una constante', () {
    expect(liveCadenceDefault, LiveCadenceRemedy.retime);
    expect(liveCadenceRemedy, liveCadenceDefault);
    expect(LiveCadenceRemedy.retime.label, 'retemporiza');
    expect(liveCadencePathDefault, LiveCadencePath.direct);
    expect(liveCadencePath, liveCadencePathDefault);
    expect(liveCadenceByCopy, isFalse);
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
    expect(para(), liveCadenceDefault);
    expect(para(remedy: LiveCadenceRemedy.copy), LiveCadenceRemedy.copy);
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

  test('re-temporizar exige la cadencia con la que trabaja el reproductor', () {
    expect(liveRetimeAgrees(29.97, 29.97003), isTrue);
    expect(liveRetimeAgrees(30, 30), isTrue);
    expect(liveRetimeAgrees(29.97, 30), isFalse);
    expect(liveRetimeAgrees(29.97, 25), isFalse);
    expect(liveRetimeAgrees(29.97, null), isFalse);
  });

  test('vigilante: desfase de más de 80 ms durante 2 s, o descartes', () {
    final w = LiveRetimeWatch();
    expect([0.0, 0.05, -0.08, null].map(w.add), everyElement(isFalse));
    expect([0.2, 0.2].map(w.add).toList(), [false, false]);
    expect(w.add(0.01), isFalse, reason: 'se recuperó: vuelve a contar');
    expect([-0.2, -0.2, -0.2].map(w.add).toList(), [false, false, true]);
    expect([0.3, 0.3].map(w.add).toList(), [false, false],
        reason: 'tras avisar empieza de nuevo');
    expect([null, 0, 0, 1, 1, 3].map(w.dropped).toList(),
        [false, false, false, true, false, true]);
  });

  test('app de pruebas: nombres del remedio', () {
    expect(liveCadenceParse('nada'), LiveCadenceRemedy.none);
    expect(liveCadenceParse(' copia '), LiveCadenceRemedy.copy);
    expect(liveCadenceParse(''), isNull);
  });

  test('tope de anclas: seis por minuto', () {
    final b = LiveRetimeBudget();
    expect([for (var s = 0; s < 6; s++) b.allow(s * 3)], everyElement(isTrue));
    expect(b.allow(20), isFalse);
    expect(b.allow(59), isFalse);
    expect(b.allow(60), isTrue, reason: 'la primera ya tiene un minuto');
    b.reset();
    expect(b.allow(61), isTrue);
  });

  test('toda negativa tiene su motivo', () {
    String? por(
            {bool here = true,
            bool isLive = true,
            String decoder = 'auto',
            bool interlaced = false,
            double? fps = 29.97,
            int height = 1088,
            double? container = 29.97003}) =>
        liveRetimeWhyNot(
            here: here,
            isLive: isLive,
            decoder: decoder,
            interlaced: interlaced,
            fps: fps,
            height: height,
            container: container);
    expect(por(), isNull, reason: 'el caso de la TV: alto 1088, 29,97');
    expect(por(height: 1080), isNull);
    expect(por(isLive: false), 'no_directo');
    expect(por(here: false), 'plano');
    expect(por(decoder: 'hw_copy'), 'decodificador');
    expect(por(interlaced: true), 'entrelazado');
    expect(por(fps: null), 'sin_cadencia');
    expect(por(height: 2160), 'alto');
    expect(por(height: 0), 'alto');
    expect(por(fps: 25, container: 25), 'cadencia');
    expect(por(container: null), 'sin_fps_contenedor');
    expect(por(container: 30), 'fps_contenedor');
  });
}
