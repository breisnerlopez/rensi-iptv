// Vigilantes de arranque y de directo, con el reloj real (≈ 45 s en total).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/player/player_bench.dart';
import 'estados.dart';

const _s = Duration(seconds: 1);

void main() {
  setUpAll(PlayerBench.prepara);

  testReproductor('apertura colgada: reintento solo a los 8 s, aviso a los 12',
      (b) async {
    b.motor.aperturaColgada = Completer<void>();
    await b.abre(pelicula());
    expect(find.textContaining('Preparando…'), findsOneWidget);
    await b.esperaReal(const Duration(milliseconds: 8100));
    await b.avanza(_s);
    expect(b.motor.ordenes, ['open pelicula.mkv @0s', 'open pelicula.mkv @0s']);
    expect(b.capas(), isEmpty);

    // El reintento también se cuelga: el contador empieza de nuevo.
    await b.esperaReal(const Duration(milliseconds: 12100));
    await b.avanza(_s);
    expect(b.capas(), ['tarda']);
    expect(find.textContaining('(fase: open)'), findsOneWidget);
    expect(b.foco(), 'Reintentar', reason: 'aquí sí hay autofocus');
    await b.pulsa(Tecla.ok);
    // La apertura anterior sigue en vuelo: el reintento manual no abre otra.
    expect(b.motor.ordenes, hasLength(2));
  }, timeout: const Timeout(Duration(seconds: 90)));

  testReproductor('directo: 20 s sin avanzar la posición y sin error: reabre',
      (b) async {
    await directoReproduciendo(b);
    b.motor.emitePosicion(_s * 30);
    await b.avanza(_s * 5); // el vigilante anota el avance
    b.motor.emitePosicion(Duration.zero); // corte: vuelve a 0 y ahí se queda
    await b.avanza(_s * 5);
    expect(b.motor.ordenes, isEmpty);
    await b.esperaReal(const Duration(milliseconds: 20200));
    await b.avanza(_s * 5);
    expect(b.motor.ordenes.first, 'open canal1.ts');
  }, timeout: const Timeout(Duration(seconds: 90)));
}
