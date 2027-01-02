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
          limit: objetivo,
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
  bool pausa = false;

  /// Pasan [s] segundos; devuelve los que tardó en cumplirse [hasta], o null.
  int? pasa(int s, {bool Function()? hasta}) {
    for (var t = 0; t < s; t += 2) {
      // Lo que hace mpv en 2 s: reproduce al ritmo pedido si tiene de dónde.
      final visto = pausa ? 0.0 : 2.0.clamp(0.0, bufer + 2 * entrega);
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
      ));
      if (hasta?.call() ?? false) return t + 2;
    }
    return null;
  }
}

List<String> _con(String que) =>
    [for (final l in _Canal.lineas) if (l.startsWith(que)) l];

void main() {
  setUp(_Canal.lineas.clear);

  test('el directo va siempre a 1,00×: el colchón es el de la ráfaga, y en '
      'cada apertura se dice el tope', () {
    final canal = _Canal(objetivo: 60, bufer: 14)..pasa(1200);
    expect(canal.bufer, closeTo(14, 0.01), reason: 'ni se gana ni se pierde');
    expect(canal.posicion, closeTo(100 + 1200, 0.01), reason: 'a tiempo real');
    expect(_con('bufer tope'), ['bufer tope=60 ritmo=1.00 tope_mb=96']);
    expect(_con('ritmo'), isEmpty, reason: 'no hay control de ritmo');
    // Otro canal: se vuelve a decir.
    canal
      ..posicion = 9000
      ..bufer = 3
      ..pasa(10);
    expect(_con('bufer tope'), hasLength(2));
    // Y con el colchón por los suelos tampoco se toca nada: solo el aviso.
    canal
      ..entrega = 0.5
      ..pasa(60);
    expect(_con('ritmo'), isEmpty);
  });

  test('tras un vaciado se espera a tener 2 s y se sigue: nunca hasta llenar '
      'el tope', () {
    for (final seconds in [30, 60]) {
      final o = LiveBuffer.cacheOptions(seconds: seconds);
      expect(o['cache-pause'], 'yes');
      expect(o['cache-pause-wait'], '2');
      expect(o['cache-pause-initial'], 'no');
    }
  });

  test('el servidor calla: silencio mientras el colchón cubre, aviso con <3 s',
      () {
    final canal = _Canal(objetivo: 30, bufer: 30)..pasa(20);
    expect(canal.c.covers, isTrue);
    canal.entrega = 0;
    final tardo = canal.pasa(60, hasta: () => canal.c.notice);
    // El aviso llega cuando quedan menos de 3 s.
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
    // A 1,00× lo gastado no vuelve: quedan los 10 s que sobraron.
    expect(canal.bufer, closeTo(10, 0.1));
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

  test('parada por vaciado que ya dura (lo avisa LiveStartGate): el aviso sale '
      'en el momento, también en la PRIMERA parada de un canal recién abierto, '
      'y no parpadea: se quita con colchón o tras un rato sin bajar', () {
    // Recién abierto: una sola mirada, aún no consta que se viera.
    final canal = _Canal(objetivo: 60, bufer: 2)..pasa(2);
    expect(canal.c.notice, isFalse);
    canal.c.held();
    expect(canal.c.notice, isTrue);
    expect(canal.c.covers, isFalse);
    expect(_con('aviso_conexion').single,
        startsWith('aviso_conexion estado=si motivo=parada_vaciado'));
    canal.c.held(); // otra vez: ni otra línea
    expect(_con('aviso_conexion'), hasLength(1));
    // Sigue parado rellenando: sigue dicho.
    canal.bufer = 0;
    for (var i = 0; i < 3; i++) {
      canal.c.update(LiveBufferSample(
          buffer: 0.5 * i, position: canal.posicion, waiting: true));
    }
    expect(canal.c.notice, isTrue);
    // Vuelve con 2,3 s y sigue llegando justo: no se quita a la primera.
    canal.bufer = 2.3;
    canal.pasa(2);
    expect(canal.c.notice, isTrue, reason: 'sin parpadeo');
    canal.pasa(6);
    expect(canal.c.notice, isFalse, reason: 'lleva un rato sin bajar');
    expect(_con('aviso_conexion'), hasLength(2));
  });

  test('proveedor a 0,9× (una parada cada ~25 s): el aviso no parpadea; como '
      'mucho se quita una vez antes de ver que las paradas se repiten', () {
    final c = LiveBufferController(
      limit: 60,
      maxBytes: 96 << 20,
      log: (e, d) => _Canal.lineas.add(
          [e, for (final x in d.entries) '${x.key}=${x.value}'].join(' ')),
    );
    // Un mpv de mentira con la parada a rehacer: al vaciarse espera a tener
    // 2,5 s (2 miradas parado) y sigue.
    var bufer = 12.0, posicion = 100.0, parado = 0;
    for (var t = 0; t < 300; t += 2) {
      if (parado > 0) {
        parado--;
        bufer += 1.8;
      } else if (bufer < 0.2) {
        parado = 1;
        bufer += 1.8;
      } else {
        bufer -= 0.2;
        posicion += 2;
      }
      c.update(LiveBufferSample(
          buffer: bufer, position: posicion, input: 1, waiting: parado > 0));
    }
    final avisos = _con('aviso_conexion');
    expect(avisos.where((l) => l.contains('estado=si')).length,
        lessThanOrEqualTo(2), reason: '$avisos');
    expect(c.notice, isTrue, reason: 'sigue parándose: sigue dicho');
    // Se arregla (1× sin más paradas): al minuto de la última se quita.
    for (var t = 0; t < 70; t += 2) {
      posicion += 2;
      c.update(LiveBufferSample(buffer: bufer, position: posicion, input: 1));
    }
    expect(c.notice, isFalse);
  });

  group('bufer_bajo sin parpadeo', () {
    LiveBufferController nuevo() => LiveBufferController(
          limit: 60,
          maxBytes: 96 << 20,
          log: (e, d) => _Canal.lineas.add(
              [e, for (final x in d.entries) '${x.key}=${x.value}'].join(' ')),
        );
    const noticeNow = LiveBufferController.noticeNow;
    int encendidos() =>
        _con('aviso_conexion').where((l) => l.contains('estado=si')).length;

    // El reloj y la posición siguen de una llamada a otra: un salto atrás
    // sería otra apertura.
    var reloj = 0.0, posicion = 100.0;
    setUp(() {
      reloj = 0;
      posicion = 100;
    });

    /// Un canal a ráfagas como el medido en TV: calla [calla] s de cada 10 y
    /// manda de golpe lo atrasado; el colchón sube hasta [pico] y baja hasta
    /// pico − calla. Se mira cada 2 s, como el de verdad. [s] segundos.
    /// Devuelve el segundo de la última mirada que pilló el colchón apurado
    /// (< 1,5 s), o -1.
    double rafagas(LiveBufferController c, int s,
        {required double Function(int ciclo) pico,
        double calla = 8.5,
        void Function(double t)? cada}) {
      var apuro = -1.0;
      final fin = reloj + s;
      for (; reloj < fin; reloj += 0.5) {
        posicion += 0.5;
        if (reloj % 2 != 0) continue;
        final enCiclo = reloj % 10;
        final p = pico(reloj ~/ 10);
        final bufer =
            enCiclo < calla ? p - enCiclo : p - calla + (enCiclo - calla) * 5;
        if (bufer < noticeNow) apuro = reloj;
        c.update(LiveBufferSample(
            buffer: bufer, position: posicion, input: enCiclo < calla ? 0 : 5e6));
        cada?.call(reloj);
      }
      return apuro;
    }

    test('canal a ráfagas que baja a 1,6–2,9 s en cada pausa y se repone '
        '(7 min, sin pararse nunca): antes 23 encendidos en TV y 42 en esta '
        'traza; ahora ninguno', () {
      final c = nuevo();
      rafagas(c, 420, pico: (n) => 10.1 + (n * 7 % 14) / 10);
      expect(encendidos(), 0, reason: '${_con('aviso_conexion')}');
      expect(c.covers, isTrue);
      expect(c.shown, isFalse);
    });

    test('a ráfagas que apuran más (una de cada tres pausas baja de 1,5 s): en '
        'el registro se enciende como mucho dos veces y se queda (antes 42); '
        'en pantalla, el cartel sale en el primer y el segundo bache y después '
        'ya no, porque la imagen no se para', () {
      final c = nuevo();
      final pintado = <double>[];
      var antes = false;
      final apuro = rafagas(c, 420, pico: (n) => n % 3 == 0 ? 9.3 : 10.5,
          cada: (t) {
        if (c.shown && !antes) pintado.add(t);
        antes = c.shown;
      });
      expect(encendidos(), inInclusiveRange(1, 2),
          reason: '${_con('aviso_conexion')}');
      expect(c.notice, isTrue, reason: 'sigue apurando: sigue registrado');
      expect(pintado, hasLength(2), reason: 'primer y segundo bache: $pintado');
      expect(pintado.last, lessThan(60));
      expect(c.shown, isFalse, reason: 'la imagen no se para: sin cartel');
      expect(c.covers, isTrue, reason: 'se ve y hay colchón');
      // La imagen se para de verdad: ahí sí, y al volver se quita.
      c.update(LiveBufferSample(
          buffer: 0, position: posicion, input: 0, waiting: true));
      expect(c.shown, isTrue);
      expect(c.covers, isFalse);
      posicion += 2;
      reloj += 2;
      c.update(LiveBufferSample(buffer: 9, position: posicion, input: 5e6));
      expect(c.shown, isFalse);
      expect(c.notice, isTrue);
      // Deja de apurar: al minuto del último bache se quita del registro.
      final ultimo = reloj > apuro ? reloj - 2 : apuro;
      rafagas(c, (ultimo + 50 - reloj).round(), pico: (_) => 16);
      expect(c.notice, isTrue, reason: 'a los 50 s del último bache');
      rafagas(c, 20, pico: (_) => 16);
      expect(c.notice, isFalse, reason: 'a los 70 s');
      expect(encendidos(), inInclusiveRange(1, 2));
    });

    test('el primer bache sale de la ventana de 2 min con el aviso pegado: '
        'sigue pegado hasta un minuto sin otro', () {
      final c = nuevo();
      // Apura cada 50 s: cada bache renueva el minuto.
      rafagas(c, 300, pico: (n) => n % 5 == 0 ? 9.3 : 12);
      expect(c.notice, isTrue);
      expect(encendidos(), inInclusiveRange(1, 2),
          reason: '${_con('aviso_conexion')}');
    });

    test('el pegado no pasa a otro canal: en el nuevo, un aviso se quita en '
        'cuanto hay colchón', () {
      final c = nuevo();
      rafagas(c, 120, pico: (n) => n % 3 == 0 ? 9.3 : 10.5);
      expect(c.notice, isTrue);
      // Otro canal: la posición salta.
      posicion += 500;
      for (var i = 0; i < 3; i++) {
        posicion += 2;
        c.update(LiveBufferSample(buffer: 12, position: posicion, input: 5e6));
      }
      expect(c.notice, isFalse, reason: 'va bien: ni pegado ni puesto');
      expect(c.shown, isFalse);
      expect(c.covers, isTrue);
    });

    test('pegado y sin pintar, un salto de posición (retroceso, reapertura): '
        'el aviso se apaga ahí, con su línea, y el cartel no sale de la nada',
        () {
      final c = nuevo();
      rafagas(c, 120, pico: (n) => n % 3 == 0 ? 9.3 : 10.5);
      // Hasta una mirada con colchón: pegado y sin pintar.
      rafagas(c, 10, pico: (_) => 16);
      expect(c.notice, isTrue);
      expect(c.shown, isFalse);
      final antes = _con('aviso_conexion').length;
      posicion -= 60; // retrocede un minuto
      c.update(LiveBufferSample(buffer: 12, position: posicion, input: 5e6));
      expect(c.shown, isFalse, reason: 'ya en la primera mirada');
      expect(c.notice, isFalse);
      expect(_con('aviso_conexion'), hasLength(antes + 1));
      expect(_con('aviso_conexion').last, startsWith('aviso_conexion estado=no'));
      // Y con la reapertura pedida por el reproductor, igual.
      final d = nuevo();
      rafagas(d, 130, pico: (n) => n % 3 == 0 ? 9.3 : (n == 12 ? 16 : 10.5));
      expect((d.notice, d.shown), (true, false));
      d.reopened();
      expect((d.notice, d.shown), (false, false));
    });

    test('un corte de verdad con sus recargas: el cartel sigue puesto aunque '
        'se reabra, también si venía pegado', () {
      for (final pegado in [false, true]) {
        final c = nuevo();
        rafagas(c, 120, pico: (n) => pegado && n % 3 == 0 ? 9.3 : 12);
        expect(c.notice, pegado);
        // La imagen se para: el corte.
        for (var i = 0; i < 3; i++) {
          c.update(LiveBufferSample(
              buffer: 0, position: posicion, input: 0, waiting: true));
        }
        expect(c.shown, isTrue);
        final lineas = _con('aviso_conexion').length;
        for (var i = 0; i < 3; i++) {
          c.reopened(); // recarga: sin posición un rato
          expect(c.shown, isTrue, reason: 'pegado=$pegado, recarga ${i + 1}');
          expect(c.notice, isTrue);
        }
        expect(_con('aviso_conexion'), hasLength(lineas));
      }
    });

    test('parada larga con el aviso pegado y sin pintar: `held()` lo pinta ya',
        () {
      final c = nuevo();
      rafagas(c, 130, pico: (n) => n % 3 == 0 ? 9.3 : (n == 12 ? 16 : 10.5));
      expect((c.notice, c.shown), (true, false));
      c.held();
      expect(c.shown, isTrue);
      expect(c.covers, isFalse);
    });

    test('un bache aislado en un canal que va bien: se quita en cuanto hay '
        'colchón, no se queda pegado un minuto', () {
      final canal = _Canal(objetivo: 60, bufer: 12)..pasa(60);
      canal.entrega = 0;
      canal.pasa(12); // se gasta: 12 → 0
      expect(canal.c.notice, isTrue);
      canal
        ..bufer = 9 // vuelve con lo atrasado
        ..entrega = 1
        ..pasa(2);
      expect(canal.c.notice, isFalse, reason: 'a la primera mirada con colchón');
      canal.pasa(120);
      expect(encendidos(), 1);
    });

    test('un corte de verdad (no llega nada): el aviso sale, como mucho, una '
        'mirada (2 s) después de bajar de 3 s de colchón', () {
      for (final inicial in [10.0, 10.5, 11.0, 11.5, 11.9]) {
        _Canal.lineas.clear();
        final canal = _Canal(objetivo: 60, bufer: inicial)..pasa(20);
        canal.entrega = 0;
        int? bajo, avisa;
        for (var i = 0; i < 8 && avisa == null; i++) {
          canal.pasa(2);
          if (canal.bufer < 3) bajo ??= i;
          if (canal.c.notice) avisa = i;
        }
        expect(avisa, isNotNull);
        expect(avisa! - bajo!, lessThanOrEqualTo(1),
            reason: 'con $inicial s de colchón');
        expect(canal.c.shown, isTrue);
        expect(canal.c.covers, isFalse);
      }
    });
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
