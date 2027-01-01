import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';

/// Un canal de mentira con reloj propio: el servidor entrega [entrega] segundos
/// de emisión por segundo y el controlador decide el ritmo cada 2 s.
class _Canal {
  _Canal({
    required int objetivo,
    required this.bufer,
    int? tope,
  }) : c = LiveBufferController(
          target: objetivo,
          maxBytes: tope ?? 96 * 1024 * 1024,
          log: (e, d) => lineas.add(
              [e, for (final x in d.entries) '${x.key}=${x.value}'].join(' ')),
        );

  static final lineas = <String>[];
  final LiveBufferController c;
  double bufer, posicion = 100, entrega = 1;
  int segundos = 0;
  int? bytes;

  /// Bytes por segundo de emisión del canal: lo guardado pesa en proporción.
  double? caudal;
  bool fijo = false, pausa = false, sonido = true;
  double maximo = 0;

  /// Pasan [s] segundos; devuelve los que tardó en cumplirse [hasta], o null.
  int? pasa(int s, {bool Function()? hasta}) {
    for (var t = 0; t < s; t += 2) {
      // Lo que hace mpv en 2 s: reproduce al ritmo pedido si tiene de dónde.
      final visto = pausa ? 0.0 : (2 * c.rate).clamp(0.0, bufer + 2 * entrega);
      bufer = bufer + 2 * entrega - visto;
      posicion += visto;
      segundos += 2;
      c.update(LiveBufferSample(
        buffer: bufer,
        position: posicion,
        input: entrega > 0 ? 500000 : 0,
        forwardBytes: caudal == null ? bytes : (bufer * caudal!).round(),
        userPaused: pausa,
        waiting: !pausa && visto < 0.5,
        fixedRate: fijo,
        reason: 'usuario',
        audioKnown: sonido,
      ));
      if (c.rate > maximo) maximo = c.rate;
      if (hasta?.call() ?? false) return t + 2;
    }
    return null;
  }
}

List<String> _con(String que) =>
    [for (final l in _Canal.lineas) if (l.startsWith(que)) l];

void main() {
  setUp(_Canal.lineas.clear);

  test('de la ráfaga de 14 s al objetivo de 30 s en unos 7 min, y vuelve a 1×',
      () {
    final canal = _Canal(objetivo: 30, bufer: 14);
    canal.pasa(6);
    expect(canal.c.rate, 0.96, reason: 'sin esperar: ya va ganando');
    final tardo = canal.pasa(900, hasta: () => canal.c.rate == 1);
    expect(tardo, inInclusiveRange(380, 420));
    expect(canal.bufer, closeTo(30, 0.2));
    canal.pasa(600);
    expect(canal.c.rate, 1, reason: 'a tiempo real se queda plano');
    expect(canal.bufer, closeTo(30, 0.2));
    expect(canal.maximo, 1, reason: 'nunca más de 1×');
    expect(_con('ritmo'), [
      'ritmo 0.96 motivo=ganar bufer=14.0',
      startsWith('ritmo 1.00 motivo=objetivo bufer=30.'),
    ]);
    expect(_con('bufer objetivo'), ['bufer objetivo=30 efectivo=30 tope_mb=96']);
    // 14, y después cada 5 s: 19, 24, 29.
    expect(_con('bufer nivel'), hasLength(4));
  });

  test('hasta 60 s desde 14 s: unos 19 min', () {
    final canal = _Canal(objetivo: 60, bufer: 14);
    final tardo = canal.pasa(1500, hasta: () => canal.bufer >= 60);
    expect(tardo, inInclusiveRange(1100, 1200));
  });

  test('con 15 s de objetivo y una ráfaga de 14 s no se toca el ritmo', () {
    final canal = _Canal(objetivo: 15, bufer: 14)..pasa(300);
    expect(_con('ritmo'), isEmpty);
    expect(canal.c.rate, 1);
  });

  test('una muestra suelta por debajo no cambia el ritmo', () {
    final canal = _Canal(objetivo: 30, bufer: 30)..pasa(10);
    canal.bufer = 26;
    canal.pasa(2);
    canal.bufer = 30;
    canal.pasa(20);
    expect(_con('ritmo'), isEmpty);
  });

  test('entrega lenta: por debajo de 2 s gana retraso en vez de vaciarse', () {
    final canal = _Canal(objetivo: 15, bufer: 15)..pasa(20);
    canal.entrega = 0.5;
    canal.pasa(20);
    expect(canal.c.rate, 0.96, reason: 'ya bajó de objetivo − 3');
    canal.pasa(8);
    canal.entrega = 1;
    canal.bufer = 1.5;
    canal.pasa(2);
    expect(canal.c.rate, 0.96);
    canal.pasa(600, hasta: () => canal.c.rate == 1);
    expect(canal.bufer, closeTo(15, 0.2));
  });

  test('a 1× y de golpe por debajo de 2 s: gana retraso a la primera', () {
    final canal = _Canal(objetivo: 15, bufer: 14)..pasa(10);
    canal.bufer = 1.5;
    canal.pasa(2);
    expect(_con('ritmo').single, startsWith('ritmo 0.96 motivo=bufer_bajo'));
  });

  test('60 s en un canal de 20 Mbps con 96 MiB: el objetivo efectivo es lo '
      'que cabe (~34 s), se alcanza y vuelve a 1×', () {
    const tope = 96 * 1024 * 1024;
    final canal = _Canal(objetivo: 60, bufer: 14, tope: tope)
      ..caudal = 20e6 / 8;
    canal.pasa(6);
    expect(canal.c.rate, 0.96);
    expect(_con('bufer objetivo'), [
      'bufer objetivo=60 efectivo=60 tope_mb=96',
      'bufer objetivo=60 efectivo=34 tope_mb=96',
    ]);
    final tardo = canal.pasa(1500, hasta: () => canal.c.rate == 1);
    expect(tardo, inInclusiveRange(470, 540), reason: 'no 19 min ni para siempre');
    expect(canal.bufer, closeTo(34.2, 0.5));
    expect(_con('ritmo').last, startsWith('ritmo 1.00 motivo=objetivo'));
    canal.pasa(1200);
    expect(canal.c.rate, 1);
    expect(_con('ritmo'), hasLength(2));
    expect(_con('bufer objetivo'), hasLength(2), reason: 'sin bailar');
  });

  test('60 s en un canal de 8 Mbps: caben, y el objetivo efectivo es 60', () {
    final canal = _Canal(objetivo: 60, bufer: 14, tope: 96 * 1024 * 1024)
      ..caudal = 8e6 / 8
      ..pasa(10);
    canal.pasa(1500, hasta: () => canal.c.rate == 1);
    expect(canal.bufer, closeTo(60, 0.3));
    expect(_con('bufer objetivo'), ['bufer objetivo=60 efectivo=60 tope_mb=96']);
  });

  test('el tope de bytes de golpe (sin haberlo visto venir): 1× y ahí se queda',
      () {
    const tope = 96 * 1024 * 1024;
    final canal = _Canal(objetivo: 60, bufer: 14, tope: tope)..pasa(100);
    expect(canal.c.rate, 0.96);
    canal.bytes = (tope * 0.95).round();
    canal.pasa(2);
    expect(canal.c.rate, 1);
    expect(canal.c.effective, lessThanOrEqualTo(canal.bufer + 0.1));
    canal.pasa(600);
    expect(canal.c.rate, 1, reason: 'no vuelve a intentarlo contra el tope');
  });

  test('con la caché en disco (retroceso) el tope solo cuenta el índice: no '
      'limita, y se llega a 60 s', () {
    // ~20 KB de índice por segundo de vídeo, con 16 MiB de tope.
    final canal = _Canal(objetivo: 60, bufer: 14, tope: 16 * 1024 * 1024)
      ..caudal = 20e3
      ..pasa(10);
    canal.pasa(1500, hasta: () => canal.c.rate == 1);
    expect(canal.bufer, closeTo(60, 0.3));
    expect(_con('bufer objetivo'), ['bufer objetivo=60 efectivo=60 tope_mb=16']);
  });

  test('ritmo elegido por el usuario o passthrough: no se toca', () {
    final canal = _Canal(objetivo: 30, bufer: 14)
      ..fijo = true
      ..pasa(60);
    expect(canal.c.rate, 1);
    expect(_con('ritmo'), ['ritmo 1.00 motivo=usuario bufer=14.0']);
    canal
      ..fijo = false
      ..pasa(10);
    expect(canal.c.rate, 0.96);
    canal
      ..fijo = true
      ..pasa(2);
    expect(canal.c.rate, 1);
  });

  test('colchón que nunca pasa de 2 s: a los 10 min a 0,96× se deja, y no se '
      'vuelve a ir despacio hasta cambiar de canal', () {
    final canal = _Canal(objetivo: 60, bufer: 1)..entrega = 0.96;
    canal.pasa(4);
    expect(canal.c.rate, 0.96);
    final tardo = canal.pasa(900, hasta: () => canal.c.rate == 1);
    expect(tardo, inInclusiveRange(590, 604));
    expect(_con('ritmo').last, startsWith('ritmo 1.00 motivo=sin_progreso'));
    final antes = _con('ritmo').length;
    canal.pasa(1800);
    expect(_con('ritmo').length, antes, reason: 'ni una vez más a 0,96×');
    // Otro canal: se rearma.
    canal
      ..posicion = 9000
      ..bufer = 14
      ..entrega = 1
      ..pasa(10);
    expect(canal.c.rate, 0.96);
    expect(canal.c.effective, 60);
  });

  test('canal que pierde en cada corte lo que gana: como mucho 10 min en total '
      'a 0,96×', () {
    final canal = _Canal(objetivo: 60, bufer: 14);
    var lento = 0;
    for (var m = 0; m < 40; m++) {
      for (var t = 0; t < 180; t += 2) {
        canal.pasa(2);
        if (canal.c.rate < 1) lento += 2;
      }
      // Un corte de 7 s: lo ganado en tres minutos.
      canal.bufer = canal.bufer < 7 ? 0 : canal.bufer - 7;
    }
    expect(lento, inInclusiveRange(590, 604));
    expect(canal.c.rate, 1);
    expect(_con('ritmo 1.00').last, contains('motivo=sin_progreso'));
  });

  test('tope total: ganar de 14 a 60 s, perderlo en un corte y rehacerlo no '
      'lo dispara', () {
    final canal = _Canal(objetivo: 60, bufer: 14);
    canal.pasa(1500, hasta: () => canal.bufer >= 60);
    canal.pasa(10);
    expect(canal.c.rate, 1);
    canal.bufer = 20;
    canal.pasa(1500, hasta: () => canal.bufer >= 60);
    expect(canal.bufer, closeTo(60, 0.3));
    expect(_con('sin_progreso'), isEmpty);
    expect(_con('ritmo').where((l) => l.contains('sin_')), isEmpty);
  });

  test('cuatro minutos más despacio sin subir: el objetivo se fija en lo '
      'alcanzado y se vuelve a 1×', () {
    final canal = _Canal(objetivo: 30, bufer: 14)..entrega = 0.96;
    canal.pasa(10);
    expect(canal.c.rate, 0.96);
    final tardo = canal.pasa(700, hasta: () => canal.c.rate == 1);
    expect(tardo, inInclusiveRange(226, 246));
    expect(_con('ritmo').last, startsWith('ritmo 1.00 motivo=sin_avance'));
    expect(_con('bufer objetivo').last, startsWith('bufer objetivo=30 efectivo=1'));
    // A 1× ese canal se vacía: cuando baje 3 s, otra vez más despacio.
    canal.pasa(120);
    expect(canal.c.rate, 0.96);
    expect(canal.bufer, greaterThan(9));
  });

  test('el servidor calla: silencio mientras el colchón cubre, aviso con <3 s',
      () {
    final canal = _Canal(objetivo: 30, bufer: 30)..pasa(20);
    expect(canal.c.covers, isTrue);
    canal.entrega = 0;
    final tardo = canal.pasa(60, hasta: () => canal.c.notice);
    // 30 s a 1× y luego a 0,96×: el aviso llega cuando quedan menos de 3 s.
    expect(tardo, greaterThanOrEqualTo(26));
    expect(canal.bufer, lessThan(3));
    expect(_con('aviso_conexion').single,
        startsWith('aviso_conexion estado=si motivo=bufer_bajo'));
    canal.pasa(10);
    expect(_con('aviso_conexion'), hasLength(1), reason: 'parada: sigue puesto');
    canal.entrega = 3; // vuelve, con su ráfaga
    canal.pasa(10);
    expect(canal.c.notice, isFalse);
    expect(_con('aviso_conexion').last, startsWith('aviso_conexion estado=no'));
  });

  test('un corte de 20 s con 30 s de colchón no avisa', () {
    final canal = _Canal(objetivo: 30, bufer: 30)..pasa(20);
    canal.entrega = 0;
    canal.pasa(20);
    canal.entrega = 1;
    canal.pasa(60);
    expect(_con('aviso_conexion'), isEmpty);
    expect(canal.c.covers, isTrue);
    expect(canal.c.rate, 0.96, reason: 'y recupera el colchón gastado');
  });

  test('imagen parada avisa aunque el motor diga que hay colchón', () {
    final canal = _Canal(objetivo: 30, bufer: 30)..pasa(20);
    for (var i = 0; i < 2; i++) {
      canal.c.update(
          LiveBufferSample(buffer: 30, position: canal.posicion, input: 1));
    }
    expect(canal.c.notice, isTrue);
    expect(canal.c.covers, isFalse);
    expect(_con('aviso_conexion').single, contains('motivo=imagen_parada'));
  });

  test('al abrir, con el colchón aún bajo, no avisa; en pausa tampoco', () {
    final canal = _Canal(objetivo: 30, bufer: 0)
      ..pausa = true
      ..entrega = 3
      ..pasa(2)
      ..pausa = false
      ..entrega = 1
      ..pasa(30);
    expect(_con('aviso_conexion'), isEmpty);
    canal
      ..pausa = true
      ..pasa(30);
    expect(_con('aviso_conexion'), isEmpty);
  });

  test('una recarga o un cambio de canal no es una imagen parada', () {
    final canal = _Canal(objetivo: 30, bufer: 30)..pasa(20);
    canal
      ..posicion = 5000 // otro canal: otras marcas de tiempo
      ..bufer = 3
      ..pausa = true; // aún abriendo
    canal.pasa(2);
    canal.pausa = false;
    for (var i = 0; i < 4; i++) {
      canal.c.update(
          LiveBufferSample(buffer: 3, position: canal.posicion, input: 9));
    }
    expect(canal.c.covers, isFalse, reason: 'aún no se ve');
    expect(_con('aviso_conexion'), isEmpty);
    canal.pasa(10);
    expect(canal.c.covers, isTrue);
  });

  test('de fábrica 60 s; con 15 s a mano, exactamente la caché de antes y sin '
      'controlador', () {
    expect(LiveBuffer.defaultSeconds, 60);
    expect(LiveBuffer.paced(LiveBuffer.defaultSeconds), isTrue);
    expect(LiveBuffer.legacySeconds, 15);
    expect(LiveBuffer.paced(15), isFalse);
    expect(LiveBuffer.paced(30), isTrue);
    expect([for (final n in [0, 16, 22, 23, 44, 46, 90]) LiveBuffer.nearest(n)],
        [15, 15, 15, 30, 30, 60, 60]);
    // Ni una opción más ni una menos que las de antes del ajuste.
    expect(LiveBuffer.cacheOptions(seconds: 15), {
      'cache': 'yes',
      'cache-on-disk': 'no',
      'demuxer-max-bytes': '128MiB',
      'demuxer-max-back-bytes': '32MiB',
      'demuxer-readahead-secs': '15',
      'cache-pause': 'no',
    });
    const mib = 1024 * 1024;
    expect(LiveBuffer.forwardBytes(15, plane: true), 96 * mib);
    expect(LiveBuffer.forwardBytes(15, plane: false), 128 * mib);
  });

  test('un objetivo rebajado no se hereda: el canal siguiente vuelve al elegido '
      'y lo dice el registro en cada apertura', () {
    const tope = 96 * 1024 * 1024;
    final canal = _Canal(objetivo: 60, bufer: 14, tope: tope)
      ..caudal = 20e6 / 8
      ..pasa(100);
    expect(canal.c.effective, closeTo(34.2, 0.5));
    // Otro canal: otras marcas de tiempo, y este cabe de sobra.
    canal
      ..posicion = 9000
      ..bufer = 14
      ..caudal = 4e6 / 8;
    canal.pasa(600);
    expect(canal.c.effective, 60);
    expect(canal.c.rate, 0.96);
    expect(canal.bufer, greaterThan(24), reason: 'gana hasta los 60 s elegidos');
    expect(_con('bufer objetivo'), [
      'bufer objetivo=60 efectivo=60 tope_mb=96',
      'bufer objetivo=60 efectivo=34 tope_mb=96',
      'bufer objetivo=60 efectivo=60 tope_mb=96',
    ]);

    final malo = _Canal(objetivo: 30, bufer: 5)..entrega = 0.96;
    malo.pasa(10);
    malo.pasa(700, hasta: () => malo.c.rate == 1);
    expect(_con('ritmo').last, contains('motivo=sin_avance'));
    malo
      ..posicion = 9000
      ..bufer = 14
      ..entrega = 1;
    malo.pasa(900, hasta: () => malo.bufer >= 29.9);
    expect(malo.bufer, closeTo(30, 0.3));
  });

  test('zapeo: cada canal empieza a 1,00× y vuelve a 0,96× solo cuando se sabe '
      'su sonido; con passthrough o velocidad del usuario, nunca', () {
    final canal = _Canal(objetivo: 60, bufer: 14)..pasa(60);
    expect(canal.c.rate, 0.96);
    // Otro canal, aún sin saber por dónde sale el sonido.
    canal
      ..posicion = 9000
      ..bufer = 12
      ..sonido = false;
    canal.pasa(2);
    expect(canal.c.rate, 1, reason: 'no se hereda el 0,96× del canal anterior');
    canal.pasa(10);
    expect(canal.c.rate, 1);
    canal
      ..sonido = true
      ..pasa(6);
    expect(canal.c.rate, 0.96);
    // Vuelta al primero, y sale por passthrough: a 1,00× y ahí se queda.
    canal
      ..posicion = 200
      ..bufer = 12
      ..fijo = true;
    canal.pasa(120);
    expect(canal.c.rate, 1);
    expect(canal.maximo, 1);
    expect(_con('ritmo'), [
      'ritmo 0.96 motivo=ganar bufer=14.0',
      'ritmo 1.00 motivo=apertura',
      startsWith('ritmo 0.96 motivo=ganar'),
      'ritmo 1.00 motivo=apertura',
      startsWith('ritmo 1.00 motivo=usuario'),
    ]);
    // El mismo canal otra vez, ya con sonido normal: un solo cambio de ritmo.
    canal
      ..posicion = 260
      ..bufer = 12
      ..fijo = false;
    canal.pasa(60);
    expect(canal.c.rate, 0.96);
    expect(_con('ritmo'), hasLength(6));
  });

  test('hasta saber por dónde sale el sonido no se baja el ritmo', () {
    final canal = _Canal(objetivo: 30, bufer: 14)
      ..sonido = false
      ..pasa(20);
    expect(_con('ritmo'), isEmpty);
    canal
      ..sonido = true
      ..pasa(6);
    expect(canal.c.rate, 0.96);
  });

  test('opciones de caché: una sola función, por objetivo', () {
    final o = LiveBuffer.cacheOptions(seconds: 30);
    expect(o['demuxer-readahead-secs'], '35');
    expect(o['demuxer-max-bytes'], '72MiB');
    expect(o['demuxer-max-back-bytes'], '0',
        reason: 'sin retroceso no se guarda lo ya visto');
    expect(o['demuxer-donate-buffer'], 'no',
        reason: 'ni se le presta lo que sobra por delante');
    expect(o['cache-pause'], 'yes');
    expect(o['cache-pause-initial'], 'no');
    expect(o['cache-on-disk'], 'no');
    // Con el retroceso: a disco, y los topes de memoria son los del índice.
    for (final seconds in LiveBuffer.choices) {
      final r = LiveBuffer.cacheOptions(
        seconds: seconds,
        rewind: const LiveRewindCache(
            directory: '/c/s1', keepSeconds: 960, indexBytes: 24 * 1024 * 900),
      );
      final off = LiveBuffer.cacheOptions(seconds: seconds);
      expect(r['cache-on-disk'], 'yes');
      expect(r['demuxer-cache-dir'], '/c/s1');
      expect(r['demuxer-cache-unlink-files'], 'whendone');
      expect(r['demuxer-seekable-cache'], 'yes');
      expect(r['cache-secs'], '960');
      expect(r['demuxer-max-bytes'], '${24 * 1024 * 900}');
      expect(r['demuxer-max-back-bytes'], '${4 * 1024 * 1024}');
      // Lo demás, lo del objetivo elegido.
      expect(r['cache-pause'], off['cache-pause']);
      expect(r['demuxer-readahead-secs'], off['demuxer-readahead-secs']);
    }
    LiveBuffer.cacheOptions(seconds: 30);
    const mib = 1024 * 1024;
    expect(LiveBuffer.forwardBytes(30, plane: true), 72 * mib);
    // 60 s a 20 Mbps serían 144 MiB: se limita por bytes.
    expect(LiveBuffer.forwardBytes(60, plane: true), 96 * mib);
    expect(LiveBuffer.forwardBytes(60, plane: false), 128 * mib);
  });

  test('fw-bytes del estado de la caché', () {
    expect(forwardBytesOf('{"fw-bytes":1234,"total-bytes":9}'), 1234);
    expect(forwardBytesOf(''), isNull);
    expect(forwardBytesOf('no'), isNull);
  });
}
