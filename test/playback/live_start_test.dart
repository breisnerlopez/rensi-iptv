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
    );
  }

  final int seconds, limit;
  final bool paced;
  late final LiveStartGate gate;
  DateTime ahora = DateTime(2027);
  final opciones = <String, String>{};
  final escritos = <String>[];
  final lineas = <String>[];

  bool abierto = true, calla = false, empezado = false, parado = false;
  bool usuario = false, saltando = false;

  /// Como algunos canales: hasta el primer fotograma mpv no da la posición.
  bool sinPosicion = false;
  double bufer = 0, posicion = 0, fin = 0;

  String lee(String n) => switch (n) {
        'demuxer-cache-duration' => abierto ? '$bufer' : '',
        'time-pos' => abierto && (empezado || !sinPosicion) ? '$posicion' : '',
        'paused-for-cache' => parado ? 'yes' : 'no',
        'pause' => usuario ? 'yes' : 'no',
        'seeking' => saltando ? 'yes' : 'no',
        'demuxer-cache-time' => '$fin',
        'demuxer-cache-idle' => 'no',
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
        if (bufer >= espera) parado = false;
      } else if (pausa && bufer <= 0) {
        parado = true;
      }
      if (!parado && !usuario) {
        final visto = bufer < 0.25 ? bufer : 0.25;
        bufer -= visto;
        posicion += visto;
      }
      await gate.tick();
    }
  }
}

void main() {
  test('cuánto rehacer: 1,3 × la pausa más larga, entre 2 y 10 s y sin pasar '
      'del tope', () {
    double r(double p, {bool rep = false, int limit = 60}) =>
        LiveStart.refillFor(longestPause: p, repeated: rep, limit: limit);
    expect(r(0), 2);
    expect(r(1), 2);
    expect(r(3.5), 5); // 4,55 → al medio segundo de arriba
    expect(r(7), 9.5);
    expect(r(7.7), 10);
    expect(r(20), 10);
    expect(r(0, rep: true), 10, reason: 'dos vaciados seguidos: al techo');
    expect(r(20, limit: 6), 6);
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
      'los 6 s (o N + 1,5 s si es menos) se arranca con lo que haya', () async {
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
    expect(ms, inInclusiveRange(6000, 7000), reason: 'el tope de 6 s');
    expect(m.espera, 2, reason: 'y vuelve a lo normal');
  });

  test('lo más que se retiene el arranque: lo elegido y 1,5 s, con 6 s de '
      'tope', () {
    expect([for (final n in LiveStart.choices) LiveStart.startLimit(n).inMilliseconds],
        [1500, 3500, 5500, 6000, 6000, 6000]);
  });

  test('de fábrica (8 s) con una ráfaga de 14 s que tarda 4 s en llegar: '
      'arranca en cuanto hay 8 s, sin esperar a toda', () async {
    final m = _Motor(seconds: LiveStart.defaultSeconds);
    await m.gate.arm();
    for (var t = 0.0; t < 4 && m.posicion == 0; t += 0.25) {
      // 3,5 s de emisión por segundo (más el tiempo real).
      m
        ..bufer += 0.875 - 0.25
        ..fin += 0.875 - 0.25;
      await m.pasa(0.25);
    }
    final linea = m.lineas.single;
    expect(linea, contains('motivo=listo'));
    final ms = int.parse(RegExp(r'espera_ms=(\d+)').firstMatch(linea)!.group(1)!);
    expect(ms, inInclusiveRange(2000, 3000));
  });

  test('el plazo corre aunque mpv no dé la posición hasta el primer '
      'fotograma', () async {
    final m = _Motor(seconds: 8)..sinPosicion = true;
    await m.gate.arm();
    for (var i = 0; i < 60 && m.posicion == 0; i++) {
      m.calla = i.isOdd; // a medio gas
      await m.pasa(0.25);
    }
    m.calla = false;
    await m.pasa(1);
    expect(m.lineas.single, contains('motivo=plazo'));
    final ms = int.parse(
        RegExp(r'espera_ms=(\d+)').firstMatch(m.lineas.single)!.group(1)!);
    expect(ms, inInclusiveRange(6000, 7000));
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
    expect(m.lineas.single, 'bufer rehacer espera_s=6.5 motivo=pausa',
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

  test('dos vaciados en menos de 2 min: al techo', () async {
    final m = _Motor(seconds: 0)..bufer = 1;
    await m.gate.arm();
    await m.pasa(5);
    for (var i = 0; i < 2; i++) {
      m.calla = true;
      await m.pasa(1.5 + i * 2);
      m.calla = false;
      await m.pasa(20);
    }
    final esperas = m.lineas.where((l) => l.startsWith('bufer rehacer espera_s')).toList();
    expect(esperas, hasLength(2));
    expect(esperas.last, 'bufer rehacer espera_s=10.0 motivo=repetido');
    expect(m.espera, 10);
  });

  test('la parada para rehacer tampoco se alarga sin fin: lo pedido y 1,5 s '
      'desde que vuelve la emisión', () async {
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
    expect(m.ahora.difference(desde).inSeconds, lessThanOrEqualTo(16));
    expect(m.lineas.last, startsWith('bufer rehacer motivo=plazo'));
  });

  test('una pausa del usuario o un salto del retroceso que dejan a mpv '
      'esperando no son vaciados', () async {
    final m = _Motor(seconds: 0)..bufer = 8;
    await m.gate.arm();
    await m.pasa(5);
    // Salto hacia atrás dentro de lo guardado: mpv espera un instante.
    m
      ..posicion -= 3
      ..saltando = true
      ..parado = true;
    await m.pasa(1);
    m.saltando = false;
    await m.pasa(3);
    // Pausa del usuario con mpv esperando, y al seguir.
    m
      ..usuario = true
      ..parado = true;
    await m.pasa(3);
    m
      ..usuario = false
      ..parado = false;
    await m.pasa(3);
    expect(m.lineas, isEmpty);
    expect(m.espera, 2);
    expect(m.gate.rebuilding, isFalse);
  });

  test('rehaciendo con la emisión de vuelta se dice (para que el vigilante de '
      'los 20 s no recargue); con el proveedor callado, no', () async {
    final m = _Motor(seconds: 0)..bufer = 3;
    await m.gate.arm();
    await m.pasa(5);
    m.calla = true;
    await m.pasa(12);
    expect(m.parado, isTrue);
    expect(m.gate.rebuilding, isFalse, reason: 'callado: eso sí es un cuelgue');
    m.calla = false; // vuelve a tiempo real, sin lo atrasado
    await m.pasa(3);
    expect(m.parado, isTrue);
    expect(m.gate.rebuilding, isTrue);
    await m.pasa(9);
    expect(m.parado, isFalse);
    expect(m.gate.rebuilding, isFalse);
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
