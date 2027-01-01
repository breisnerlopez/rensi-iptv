import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';

void main() {
  test('el aviso «Reintentando…» se enciende con `espera` y se apaga al '
      'volver los datos o al abrirse otro canal, pase o no por el relevo', () {
    expect(relayWaits('espera', false), isTrue);
    for (final e in ['abre', 'corte', 'silencio', 'pausa', 'umbral']) {
      expect(relayWaits(e, true), isTrue, reason: e);
      expect(relayWaits(e, false), isFalse, reason: e);
    }
    // Que el flujo se acabe no lo apaga: sigue reintentando el reproductor.
    expect(relayWaits('fin', true), isTrue);
    for (final e in ['empalme', 'discontinuidad', 'vuelve', 'activo']) {
      expect(relayWaits(e, true), isFalse, reason: e);
    }
    // Un canal que no pasa por el relevo (una lista HLS).
    expect(relayWaits('directo', true), isFalse);
  });

  test('el umbral de silencio por preferencia es solo de las compilaciones de '
      'pruebas: en las demás vale el de fábrica', () {
    expect(kRensiQa, isFalse, reason: 'los tests no son compilación de pruebas');
    expect(LiveRelay.silence.inMilliseconds, LiveRelay.silenceDefault);
    expect(LiveRelay.silenceDefault, 5000);
  });
}
