// La parada larga por vaciado (`LiveStartGate.onLongStop`) da el canal por
// visto. Qué cambia con eso y qué no:
//  - un canal que NUNCA dio imagen no queda marcado: sigue fallando a los
//    5 intentos y devolviendo al anterior a los 10 s;
//  - un canal que dio 1–2 s de imagen y se muere ya no se rinde a los 5
//    intentos ni rebota al anterior: «Reintentando…», las 12 esperas y la
//    espera larga, como cualquier canal que se estaba viendo;
//  - zapear en mitad de una parada no marca el canal al que se va.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);
const _cartel = 'Se perdió la conexión. Reintentando…';

/// Lo que lee de mpv la puerta del directo.
void _mpv(PlayerBench b,
    {required double posicion, required double bufer, bool parado = false}) {
  b.motor.propiedades.addAll({
    'time-pos': '$posicion',
    'demuxer-cache-duration': '$bufer',
    'demuxer-cache-time': '${posicion + bufer}',
    'paused-for-cache': parado ? 'yes' : 'no',
    'pause': 'no',
    'demuxer-cache-idle': 'no',
  });
}

/// La imagen avanza [segundos] desde [desde] s, con [bufer] s guardados.
Future<void> _seVe(PlayerBench b, double segundos,
    {double desde = 0, double bufer = 1.5}) async {
  for (var t = 0.25; t <= segundos; t += 0.25) {
    _mpv(b, posicion: desde + t, bufer: bufer);
    b.motor.emitePosicion(
        Duration(milliseconds: ((desde + t) * 1000).round()));
    await b.avanza(const Duration(milliseconds: 250));
  }
}

/// Pasan [ms] de reloj DE VERDAD (la puerta cuenta la parada con él) y los
/// mismos del de la prueba (sus miradas van con temporizador).
Future<void> _parado(PlayerBench b, int ms) async {
  for (var t = 0; t < ms; t += 250) {
    await b.esperaReal(const Duration(milliseconds: 250));
    await b.avanza(const Duration(milliseconds: 250));
  }
}

/// El canal en marcha se rechaza hasta agotar los 5 reintentos.
Future<void> _falla(PlayerBench b) async {
  b.motor.cargaSolo = false;
  for (final e in [1, 2, 4, 8, 16, 0]) {
    b.motor.emiteError('Failed to open http://panel.invalid/x.ts.');
    await b.avanza(_s * e + const Duration(milliseconds: 100));
  }
  await b.asienta();
}

void main() {
  setUpAll(PlayerBench.prepara);

  testReproductor('un canal que NUNCA dio imagen no queda como visto por estar '
      'parado: sin cartel, falla a los 5 intentos y devuelve al anterior a '
      'los 10 s', (b) async {
    await directoReproduciendo(b);
    final primero = PlayerState.currentContent!.id;
    await b.pulsa(Tecla.arriba);
    // Abierto y parado a la espera de datos desde el principio: 5 s.
    _mpv(b, posicion: 0, bufer: 0, parado: true);
    await _parado(b, 5000);
    expect(PlayerState.currentContent!.id, isNot(primero));
    expect(find.textContaining('Se perdió'), findsNothing,
        reason: 'no se estaba viendo: no «perdió» nada');
    await _falla(b);
    expect(b.capas(), contains('error'), reason: 'se rinde a los 5 intentos');
    await b.avanza(_s * 11);
    expect(PlayerState.currentContent!.id, primero,
        reason: 'no se vio: vuelve al anterior');
  });

  testReproductor('un canal que da 1,5 s de imagen y se muere: «Reintentando…» '
      'a los 3 s de parada, un solo cartel, y ya no se rinde a los 5 intentos '
      'ni rebota al anterior: las 12 esperas y la espera larga', (b) async {
    await directoReproduciendo(b);
    final primero = PlayerState.currentContent!.id;
    await b.pulsa(Tecla.arriba);
    await b.avanza(_s);
    final segundo = PlayerState.currentContent!.id;
    expect(segundo, isNot(primero));
    await _seVe(b, 1.5);
    // Se muere: vacío y parado a rehacer.
    _mpv(b, posicion: 1.5, bufer: 0, parado: true);
    await _parado(b, 2000);
    expect(find.textContaining('Se perdió'), findsNothing,
        reason: 'aún no lleva 3 s parado');
    await _parado(b, 2000);
    expect(find.text(_cartel), findsOneWidget,
        reason: 'parada larga: se dice, también recién abierto');
    // El proveedor ya no lo sirve: el flujo se acaba una y otra vez.
    b.motor.cargaSolo = false;
    final cuando = <int>[];
    for (var t = 0; t < 320; t++) {
      final antes = b.motor.ordenes.where((o) => o.startsWith('open')).length;
      if (!b.motor.state.completed) b.motor.emiteCompletado(true);
      await b.avanza(_s);
      if (b.motor.ordenes.where((o) => o.startsWith('open')).length > antes) {
        cuando.add(t);
      }
      expect(PlayerState.currentContent!.id, segundo,
          reason: 'a los $t s: no rebota al anterior');
    }
    expect(b.capas(), isNot(contains('error')),
        reason: 'se estaba viendo: no es «no abre»');
    expect(cuando.length, greaterThanOrEqualTo(12),
        reason: 'las 12 esperas, no 5 intentos: $cuando');
    expect(find.textContaining('Se perdió'), findsOneWidget,
        reason: 'un solo cartel');
    expect(b.foco(), 'Intentar de nuevo', reason: 'y queda en la espera');
  });

  testReproductor('zapear en mitad de una parada: el canal al que se va no '
      'hereda la marca (nunca dio imagen: falla y devuelve al anterior)',
      (b) async {
    await directoReproduciendo(b);
    final primero = PlayerState.currentContent!.id;
    await _seVe(b, 20, bufer: 6);
    // El primero se vacía; a los 2,75 s de parada, justo antes de que la
    // puerta la dé por larga, se zapea.
    _mpv(b, posicion: 20, bufer: 0, parado: true);
    await _parado(b, 2750);
    await b.pulsa(Tecla.arriba);
    // El nuevo no llega a dar imagen: mpv sigue parado y sin posición nueva.
    await _parado(b, 5000);
    final segundo = PlayerState.currentContent!.id;
    expect(segundo, isNot(primero));
    expect(find.textContaining('Se perdió'), findsNothing,
        reason: 'la parada era del canal anterior');
    await _falla(b);
    expect(b.capas(), contains('error'));
    await b.avanza(_s * 11);
    expect(PlayerState.currentContent!.id, primero,
        reason: 'el nuevo no quedó como visto: vuelve al anterior');
  });
}
