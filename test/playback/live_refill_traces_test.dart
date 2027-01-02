import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_start.dart';

// La parada para rehacer colchón, medida con trazas de entrega sintéticas:
// cuántas veces y cuántos segundos se queda la imagen parada con cada forma
// de entregar de un proveedor. «Antes» es lo que daba la política anterior
// (objetivo 1,3 × pausa, 10 s si se repetía, plazo objetivo + 1,5 s) con ESTAS
// MISMAS trazas y este mismo motor: medido pasando este archivo contra
// `lib/playback/live_start.dart` de 79efe23b, y apuntado en [_antes].
//
// Lo que ninguna política cambia: a 1,00× y con una conexión, segundos parados
// = segundos de reloj − segundos de emisión entregados (+ lo que quede
// guardado). Lo que sí: no añadir espera propia y no hacer paradas de 18–21 s.

/// Un tramo de entrega: durante [s] segundos llega emisión a [ritmo] (1 = a
/// tiempo real, 0 = calla), y al empezar llegan [golpe] segundos de una vez.
class _Tramo {
  const _Tramo(this.s, {this.ritmo = 1, this.golpe = 0});
  final double s, ritmo, golpe;
}

class _Medida {
  int paradas = 0;
  double parado = 0, larga = 0, final_ = 0, reloj = 0, visto = 0;

  /// Lo menos que pasó entre el principio de dos paradas seguidas.
  double juntas = double.infinity;
  final lineas = <String>[];

  @override
  String toString() => 'paradas=$paradas parado=${parado.toStringAsFixed(1)} s '
      'larga=${larga.toStringAsFixed(1)} s '
      'juntas=${juntas.isFinite ? juntas.toStringAsFixed(1) : '-'} s '
      'visto=${visto.toStringAsFixed(1)}/${reloj.toStringAsFixed(0)} s '
      'colchon_final=${final_.toStringAsFixed(1)} s';
}

/// Un mpv de mentira a pasos de 250 ms: se para al vaciarse (`cache-pause`) y
/// sigue al tener `cache-pause-wait`.
Future<_Medida> _pasa(List<_Tramo> traza, {double inicial = 15}) async {
  final m = _Medida();
  var ahora = DateTime(2027);
  final opciones = <String, String>{};
  var bufer = inicial, posicion = 0.0, fin = inicial, parado = false;
  final gate = LiveStartGate(
    null,
    seconds: 0,
    paced: true,
    limit: 60,
    timer: false,
    clock: () => ahora,
    read: (n) async => switch (n) {
      'demuxer-cache-duration' => '$bufer',
      'time-pos' => '$posicion',
      'paused-for-cache' => parado ? 'yes' : 'no',
      'pause' => 'no',
      'demuxer-cache-time' => '$fin',
      'demuxer-cache-idle' => 'no',
      _ => '',
    },
    write: (n, v) async => opciones[n] = v,
    log: (e, d) => m.lineas
        .add([e, for (final x in d.entries) '${x.key}=${x.value}'].join(' ')),
  );
  await gate.arm();
  double? desde, anterior;
  for (final tramo in traza) {
    bufer += tramo.golpe;
    fin += tramo.golpe;
    for (var t = 0.0; t < tramo.s; t += 0.25) {
      ahora = ahora.add(const Duration(milliseconds: 250));
      m.reloj += 0.25;
      bufer += 0.25 * tramo.ritmo;
      fin += 0.25 * tramo.ritmo;
      final espera = double.parse(opciones['cache-pause-wait'] ?? '0');
      if (parado) {
        if (bufer > 0 && bufer >= espera) parado = false;
      } else if (bufer < 0.249) {
        // No hay ni para el paso siguiente: vacío.
        parado = true;
      }
      if (parado) {
        if (desde == null) {
          m.paradas++;
          if (anterior != null && m.reloj - anterior < m.juntas) {
            m.juntas = m.reloj - anterior;
          }
          anterior = desde = m.reloj;
        }
        m.parado += 0.25;
        if (m.reloj - desde + 0.25 > m.larga) m.larga = m.reloj - desde + 0.25;
      } else {
        desde = null;
        final visto = bufer < 0.25 ? bufer : 0.25;
        bufer -= visto;
        posicion += visto;
        m.visto += visto;
      }
      await gate.tick();
    }
  }
  m.final_ = bufer;
  expect(opciones['speed'], isNull, reason: 'el ritmo no se toca: 1,00×');
  return m;
}

// ------------------------------------------------------------- trazas ---

/// Como lo medido en TV (canal a tirones, tramo malo): colchón de 15 s, y el
/// proveedor pasa a dar 2,3 s de emisión de golpe tras cada 8,5 s callado
/// (≈0,27×) durante algo más de un minuto; después se recupera a 1×.
final _famelico = [
  const _Tramo(20),
  for (var i = 0; i < 8; i++)
    _Tramo(8.5, ritmo: 0, golpe: i == 0 ? 0 : 2.3),
  const _Tramo(40, golpe: 2.3),
];

/// A ráfagas, sano: calla 8 o 9 s y manda de golpe lo atrasado, sin goteo
/// entre medias. Ráfaga inicial corta (5 s): el primer silencio lo vacía.
final _rafagas = [
  const _Tramo(10),
  for (var i = 0; i < 20; i++)
    _Tramo(i.isEven ? 8 : 9,
        ritmo: 0, golpe: i == 0 ? 0 : (i.isEven ? 9 : 8)),
  const _Tramo(10, golpe: 9),
];

/// A tirones con goteo (el de la prueba con motor de verdad): de cada 10 s
/// calla 7, manda de golpe lo atrasado y sigue a 1× los otros 3.
final _tirones = [
  const _Tramo(10),
  for (var i = 0; i < 18; i++) ...[
    const _Tramo(7, ritmo: 0),
    const _Tramo(3, golpe: 7),
  ],
];

/// Entrega continua a tiempo real.
final _continuo = [const _Tramo(180)];

/// Un corte de verdad: 7 s sin nada (el relevo repone la conexión) y la
/// conexión nueva trae de golpe lo que faltaba; después, a 1×.
final _corte = [
  const _Tramo(20),
  const _Tramo(7, ritmo: 0),
  const _Tramo(60, golpe: 7),
];

/// Un corte tras el que el proveedor NO trae lo atrasado: vuelve a 1× pelado.
final _corteSeco = [
  const _Tramo(20),
  const _Tramo(7, ritmo: 0),
  const _Tramo(60),
];

/// El proveedor se cae: tras 20 s no llega nada más (60 s).
final _caido = [const _Tramo(20), const _Tramo(60, ritmo: 0)];

/// Más lento que el reloj, sin pausas: 0,8× sostenido.
final _lento = [const _Tramo(180, ritmo: 0.8)];

/// A cuentagotas (como el escenario `goteo` de la batería): 0,25× de media,
/// 2,75 s entregando y 8,5 s callado, con 3 s de ráfaga inicial.
final _goteo = [
  for (var i = 0; i < 16; i++) ...[
    const _Tramo(2.75),
    const _Tramo(8.5, ritmo: 0),
  ],
];

/// Lo que daba la política anterior (79efe23b) con estas trazas:
/// (paradas, segundos parados, parada más larga).
const _antes = <String, (int, double, double)>{
  'famelico': (3, 42.5, 17.8),
  'rafagas': (1, 12.0, 12.0),
  'tirones': (1, 4.3, 4.3),
  'continuo': (0, 0, 0),
  'corte': (1, 5.3, 5.3),
  'corte_seco': (1, 12.3, 12.3),
  'caido': (1, 45.0, 45.0),
  'lento': (3, 27.0, 12.3),
  'goteo': (8, 135.8, 17.5),
};

void main() {
  final medidas = <String, _Medida>{};
  Future<_Medida> mide(String nombre, List<_Tramo> traza,
      {double inicial = 15}) async {
    final m = medidas[nombre] = await _pasa(traza, inicial: inicial);
    final a = _antes[nombre]!;
    debugPrint('TRAZA $nombre antes: paradas=${a.$1} parado=${a.$2} s '
        'larga=${a.$3} s | ahora: $m');
    return m;
  }

  test('proveedor famélico (lo medido en TV): ya no hay paradas de 18–21 s; '
      'cada una dura la pausa del proveedor y poco más', () async {
    final m = await mide('famelico', _famelico);
    for (final l in m.lineas) {
      debugPrint('  $l');
    }
    expect(m.larga, lessThanOrEqualTo(8.5 + 3.5 + 0.5),
        reason: 'la pausa del proveedor y, como mucho, el plazo');
    expect(m.parado, lessThan(_antes['famelico']!.$2));
    expect(m.paradas, lessThanOrEqualTo(7),
        reason: 'como mucho una parada por pausa del proveedor (7 pausas)');
    expect(m.juntas, greaterThanOrEqualTo(8),
        reason: 'nunca más seguidas que las pausas del proveedor (8,5 s)');
    expect(m.lineas.where((l) => l.contains('repetido=1')), isNotEmpty);
    expect(m.lineas.where((l) => l.contains('espera_s=10.0 motivo=repetido')),
        isEmpty);
  });

  test('a ráfagas sanas sin goteo: no se espera parado a la ráfaga siguiente',
      () async {
    final m = await mide('rafagas', _rafagas, inicial: 5);
    expect(m.larga, lessThanOrEqualTo(6));
    expect(m.parado, lessThan(_antes['rafagas']!.$2));
    expect(m.paradas, lessThanOrEqualTo(4));
  });

  test('a tirones con goteo: como antes, se rehace de una vez y aguanta',
      () async {
    final m = await mide('tirones', _tirones, inicial: 5);
    expect(m.paradas, 1);
    expect(m.parado, lessThanOrEqualTo(_antes['tirones']!.$2));
    expect(m.final_, greaterThan(7));
  });

  test('entrega continua: ni una parada, ni una línea', () async {
    final m = await mide('continuo', _continuo);
    expect(m.paradas, 0);
    expect(m.lineas, isEmpty);
  });

  test('corte real con reconexión: igual que antes (la conexión nueva trae lo '
      'atrasado y el objetivo se alcanza solo)', () async {
    final m = await mide('corte', _corte, inicial: 4);
    expect(m.paradas, 1);
    expect(m.parado, lessThanOrEqualTo(_antes['corte']!.$2));
    expect(m.final_, greaterThanOrEqualTo(7));
    expect(m.lineas.last, contains('fin motivo=lleno'));
  });

  test('corte tras el que no llega lo atrasado: la parada se acorta al plazo',
      () async {
    final m = await mide('corte_seco', _corteSeco, inicial: 4);
    expect(m.paradas, 1);
    expect(m.larga, lessThanOrEqualTo(3 + 0.5 + 3.5 + 0.5));
    expect(m.parado, lessThan(_antes['corte_seco']!.$2));
    expect(m.lineas.last, contains('fin motivo=plazo'));
  });

  test('proveedor caído: nada que decidir aquí; manda el relevo, como antes',
      () async {
    final m = await mide('caido', _caido);
    expect(m.paradas, 1);
    expect(m.parado, _antes['caido']!.$2);
    expect(m.lineas.where((l) => l.contains(' fin ')), isEmpty);
  });

  test('a cuentagotas (0,25× con pausas de 8,5 s): la imagen parada es del '
      'proveedor (75 %), pero ninguna parada pasa de su pausa y poco más', () async {
    final m = await mide('goteo', _goteo, inicial: 3);
    debugPrint('  primera: ${m.lineas.firstWhere((l) => l.contains(' fin '))}');
    expect(m.larga, lessThanOrEqualTo(8.5 + 3.5 + 0.5));
    expect(m.parado, lessThanOrEqualTo(_antes['goteo']!.$2));
    expect(m.juntas, greaterThanOrEqualTo(8));
  });

  test('más lento que el reloj (0,8×): paradas cortas y espaciadas, no más '
      'tiempo parado que antes', () async {
    final m = await mide('lento', _lento);
    expect(m.parado, lessThanOrEqualTo(_antes['lento']!.$2));
    expect(m.larga, lessThanOrEqualTo(3.5));
    expect(m.juntas, greaterThanOrEqualTo(10));
  });
}
