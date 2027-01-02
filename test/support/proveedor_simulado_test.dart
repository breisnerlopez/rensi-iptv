// El proveedor simulado hace lo que dice: si él miente, la batería de
// regresión del directo no prueba nada.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'proveedor_simulado.dart';

/// Un cliente cualquiera: lo que recibe y cuándo.
class _Cliente {
  _Cliente(this.respuesta) {
    _sub = respuesta.listen((trozo) {
      llegadas.add((_reloj.elapsedMilliseconds, trozo.length));
      datos.add(trozo);
    }, onError: (Object e) {
      error = e;
      fin.complete();
    }, onDone: () {
      if (!fin.isCompleted) fin.complete();
    });
  }

  static Future<_Cliente> abre(String url, {bool sigue = true}) async {
    final http = HttpClient();
    final pide = await http.getUrl(Uri.parse(url));
    pide.followRedirects = sigue;
    final c = _Cliente(await pide.close()).._http = http;
    return c;
  }

  final HttpClientResponse respuesta;
  late final HttpClient _http;
  late final StreamSubscription<List<int>> _sub;
  final _reloj = Stopwatch()..start();
  final datos = BytesBuilder();
  final llegadas = <(int, int)>[];
  final fin = Completer<void>();
  Object? error;

  Uint8List get bytes => datos.toBytes();

  Future<void> cierra() async {
    await _sub.cancel();
    _http.close(force: true);
  }
}

double? _pcr(Uint8List b, int i) {
  if ((b[i + 3] >> 4) & 2 == 0 || b[i + 4] == 0 || b[i + 5] & 0x10 == 0) {
    return null;
  }
  return ((b[i + 6] << 25) |
          (b[i + 7] << 17) |
          (b[i + 8] << 9) |
          (b[i + 9] << 1) |
          (b[i + 10] >> 7)) /
      90000;
}

/// La marca de tiempo del paquete si empieza una trama de sonido.
int? _ptsDeAudio(Uint8List p, int at) {
  final campo = (p[at + 3] >> 4) & 3;
  if (campo & 1 == 0 || p[at + 1] & 0x40 == 0) return null;
  final o = at + 4 + (campo & 2 != 0 ? 1 + p[at + 4] : 0);
  if (o + 14 > at + 188) return null;
  if (p[o] != 0 || p[o + 1] != 0 || p[o + 2] != 1) return null;
  if (p[o + 3] < 0xc0 || p[o + 3] > 0xdf || p[o + 7] & 0x80 == 0) return null;
  return (((p[o + 9] >> 1) & 7) << 30) |
      (p[o + 10] << 22) |
      ((p[o + 11] >> 1) << 15) |
      (p[o + 12] << 7) |
      (p[o + 13] >> 1);
}

/// La marca de tiempo del paquete si empieza una imagen de vídeo.
int? _ptsDeVideo(Uint8List p, int at) {
  final campo = (p[at + 3] >> 4) & 3;
  if (campo & 1 == 0 || p[at + 1] & 0x40 == 0) return null;
  final o = at + 4 + (campo & 2 != 0 ? 1 + p[at + 4] : 0);
  if (o + 14 > at + 188) return null;
  if (p[o] != 0 || p[o + 1] != 0 || p[o + 2] != 1) return null;
  if (p[o + 3] < 0xe0 || p[o + 3] > 0xef || p[o + 7] & 0x80 == 0) return null;
  return (((p[o + 9] >> 1) & 7) << 30) |
      (p[o + 10] << 22) |
      ((p[o + 11] >> 1) << 15) |
      (p[o + 12] << 7) |
      (p[o + 13] >> 1);
}

/// Segundos de emisión que hay en [b], por el PCR.
double _segundos(Uint8List b) {
  double? primero, ultimo;
  for (var i = 0; i + 188 <= b.length; i += 188) {
    final p = _pcr(b, i);
    if (p == null) continue;
    primero ??= p;
    ultimo = p;
  }
  return primero == null ? 0 : ultimo! - primero;
}

Future<void> _espera(double s) =>
    Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));

void main() {
  setUp(() => HttpOverrides.global = null);

  group('la emisión', () {
    test('el bucle no se nota: PCR siempre adelante y contadores de '
        'continuidad seguidos, vuelta tras vuelta', () {
      final p = Programa.p720();
      final vuelta = p.principal.paquetes;
      final b = p.bytes(0, vuelta * 3);
      double? antes;
      final cc = <int, int>{};
      for (var i = 0; i + 188 <= b.length; i += 188) {
        expect(b[i], 0x47);
        final pid = ((b[i + 1] & 0x1f) << 8) | b[i + 2];
        if (pid == 0x1fff) continue;
        if ((b[i + 3] >> 4) & 1 != 0) {
          final c = b[i + 3] & 0x0f;
          if (cc[pid] case final previo?) {
            expect(c, (previo + 1) & 0x0f, reason: 'pid $pid en ${i ~/ 188}');
          }
          cc[pid] = c;
        }
        final pcr = _pcr(b, i);
        if (pcr != null) {
          if (antes != null) {
            expect(pcr, greaterThan(antes));
            expect(pcr - antes, lessThan(0.5), reason: 'sin saltos');
          }
          antes = pcr;
        }
      }
      expect(_segundos(b), closeTo(p.principal.duracion * 3, 0.2));
    });

    test('1080p a 29,97: sin más, cada imagen con su marca (33,4 ms); con '
        'marcas repetidas, una de cada 4,6 lleva la de la anterior, vuelta '
        'tras vuelta, y nada más cambia', () {
      List<int> marcas(Programa p) {
        final b = p.bytes(0, p.principal.paquetes * 2);
        return [
          for (var i = 0; i + 188 <= b.length; i += 188)
            if (_ptsDeVideo(b, i) case final t?) t,
        ];
      }

      final limpio = marcas(Programa.p1080a2997());
      expect(limpio, hasLength(1280), reason: '640 por vuelta, dos vueltas');
      for (var i = 1; i < limpio.length; i++) {
        expect(limpio[i] - limpio[i - 1], 3003, reason: 'imagen $i');
      }
      final malo = marcas(Programa.p1080a2997(marcasRepetidas: 4.6));
      expect(malo, hasLength(1280));
      var repetidas = 0;
      for (var i = 1; i < malo.length; i++) {
        final paso = malo[i] - malo[i - 1];
        if (paso == 0) {
          repetidas++;
          expect(malo[i], limpio[i - 1]);
        } else {
          expect(malo[i], limpio[i], reason: 'las demás, intactas');
        }
      }
      expect(repetidas, inInclusiveRange(272, 284), reason: '1280 ÷ 4,6 = 278');
      final a = Programa.p1080a2997(), b = Programa.p1080a2997(marcasRepetidas: 4.6);
      expect(a.bytes(0, 4000).length, b.bytes(0, 4000).length);
    });

    test('es una función de la posición: el mismo tramo, los mismos bytes',
        () {
      final p = Programa.i1080();
      final a = p.bytes(5000, 5400), b = p.bytes(5000, 5400);
      expect(a, b);
      expect(p.bytes(5200, 5400), Uint8List.sublistView(a, 200 * 188));
    });

    test('los clips son lo que dicen: 12 s, unos cientos de kbps', () {
      for (final p in [Programa.p720(), Programa.i1080()]) {
        expect(p.principal.duracion, closeTo(12, 0.01));
        expect(p.mbps, inInclusiveRange(0.1, 0.5));
        expect(p.relleno, 0);
      }
    });

    test('en cada vuelta el sonido dura lo mismo que el vídeo: el bucle no '
        'acumula colchón ni desfase entre sonido e imagen', () {
      for (final (p, imagenes, tramas, hz) in [
        (Programa.p720(), 300, 375, 32000),
        (Programa.i1080(), 300, 375, 32000),
        (Programa.p1080a2997(), 640, 1001, 48000),
      ]) {
        final b = p.bytes(0, p.principal.paquetes);
        var video = 0;
        int? pid;
        final carga = BytesBuilder();
        for (var i = 0; i + 188 <= b.length; i += 188) {
          if (_ptsDeVideo(b, i) != null) video++;
          final campo = (b[i + 3] >> 4) & 3;
          if (campo & 1 == 0) continue;
          var o = i + 4 + (campo & 2 != 0 ? 1 + b[i + 4] : 0);
          final este = ((b[i + 1] & 0x1f) << 8) | b[i + 2];
          if (b[i + 1] & 0x40 != 0) {
            if (_ptsDeAudio(b, i) != null) pid ??= este;
            if (este == pid) o += 9 + b[o + 8]; // sin la cabecera PES
          }
          if (este == pid) carga.add(Uint8List.sublistView(b, o, i + 188));
        }
        expect(video, imagenes);
        // Las tramas de sonido (ADTS), una a una.
        final a = carga.toBytes();
        var audio = 0;
        for (var o = 0; o + 7 <= a.length;) {
          expect(a[o] == 0xff && a[o + 1] & 0xf0 == 0xf0, isTrue,
              reason: 'trama $audio');
          expect(const [96000, 88200, 64000, 48000, 44100, 32000][
              (a[o + 2] >> 2) & 0xf], hz);
          o += ((a[o + 3] & 3) << 11) | (a[o + 4] << 3) | (a[o + 5] >> 5);
          audio++;
        }
        expect(audio, tramas);
        final sonido = tramas * 1024 / hz;
        expect(sonido, closeTo(p.principal.duracion, 0.0005),
            reason: 'sonido ${sonido}s, vídeo ${p.principal.duracion}s');
      }
    });

    test('caudal alto: con relleno sale a los Mbps pedidos, y lo que no es '
        'relleno es el clip', () {
      final p = Programa.p720(mbps: 16);
      expect(p.mbps, closeTo(16, 0.5));
      final segundo = p.indiceEn(1.0) * 188 * 8 / 1e6;
      expect(segundo, closeTo(16, 2.5), reason: 'Mbps en el primer segundo');
      final b = p.bytes(0, (p.relleno + 1) * 50);
      final sin = Programa.p720().bytes(0, 50);
      for (var i = 0; i < 50; i++) {
        final at = i * (p.relleno + 1) * 188;
        expect(Uint8List.sublistView(b, at, at + 188),
            Uint8List.sublistView(sin, i * 188, (i + 1) * 188));
        expect(((b[at + 188 + 1] & 0x1f) << 8) | b[at + 188 + 2], 0x1fff);
      }
    });

    test('cambio de resolución a mitad: el reloj sigue y lo que viene después '
        'es el otro clip', () {
      final p = Programa.cambiaA1080i(5);
      final corte = p.indiceEn(5);
      final antes = p.bytes(0, corte), despues = p.bytes(corte, corte + 40);
      expect(_segundos(antes), closeTo(5, 0.2));
      expect(antes.sublist(0, 188 * 20), Programa.p720().bytes(0, 20));
      final ultimo = _segundos(p.bytes(0, corte + 40));
      expect(ultimo, greaterThan(_segundos(antes)));
      expect(ultimo - _segundos(antes), lessThan(0.6));
      // El 1080i empieza por su principio (tablas y cuadro clave).
      final otro = Programa.i1080().bytes(0, 1);
      expect(despues.sublist(0, 3), otro.sublist(0, 3));
    });
  });

  group('los tirones', () {
    test('12 pausas por minuto, mediana 3,5 s, máxima 7 s; y siempre las '
        'mismas', () {
      final t = Tirones();
      final pausas = [...t.pausas]..sort();
      expect(pausas, hasLength(12));
      expect((pausas[5] + pausas[6]) / 2, closeTo(3.5, 0.2));
      expect(pausas.last, closeTo(7.0, 0.001));
      expect(Tirones().pausas, t.pausas);
      expect(Tirones(maxima: 7.7).pausas.reduce((a, b) => a > b ? a : b),
          closeTo(7.7, 0.001));
      var callado = 0;
      for (var ms = 0; ms < 60000; ms += 10) {
        if (t.enPausa(ms / 1000)) callado++;
      }
      expect(callado / 100,
          closeTo(pausas.fold<double>(0, (a, b) => a + b), 0.5));
    });
  });

  group('el servidor', () {
    late ProveedorSimulado p;
    tearDown(() => p.cierra());

    test('302 → 200 video/mp2t sin longitud; ráfaga del pasado y luego a '
        'tiempo real', () async {
      p = ProveedorSimulado(rafaga: 14);
      await p.abre();
      final salto = await _Cliente.abre(p.url(), sigue: false);
      expect(salto.respuesta.statusCode, 302);
      final destino = Uri.parse(salto.respuesta.headers.value('location')!);
      expect(destino.port, isNot(p.puerto), reason: 'a otro servidor');
      await salto.cierra();

      final c = await _Cliente.abre(p.url());
      expect(c.respuesta.statusCode, 200);
      expect(c.respuesta.headers.contentType!.mimeType, 'video/mp2t');
      expect(c.respuesta.contentLength, -1);
      // Con el reloj de aquí, no con ventanas fijas: lo recibido son los 14 s
      // de ráfaga y lo emitido desde que conectó, tarde lo que tarde la
      // máquina.
      final reloj = Stopwatch()..start();
      await _espera(1);
      final pasado = reloj.elapsedMilliseconds / 1000;
      final enRafaga = _segundos(c.bytes);
      expect(enRafaga, inInclusiveRange(13, 15 + pasado),
          reason: 'ráfaga de 14 s');
      await _espera(2.5);
      final luego = reloj.elapsedMilliseconds / 1000;
      final despues = _segundos(c.bytes);
      expect(despues - enRafaga, inInclusiveRange(1.0, luego - pasado + 1.5),
          reason: 'a tiempo real');
      expect(despues, lessThan(15 + luego), reason: 'nunca por delante');
      expect(c.fin.isCompleted, isFalse, reason: 'no se acaba');
      expect(p.saltos, 2);
      expect(p.conexiones, 1);
      expect(p.maxPorMinuto, 2,
          reason: 'la que murió en el 302 también le llegó al proveedor');
      await c.cierra();
    });

    test('al reconectar REPITE lo que ya había mandado', () async {
      p = ProveedorSimulado(rafaga: 10, redirige: false);
      await p.abre();
      final a = await _Cliente.abre(p.url());
      await _espera(2);
      final visto = a.bytes;
      await a.cierra();
      final b = await _Cliente.abre(p.url());
      await _espera(0.5);
      final otra = b.bytes;
      await b.cierra();
      // El principio de la segunda está, byte a byte, dentro de la primera.
      final cabeza = otra.sublist(0, 188 * 8);
      var donde = -1;
      for (var i = 0; i + cabeza.length <= visto.length && donde < 0; i += 188) {
        var igual = true;
        for (var j = 0; j < cabeza.length && igual; j++) {
          igual = visto[i + j] == cabeza[j];
        }
        if (igual) donde = i;
      }
      expect(donde, greaterThan(0));
      final repetido = _segundos(Uint8List.sublistView(visto, donde));
      expect(repetido, inInclusiveRange(7, 10.5),
          reason: 'segundos ya enviados que vuelve a mandar');
    });

    test('rechaza la 4.ª conexión a la vez, y cuenta el máximo y las que '
        'llegan por minuto', () async {
      p = ProveedorSimulado();
      await p.abre();
      final tres = [
        for (var i = 0; i < 3; i++) await _Cliente.abre(p.url('$i'))
      ];
      expect(tres.map((c) => c.respuesta.statusCode), [200, 200, 200]);
      final cuarta = await _Cliente.abre(p.url('4'));
      expect(cuarta.respuesta.statusCode, 403);
      await cuarta.cierra();
      expect((p.aLaVez, p.maxALaVez, p.rechazadas), (3, 3, 1));
      await tres.first.cierra();
      for (var i = 0; i < 50 && p.aLaVez == 3; i++) {
        await _espera(0.02);
      }
      expect(p.aLaVez, 2, reason: 'se entera de que el cliente se fue');
      final otra = await _Cliente.abre(p.url('5'));
      expect(otra.respuesta.statusCode, 200);
      expect(p.maxALaVez, 3);
      expect(p.conexiones, 4);
      expect(p.maxPorMinuto, 5);
      expect(p.resumen()['max_por_minuto'], 5);
      expect(p.porCanal['0'], 1);
      for (final c in [...tres.skip(1), otra]) {
        await c.cierra();
      }
    });

    test('corte limpio: el flujo se acaba sin error; RST: con error',
        () async {
      p = ProveedorSimulado(redirige: false);
      await p.abre();
      final limpio = await _Cliente.abre(p.url());
      await _espera(0.3);
      p.corta();
      await limpio.fin.future.timeout(const Duration(seconds: 3));
      expect(limpio.error, isNull);
      expect(limpio.bytes.length % 188, 0);

      // Con un enchufe a pelo: el cliente HTTP de Dart se calla el RST cuando
      // la respuesta no lleva longitud (lo da por un final normal).
      final bravo = await Socket.connect('127.0.0.1', p.puerto);
      bravo.done.catchError((_) {}).ignore();
      Object? error;
      var recibido = 0;
      final fin = Completer<void>();
      bravo.listen((d) => recibido += d.length,
          onError: (Object e) => error = e, onDone: fin.complete);
      bravo.write('GET ${Uri.parse(p.url()).path} HTTP/1.1\r\n'
          'Host: 127.0.0.1\r\n\r\n');
      await _espera(0.3);
      expect(recibido, greaterThan(188));
      p.corta(rst: true);
      await fin.future.timeout(const Duration(seconds: 3));
      expect(error, isA<SocketException>(), reason: 'connection reset by peer');
      bravo.destroy();
      expect((p.cortesLimpios, p.cortesRst, p.aLaVez), (1, 1, 0));
    });

    test('parón silencioso: la conexión sigue abierta y no llega nada; una '
        'nueva sí recibe. Parón general: ninguna', () async {
      p = ProveedorSimulado(redirige: false, rafaga: 2);
      await p.abre();
      final a = await _Cliente.abre(p.url());
      await _espera(0.5);
      final alCallar = p.segundos;
      p.enmudece(6);
      await _espera(0.3);
      final antes = a.bytes.length;
      final b = await _Cliente.abre(p.url());
      await _espera(1.5);
      if (p.segundos < alCallar + 5.5) {
        expect(a.bytes.length, antes, reason: 'muda');
      }
      expect(a.fin.isCompleted, isFalse, reason: 'y abierta');
      expect(b.bytes.length, greaterThan(0));
      for (var i = 0; i < 150 && a.bytes.length == antes; i++) {
        await _espera(0.1);
      }
      expect(a.bytes.length, greaterThan(antes), reason: 'vuelve sola');
      expect(p.segundos, greaterThan(alCallar + 5.5),
          reason: 'y no antes de tiempo');

      p.mudo = true;
      await _espera(0.2);
      final (na, nb) = (a.bytes.length, b.bytes.length);
      final c = await _Cliente.abre(p.url());
      await _espera(1);
      expect((a.bytes.length, b.bytes.length, c.bytes.length), (na, nb, 0));
      expect(c.respuesta.statusCode, 200, reason: 'cabeceras y nada más');
      p.mudo = false;
      await _espera(0.5);
      expect(c.bytes.length, greaterThan(0));
      for (final x in [a, b, c]) {
        await x.cierra();
      }
    });

    test('página en vez del canal (200 text/html), y estados de error',
        () async {
      p = ProveedorSimulado();
      await p.abre();
      p.pagina = true;
      final web = await _Cliente.abre(p.url());
      await web.fin.future;
      expect(web.respuesta.statusCode, 200);
      expect(web.respuesta.headers.contentType!.mimeType, 'text/html');
      expect(String.fromCharCodes(web.bytes), contains('<html>'));
      p.pagina = false;
      for (final estado in [401, 403, 404, 500, 503]) {
        p.estado = estado;
        final c = await _Cliente.abre(p.url());
        expect(c.respuesta.statusCode, estado);
        await c.cierra();
      }
      p.estado = null;
      final bien = await _Cliente.abre(p.url());
      expect(bien.respuesta.statusCode, 200);
      expect(bien.respuesta.headers.contentType!.mimeType, 'video/mp2t');
      await bien.cierra();
      expect((p.paginas, p.estados, p.conexiones), (1, 5, 1));
      expect(p.porEstado[401], 1);
    });

    test('errores en la entrada: el estado y la página se contestan sin 302',
        () async {
      p = ProveedorSimulado(erroresEnLaEntrada: true);
      await p.abre();
      p.estado = 401;
      final no = await _Cliente.abre(p.url(), sigue: false);
      expect(no.respuesta.statusCode, 401);
      await no.cierra();
      p.estado = null;
      p.pagina = true;
      final web = await _Cliente.abre(p.url(), sigue: false);
      expect(web.respuesta.statusCode, 200);
      expect(web.respuesta.headers.contentType!.mimeType, 'text/html');
      await web.cierra();
      p.pagina = false;
      final bien = await _Cliente.abre(p.url(), sigue: false);
      expect(bien.respuesta.statusCode, 302, reason: 'sano, vuelve al 302');
      await bien.cierra();
      expect((p.saltos, p.estados, p.paginas, p.maxPorMinuto), (1, 1, 1, 3));
    });

    test('retiene la plaza al cerrar: la cuenta sigue llena un rato, como en '
        'un panel de verdad', () async {
      p = ProveedorSimulado(maxConexiones: 1, retienePlaza: 3);
      await p.abre();
      final a = await _Cliente.abre(p.url());
      expect(a.respuesta.statusCode, 200);
      await a.cierra();
      for (var i = 0; i < 50 && p.aLaVez == 1; i++) {
        await _espera(0.02);
      }
      final alCerrar = p.segundos;
      expect(p.aLaVez, 0);
      final pronto = await _Cliente.abre(p.url());
      if (p.segundos < alCerrar + 2.5) {
        expect(pronto.respuesta.statusCode, 403, reason: 'aún no ha soltado');
        expect(p.rechazadas, 1);
      }
      await pronto.cierra();
      for (var i = 0; i < 100 && p.plazas > 0; i++) {
        await _espera(0.1);
      }
      expect(p.plazas, 0);
      expect(p.segundos, greaterThan(alCerrar + 2.5));
      final luego = await _Cliente.abre(p.url());
      expect(luego.respuesta.statusCode, 200);
      await luego.cierra();
      expect((p.maxALaVez, p.maxPlazas), (1, 1));
    });

    test('entrega a tirones: calla con la conexión abierta y al volver manda '
        'lo atrasado', () async {
      p = ProveedorSimulado(
          redirige: false,
          rafaga: 1,
          tirones: Tirones(porMinuto: 30, mediana: 1.2, maxima: 1.6));
      await p.abre();
      final c = await _Cliente.abre(p.url());
      await _espera(5);
      var huecos = 0;
      for (var i = 1; i < c.llegadas.length; i++) {
        if (c.llegadas[i].$1 - c.llegadas[i - 1].$1 >= 500) huecos++;
      }
      expect(huecos, greaterThanOrEqualTo(2));
      expect(_segundos(c.bytes), inInclusiveRange(2.5, 9.5),
          reason: 'no pierde nada: al final va al día');
      await c.cierra();
    });
  });
}
