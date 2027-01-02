import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_start.dart';

/// Un mpv de mentira: el canal entrega a tiempo real salvo en [calla].
class _Motor {
  _Motor({required this.seconds, this.paced = true, this.limit = 60}) {
    gate = LiveStartGate(
      null,
      seconds: seconds,
      paced: paced,
      limit: limit,
      timer: false,
      clock: () => ahora,
      read: (n) async => lee(n),
      write: (n, v) async {
        opciones[n] = v;
        escritos.add('$n=$v');
      },
      log: (e, d) => lineas
          .add([e, for (final x in d.entries) '${x.key}=${x.value}'].join(' ')),
      onLongStop: () => avisos.add(ahora),
    );
  }

  final int seconds, limit;
  final bool paced;
  late final LiveStartGate gate;
  DateTime ahora = DateTime(2027);
  final opciones = <String, String>{};
  final escritos = <String>[];
  final lineas = <String>[];

  /// Cuándo se pidió el aviso de parada larga.
  final avisos = <DateTime>[];

  bool abierto = true, calla = false, empezado = false, parado = false;

  /// El usuario tiene la pausa puesta; mpv ya no lee más (tiene lo que quería).
  bool enPausa = false, ocioso = false;
  double bufer = 0, posicion = 0, fin = 0;

  String lee(String n) => switch (n) {
        'demuxer-cache-duration' => abierto ? '$bufer' : '',
        'time-pos' => abierto ? '$posicion' : '',
        'paused-for-cache' => parado ? 'yes' : 'no',
        'pause' => enPausa ? 'yes' : 'no',
        'demuxer-cache-time' => '$fin',
        'demuxer-cache-idle' => ocioso ? 'yes' : 'no',
        'speed' => '1.000000',
        _ => '',
      };

  double get espera => double.parse(opciones['cache-pause-wait'] ?? '0');

  /// Pasan [s] segundos, a pasos de 250 ms, como lo haría mpv.
  Future<void> pasa(double s) async {
    for (var t = 0.0; t < s; t += 0.25) {
      ahora = ahora.add(const Duration(milliseconds: 250));
      if (!calla) {
        bufer += 0.25;
        fin += 0.25;
      }
      final pausa = opciones['cache-pause'] == 'yes';
      if (!empezado) {
        // Antes del primer fotograma: espera si así se le pidió.
        parado = pausa &&
            opciones['cache-pause-initial'] == 'yes' &&
            bufer < espera;
        empezado = !parado;
      } else if (parado) {
        // mpv sigue al tener lo pedido, o si el demuxer ya no va a leer más.
        if (bufer >= espera || (ocioso && bufer > 0)) parado = false;
      } else if (pausa && bufer <= 0) {
        parado = true;
      }
      if (!parado && !enPausa) {
        final visto = bufer < 0.25 ? bufer : 0.25;
        bufer -= visto;
        posicion += visto;
      }
      await gate.tick();
    }
  }
}

void main() {
  test('el objetivo: 1,3 × la pausa más larga, entre 2 y 10 s y sin pasar del '
      'tope; repetirse los vaciados ya no lo sube', () {
    double r(double p, {int limit = 60}) =>
        LiveStart.refillFor(longestPause: p, limit: limit);
    expect(r(0), 2);
    expect(r(1), 2);
    expect(r(3.5), 5); // 4,55 → al medio segundo de arriba
    expect(r(7), 9.5);
    expect(r(7.7), 10);
    expect(r(20), 10);
    expect(r(20, limit: 6), 6);
  });

  test('el suelo: 2 s; con vaciados encadenados (20 s) sube de 1 en 1 hasta '
      '4 s (y el objetivo nunca es menos que el suelo)', () {
    double f(int n) => LiveStart.floorFor(recent: n);
    expect(f(0), 2);
    expect(f(1), 2);
    expect(f(2), 3);
    expect(f(3), 4);
    expect(f(9), 4);
  });

  test('empezar cuando haya 4 s, sin ráfaga: espera 4 s y arranca', () async {
    final m = _Motor(seconds: 4);
    await m.gate.arm();
    expect(m.opciones, {
      'cache-pause': 'yes',
      'cache-pause-initial': 'yes',
      'cache-pause-wait': '4',
    });
    await m.pasa(3.5);
    expect(m.posicion, 0);
    expect(m.gate.waiting, isTrue);
    await m.pasa(1.5);
    expect(m.posicion, greaterThan(0.5));
    expect(m.gate.waiting, isFalse);
    expect(m.lineas.single, startsWith('precarga n=4 espera_ms=4'));
    expect(m.lineas.single, contains('motivo=listo'));
    expect(m.bufer, closeTo(4, 0.3));
    // Ya en marcha: lo del directo, sin esperar al abrir.
    expect(m.opciones['cache-pause-initial'], 'no');
    expect(m.espera, 2);
  });

  test('con ráfaga no se espera nada', () async {
    final m = _Motor(seconds: 4)..bufer = 12;
    await m.gate.arm();
    await m.pasa(0.5);
    expect(m.posicion, greaterThan(0));
    expect(m.lineas.single, contains('espera_ms=500'),
        reason: 'lo que tarda en verse que la imagen se mueve');
    expect(m.bufer, closeTo(12, 0.3));
  });

  test('un proveedor más lento que el reloj no retrasa el zapeo sin fin: a '
      'los N + 1,5 s se arranca con lo que haya', () async {
    final m = _Motor(seconds: 6);
    await m.gate.arm();
    // Entrega a medio gas: 0,25 s de emisión cada medio segundo.
    for (var i = 0; i < 40 && m.posicion == 0; i++) {
      m.calla = i.isOdd;
      await m.pasa(0.25);
    }
    m.calla = false;
    await m.pasa(1);
    final linea = m.lineas.single;
    expect(linea, contains('motivo=plazo'));
    final ms = int.parse(RegExp(r'espera_ms=(\d+)').firstMatch(linea)!.group(1)!);
    expect(ms, inInclusiveRange(7500, 8500));
    expect(m.espera, 2, reason: 'y vuelve a lo normal');
  });

  test('con 0 s y el búfer de 15 (como antes) no se toca nada', () async {
    final m = _Motor(seconds: 0, paced: false)..bufer = 10;
    await m.gate.arm();
    await m.pasa(5);
    expect(m.escritos, isEmpty);
    expect(m.gate.active, isFalse);
  });

  test('con N s y el búfer de 15: espera al abrir y después, como antes, sin '
      'parar nunca', () async {
    final m = _Motor(seconds: 2, paced: false);
    await m.gate.arm();
    await m.pasa(4);
    expect(m.posicion, greaterThan(1));
    expect(m.opciones['cache-pause'], 'no');
  });

  test('tras un vaciado se rehace de una vez lo que dura la pausa y algo más, '
      'y la siguiente pausa igual ya no lo vacía', () async {
    final m = _Motor(seconds: 0)..bufer = 5;
    await m.gate.arm();
    expect(m.espera, 2);
    await m.pasa(10);
    // Un tirón de 7 s: el colchón de 5 s se vacía.
    m.calla = true;
    await m.pasa(7);
    expect(m.parado, isTrue);
    expect(m.lineas.single,
        'bufer rehacer espera_s=6.5 motivo=pausa pausa_s=5.0 suelo_s=2.0 repetido=0',
        reason: 'de momento, lo que se sabe: llevaba 5 s callado');
    // Vuelve, con lo atrasado de golpe.
    m
      ..calla = false
      ..bufer += 7
      ..fin += 7;
    await m.pasa(0.5);
    expect(m.espera, 9.5, reason: '1,3 × 7 s');
    expect(m.lineas.last, 'bufer rehacer sube espera_s=9.5');
    expect(m.parado, isTrue, reason: 'aún no hay 9,5 s');
    await m.pasa(3);
    expect(m.parado, isFalse);
    expect(m.bufer, closeTo(9.5, 0.5));
    expect(m.lineas.last,
        startsWith('bufer rehacer fin motivo=lleno parado_s=4.3 sin_datos_s=2.0'),
        reason: '2 s sin nada (resto de la pausa) y 2,5 s llegando a 1×');
    // Otro tirón de 7 s: aguanta.
    m.calla = true;
    await m.pasa(7);
    expect(m.parado, isFalse);
    m
      ..calla = false
      ..bufer += 7
      ..fin += 7;
    await m.pasa(20);
    expect(m.lineas.where((l) => l.startsWith('bufer rehacer espera_s')), hasLength(1));
  });

  test('dos vaciados en menos de 2 min: se anota repetido, pero no se pide más '
      '(antes: 10 s fijos)', () async {
    final m = _Motor(seconds: 0)..bufer = 1;
    await m.gate.arm();
    await m.pasa(5);
    for (var i = 0; i < 2; i++) {
      m.calla = true;
      await m.pasa(1.5 + i * 2);
      m.calla = false;
      await m.pasa(30);
    }
    final esperas = m.lineas.where((l) => l.startsWith('bufer rehacer espera_s')).toList();
    expect(esperas, hasLength(2));
    expect(esperas.last, startsWith('bufer rehacer espera_s=2.5 motivo=pausa'));
    expect(esperas.last, endsWith('suelo_s=2.0 repetido=1'));
    expect(m.espera, 5, reason: '1,3 × la pausa de 3,5 s, no el techo');
  });

  test('la parada no se alarga: a los 3,5 s de volver la emisión se sigue con '
      'lo que haya (antes: lo pedido + 1,5 s, hasta 11,5 s)', () async {
    final m = _Motor(seconds: 0)..bufer = 3;
    await m.gate.arm();
    await m.pasa(5);
    m.calla = true;
    await m.pasa(8);
    expect(m.parado, isTrue);
    // Vuelve a cuentagotas: 0,25 s de emisión cada segundo.
    final desde = m.ahora;
    for (var i = 0; i < 200 && m.parado; i++) {
      m.calla = i % 4 != 0;
      await m.pasa(0.25);
    }
    expect(m.parado, isFalse);
    expect(m.ahora.difference(desde).inMilliseconds, lessThanOrEqualTo(5500));
    await m.pasa(0.25);
    expect(m.lineas.where((l) => l.startsWith('bufer rehacer fin')).first,
        startsWith('bufer rehacer fin motivo=plazo parado_s='));
  });

  test('con el suelo en la mano y 1 s sin que llegue nada (otra pausa del '
      'proveedor), se vuelve: no se espera parado a la siguiente ráfaga', () async {
    final m = _Motor(seconds: 0)..bufer = 3;
    await m.gate.arm();
    await m.pasa(5);
    m.calla = true;
    await m.pasa(8); // vacío a los 3 s; 5 s parado sin nada
    expect(m.parado, isTrue);
    // Ráfaga de 2,5 s y vuelve a callar.
    m
      ..bufer += 2.5
      ..fin += 2.5;
    await m.pasa(1);
    expect(m.parado, isTrue, reason: 'aún no lleva 1 s sin entrega');
    await m.pasa(0.75);
    expect(m.parado, isFalse);
    await m.pasa(0.25);
    expect(m.lineas.last,
        startsWith('bufer rehacer fin motivo=sin_entrega parado_s=6.'));
    expect(m.lineas.last, contains('sin_datos_s=5.'));
  });

  test('una parada por vaciado que llega a 3 s pide el aviso (una vez por '
      'parada, también en la primera del canal); una más corta, no', () async {
    final m = _Motor(seconds: 0)..bufer = 1;
    await m.gate.arm();
    await m.pasa(0.5);
    // Primer vaciado, nada más abrir: 6 s sin nada.
    m.calla = true;
    final desde = m.ahora;
    await m.pasa(3.5);
    expect(m.avisos, isEmpty, reason: 'aún no lleva 3 s parado');
    await m.pasa(1);
    expect(m.avisos, hasLength(1));
    expect(m.avisos.single.difference(desde).inMilliseconds,
        inInclusiveRange(3750, 4500), reason: '1 s de colchón + 3 s parado');
    await m.pasa(3);
    expect(m.avisos, hasLength(1), reason: 'una vez por parada');
    m.calla = false;
    await m.pasa(30);
    // Otro, corto: 2 s parado.
    final antes = m.bufer;
    m.calla = true;
    await m.pasa(antes + 1.5);
    m
      ..calla = false
      ..bufer += 12
      ..fin += 12;
    await m.pasa(10);
    expect(m.lineas.where((l) => l.startsWith('bufer rehacer espera_s')),
        hasLength(2));
    expect(m.avisos, hasLength(1), reason: 'la corta no avisa');
  });

  test('vaciados encadenados (en 20 s): el suelo sube a 3 y a 4 s y el '
      'objetivo con él, aunque no haya pausas apuntadas', () async {
    final m = _Motor(seconds: 0)..bufer = 0.5;
    await m.gate.arm();
    await m.pasa(1);
    // Entrega a 0,5×: 0,25 s de emisión cada medio segundo. Sin pausas ≥1 s.
    for (var i = 0; i < 160; i++) {
      m.calla = i.isOdd;
      await m.pasa(0.25);
    }
    final suelos = [
      for (final l in m.lineas.where((l) => l.startsWith('bufer rehacer espera_s')))
        '${RegExp(r'espera_s=([\d.]+)').firstMatch(l)![1]}/'
            '${RegExp(r'suelo_s=([\d.]+)').firstMatch(l)![1]}'
    ];
    expect(suelos.take(3), ['2.0/2.0', '3.0/3.0', '4.0/4.0'], reason: '$suelos');
    expect(suelos.skip(3).every((s) => s == '4.0/4.0'), isTrue, reason: '$suelos');
  });

  test('el usuario pausa en mitad de una parada: se anota motivo=usuario, y al '
      'quitar la pausa sigue la MISMA parada (no cuenta como otro vaciado ni '
      'sube el suelo)', () async {
    final m = _Motor(seconds: 0)..bufer = 2;
    await m.gate.arm();
    await m.pasa(1);
    m.calla = true;
    await m.pasa(4); // vacío a los 2 s; 2 s parado
    expect(m.parado, isTrue);
    m.enPausa = true;
    await m.pasa(2);
    expect(m.lineas.last, startsWith('bufer rehacer fin motivo=usuario parado_s=2.'));
    m.enPausa = false;
    await m.pasa(1);
    expect(m.lineas.last, startsWith('bufer rehacer sigue espera_s='));
    expect(m.lineas.last, endsWith('suelo_s=2.0'));
    expect(m.lineas.where((l) => l.startsWith('bufer rehacer espera_s')),
        hasLength(1), reason: 'un solo vaciado');
    // Vuelve la emisión con lo atrasado.
    m
      ..calla = false
      ..bufer += 10
      ..fin += 10;
    await m.pasa(1);
    expect(m.parado, isFalse);
    expect(m.lineas.last, startsWith('bufer rehacer fin motivo=lleno'));
  });

  test('mpv sigue solo porque el demuxer ya no va a leer más (idle): la parada '
      'se cierra como llena, sin esperar al plazo', () async {
    final m = _Motor(seconds: 0)..bufer = 2;
    await m.gate.arm();
    await m.pasa(1);
    m.calla = true;
    await m.pasa(4);
    expect(m.parado, isTrue);
    m
      ..bufer += 1
      ..fin += 1
      ..ocioso = true;
    await m.pasa(0.5);
    expect(m.parado, isFalse);
    expect(m.lineas.last, startsWith('bufer rehacer fin motivo=lleno parado_s=2.'));
  });

  test('otro canal: las pausas del anterior no cuentan', () async {
    final m = _Motor(seconds: 0)..bufer = 20;
    await m.gate.arm();
    await m.pasa(3);
    m.calla = true;
    await m.pasa(7);
    m.calla = false;
    await m.pasa(2);
    expect(m.espera, 9.5);
    await m.gate.arm();
    expect(m.espera, 2);
  });
}
