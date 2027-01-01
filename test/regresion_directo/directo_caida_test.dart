import 'package:flutter_test/flutter_test.dart';

import '../support/escenario_directo.dart';

// Cuántas peticiones le llegan al proveedor mientras el canal está caído.
//
// PENDIENTE DE DECISIÓN DEL DUEÑO: un tope común de peticiones por minuto en
// caída, sea cual sea la causa. Hoy solo lo tiene el vigilante de silencio
// (6/min); con el proveedor contestando una página o un error, el primer
// minuto se lleva unas 10 (los 3 intentos del relevo y las reaperturas con
// espera creciente) y el segundo unas 6. Este escenario lo MIDE, por causa:
// cuando se decida el tope, basta poner el número en [tope].
//
// Necesita minutos de reloj (el «primer minuto» no se comprime): solo en modo
// largo, con 15 min o más (una vuelta entera son unos 10).
//
//   tool/regresion_directo.sh --largo 15 caida
void main() {
  /// El tope a exigir, por minuto. Hoy, lo medido con holgura; al decidirse,
  /// el que diga el dueño (la propuesta: el mismo 6/min del vigilante).
  const tope = 12;

  escenario(
      'caida',
      'peticiones al proveedor con el canal caído, por causa (página, 503, '
          '404, proveedor mudo): las del primer minuto, las del segundo y el '
          'máximo en un minuto cualquiera, con una conexión cada vez',
      (t, r) async {
    final p = ProveedorSimulado(rafaga: 10);
    final d = CanalSimulado(t, p);
    await d.empieza();
    final causas = <String, void Function(bool)>{
      'pagina': (si) => p.pagina = si,
      '503': (si) => p.estado = si ? 503 : null,
      '404': (si) => p.estado = si ? 404 : null,
      'mudo': (si) => p.mudo = si,
    };
    final reloj = Stopwatch()..start();
    var vueltas = 0;
    do {
      for (final MapEntry(key: causa, value: pon) in causas.entries) {
        await d.mira(20);
        final t0 = p.segundos;
        pon(true);
        if (causa != 'mudo') p.corta();
        await d.mira(60);
        final primero = p.llegadasDesde(t0);
        final caido = await d.mira(60);
        final segundo = p.llegadasDesde(t0) - primero;
        r['${causa}_min1'] = primero;
        r['${causa}_min2'] = segundo;
        expect(caido.paradaSinAviso, lessThanOrEqualTo(sinDecirlo),
            reason: '$causa: parada, pero diciéndolo');
        expect(d.reintentando(), isTrue, reason: '$causa: lo dice');
        expect(d.error(), isFalse, reason: '$causa: no es un rechazo');
        expect(segundo, greaterThanOrEqualTo(1),
            reason: '$causa: sigue reintentando');
        expect(p.maxALaVez, 1, reason: '$causa: nunca dos a la vez');
        expect(primero, lessThanOrEqualTo(tope),
            reason: '$causa: peticiones en el primer minuto de caída');
        expect(segundo, lessThanOrEqualTo(tope),
            reason: '$causa: peticiones en el segundo minuto');
        pon(false);
        await d.mira(75,
            listo: () => !d.reintentando() && d.posicion.inSeconds >= 3);
        expect(d.reintentando(), isFalse, reason: '$causa: vuelve sola');
        d.seVe(await d.mira(3));
        expect(d.error(), isFalse);
      }
      vueltas++;
    } while (reloj.elapsed.inMinutes < minutosLargo - 14);
    r.addAll({...d.cuenta(), 'vueltas': vueltas, 'tope_exigido': tope});
    expect(p.maxPorMinuto, lessThanOrEqualTo(tope),
        reason: 'máximo de peticiones en un minuto cualquiera');
    d.siempreASuRitmo();
    await d.termina();
  }, soloLargoDesde: 15);
}
