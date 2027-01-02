// R4: un canal HLS (lista + trozos MPEG-TS) por el relevo, que hace de
// cliente y entrega el flujo seguido de siempre. Apagado de fábrica.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/hls_playlist.dart';
import 'package:rensi_iptv/playback/live_relay/hls_source.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

const _video = 0x100, _pmt = 0x1000;

/// Fotogramas por trozo (2 s a 25 por segundo).
const _porTrozo = 50;

Uint8List _paquete(int pid, int cc, int serie,
    {bool inicio = false, int? pcr, bool clave = false}) {
  final p = Uint8List(188)..fillRange(0, 188, 0xff);
  p[0] = 0x47;
  p[1] = (inicio ? 0x40 : 0) | (pid >> 8);
  p[2] = pid & 0xff;
  var at = 4;
  if (pcr != null) {
    p[3] = 0x30 | (cc & 0xf);
    p[4] = 7;
    p[5] = 0x10 | (clave ? 0x40 : 0);
    p[6] = (pcr >> 25) & 0xff;
    p[7] = (pcr >> 17) & 0xff;
    p[8] = (pcr >> 9) & 0xff;
    p[9] = (pcr >> 1) & 0xff;
    p[10] = (pcr & 1) << 7;
    p[11] = 0;
    at = 12;
  } else {
    p[3] = 0x10 | (cc & 0xf);
  }
  ByteData.sublistView(p).setUint32(at, serie);
  for (var i = at + 4; i < 188; i++) {
    p[i] = (serie * 31 + i) & 0xff;
  }
  return p;
}

Uint8List _tabla(int pid, int cc) {
  final p = Uint8List(188)..fillRange(0, 188, 0xff);
  p.setAll(0, [0x47, 0x40 | (pid >> 8), pid & 0xff, 0x10 | (cc & 0xf), 0]);
  if (pid == 0) {
    p.setAll(5, [
      0, 0xb0, 13, 0, 1, 0xc1, 0, 0, 0, 1, 0xe0 | (_pmt >> 8), _pmt & 0xff, //
      1, 2, 3, 4
    ]);
  } else {
    p.setAll(5, [
      2, 0xb0, 18, 0, 1, 0xc1, 0, 0, 0xe0 | (_video >> 8), _video & 0xff, //
      0xf0, 0, 0x1b, 0xe0 | (_video >> 8), _video & 0xff, 0xf0, 0, 9, 9, 9, 9
    ]);
  }
  return p;
}

/// El fotograma [f] de un flujo continuo (8 paquetes de vídeo).
Uint8List _fotograma(int f) {
  final out = BytesBuilder();
  if (f % 10 == 0) {
    out
      ..add(_tabla(0, f ~/ 10))
      ..add(_tabla(_pmt, f ~/ 10));
  }
  for (var k = 0; k < 8; k++) {
    out.add(_paquete(_video, f * 8 + k, f * 8 + k,
        inicio: k == 0, pcr: k == 0 ? f * 3600 : null, clave: k == 0 && f % 25 == 0));
  }
  return out.toBytes();
}

/// El trozo [seq] de un canal HLS: tablas y sus fotogramas, empezando por una
/// imagen completa. [ccDeCero]: sus contadores empiezan de cero (como hacen
/// muchos empaquetadores). [salto]: fotogramas que se le suman (otro reloj).
Uint8List _trozo(int seq, {bool ccDeCero = true, int salto = 0}) {
  final out = BytesBuilder()
    ..add(_tabla(0, ccDeCero ? 0 : seq))
    ..add(_tabla(_pmt, ccDeCero ? 0 : seq));
  for (var i = 0; i < _porTrozo; i++) {
    final f = seq * _porTrozo + i + salto;
    for (var k = 0; k < 8; k++) {
      out.add(_paquete(_video, ccDeCero ? i * 8 + k : f * 8 + k, f * 8 + k,
          inicio: k == 0,
          pcr: k == 0 ? f * 3600 : null,
          clave: k == 0 && i % 25 == 0));
    }
  }
  return out.toBytes();
}

/// Un proveedor HLS: publica un trozo cada [objetivo] segundos y enseña los
/// últimos [ventana] en la lista.
class _Hls {
  int objetivo = 2, ventana = 5, ultimo = 10;
  bool anda = true, ccDeCero = true;

  /// Contesta una lista maestra con varias calidades.
  bool maestra = false, audioAparte = false, soloGrande = false;

  /// Líneas de más en la lista de medios, o la lista entera.
  List<String> extra = [];
  String? cuerpo;

  /// Delante de estos trozos va `EXT-X-DISCONTINUITY`; desde [saltaEn], otro
  /// reloj.
  final discontinuidad = <int>{};
  int saltaEn = 1 << 30;

  /// Cuántas veces se niega (404) cada trozo; cuál se corta a medias (una
  /// vez); los trozos no son MPEG-TS.
  final niega = <int, int>{};
  int cortaEn = -1;
  bool basura = false;

  int estadoLista = HttpStatus.ok;

  /// La lista redirige a otra ruta (con testigo), y los trozos piden la
  /// galleta que da la lista (o, con [galletaEnSalto], la redirección).
  bool redirige = false, exigeGalleta = false, galletaEnSalto = false;

  /// Cada trozo redirige a esta dirección.
  String? trozoRedirige;

  /// Las listas, desde ahora, se sirven a goteo: una línea por segundo.
  bool gotea = false;

  int listas = 0, trozos = 0, vivas = 0, maxVivas = 0, sinGalleta = 0;
  final pedidos = <int>[], cuandoLista = <int>[], variantes = <String>[];
  final reloj = Stopwatch()..start();
  late final HttpServer server;
  Timer? _publica;

  String _medios() =>
      cuerpo ??
      [
        '#EXTM3U',
        '#EXT-X-VERSION:3',
        '#EXT-X-TARGETDURATION:$objetivo',
        '#EXT-X-MEDIA-SEQUENCE:${ultimo - ventana + 1}',
        ...extra,
        for (var s = ultimo - ventana + 1; s <= ultimo; s++) ...[
          if (discontinuidad.contains(s)) '#EXT-X-DISCONTINUITY',
          '#EXTINF:$objetivo.0,',
          't$s.ts',
        ],
        '',
      ].join('\n');

  String _maestra() => [
        '#EXTM3U',
        if (audioAparte)
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="x",URI="audio.m3u8"',
        '#EXT-X-STREAM-INF:BANDWIDTH=18000000,RESOLUTION=3840x2160,'
            'CODECS="hvc1.2.4.L153.B0,mp4a.40.2"',
        '/v/2160/lista.m3u8',
        if (!soloGrande) ...[
          '#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720,'
              'CODECS="avc1.64001f,mp4a.40.2"${audioAparte ? ',AUDIO="a"' : ''}',
          '/v/720/lista.m3u8',
          '#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,'
              'CODECS="avc1.640028,mp4a.40.2"${audioAparte ? ',AUDIO="a"' : ''}',
          '/v/1080/lista.m3u8',
        ],
        '',
      ].join('\n');

  Future<void> abre() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _publica = Timer.periodic(Duration(seconds: objetivo), (_) {
      if (anda) ultimo++;
    });
    server.listen((r) async {
      vivas++;
      if (vivas > maxVivas) maxVivas = vivas;
      _contadas.add(r);
      try {
        await _sirve(r);
      } catch (_) {
      } finally {
        if (_contadas.remove(r)) vivas--;
      }
    });
  }

  final _contadas = <HttpRequest>{};

  /// Una petición cuenta desde que llega hasta justo antes de entregar lo
  /// último: así dos seguidas nunca se pisan por cómo se cuenta (el otro lado
  /// no puede pedir la siguiente sin haberlo recibido todo), y dos a la vez
  /// sí.
  Future<void> _acaba(HttpRequest r, [List<int> ultimo = const []]) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (_contadas.remove(r)) vivas--;
    r.response.add(ultimo);
    await r.response.close();
  }

  Future<void> cierra() async {
    _publica?.cancel();
    await server.close(force: true);
  }

  Future<void> _lista(HttpRequest r, String texto) async {
    r.response.headers.contentType =
        ContentType('application', 'vnd.apple.mpegurl');
    if (exigeGalleta && !galletaEnSalto) {
      r.response.headers.add('set-cookie', 'galleta=si; Path=/');
    }
    if (gotea) {
      r.response.bufferOutput = false;
      if (_contadas.remove(r)) vivas--;
      try {
        r.response.write('#EXTM3U\n');
        for (var i = 0; i < 40; i++) {
          r.response.write('# gota $i\n');
          await r.response.flush();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      } catch (_) {}
      return r.response.close().catchError((_) {});
    }
    await _acaba(r, texto.codeUnits);
  }

  Future<void> _sirve(HttpRequest r) async {
    final path = r.uri.path;
    final t = RegExp(r'/t(\d+)\.ts$').firstMatch(path);
    if (t == null) {
      listas++;
      cuandoLista.add(reloj.elapsedMilliseconds);
      if (estadoLista != HttpStatus.ok) {
        r.response.statusCode = estadoLista;
        return _acaba(r);
      }
      if (path.startsWith('/u/p/')) {
        if (redirige) {
          r.response.statusCode = HttpStatus.found;
          if (galletaEnSalto) {
            r.response.headers.add('set-cookie', 'galleta=si; Path=/');
          }
          r.response.headers.set(HttpHeaders.locationHeader,
              '/r/ficha-secreta/lista.m3u8?token=abc123');
          return _acaba(r);
        }
        return _lista(r, maestra ? _maestra() : _medios());
      }
      if (path.startsWith('/v/')) variantes.add(path.split('/')[2]);
      return _lista(r, _medios());
    }
    final seq = int.parse(t[1]!);
    trozos++;
    pedidos.add(seq);
    if (exigeGalleta &&
        !(r.headers.value(HttpHeaders.cookieHeader) ?? '')
            .contains('galleta=si')) {
      sinGalleta++;
      r.response.statusCode = HttpStatus.forbidden;
      return _acaba(r);
    }
    if (trozoRedirige case final destino?) {
      r.response.statusCode = HttpStatus.found;
      r.response.headers.set(HttpHeaders.locationHeader, destino);
      return _acaba(r);
    }
    if ((niega[seq] ?? 0) > 0) {
      niega[seq] = niega[seq]! - 1;
      r.response.statusCode = HttpStatus.notFound;
      return _acaba(r);
    }
    final datos = basura
        ? Uint8List.fromList(List.filled(4000, 0x41))
        : _trozo(seq,
            ccDeCero: ccDeCero, salto: seq >= saltaEn ? 100000 : 0);
    if (seq == cortaEn) {
      // Dice que lo manda entero y corta a la mitad.
      cortaEn = -1;
      final s = await r.response.detachSocket(writeHeaders: false);
      s.add('HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\n'
              'Content-Length: ${datos.length}\r\n\r\n'
          .codeUnits);
      s.add(Uint8List.sublistView(datos, 0, datos.length ~/ 2 + 77));
      await s.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      s.destroy();
      return;
    }
    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.contentLength = datos.length;
    final medio = datos.length ~/ 2;
    r.response.add(Uint8List.sublistView(datos, 0, medio));
    await r.response.flush();
    await _acaba(r, Uint8List.sublistView(datos, medio));
  }

  String canal(String n) => 'http://127.0.0.1:${server.port}/u/p/$n';
}

/// Un reproductor: lee lo que le den.
class _Oyente {
  bool cerrado = false;
  int? estado;
  String? destino;
  final todo = BytesBuilder();
  HttpClient? _c;

  Future<void> abre(String url) async {
    final c = _c = HttpClient();
    final pide = await c.getUrl(Uri.parse(url));
    pide.followRedirects = false;
    final r = await pide.close();
    estado = r.statusCode;
    destino = r.headers.value(HttpHeaders.locationHeader);
    r.listen(todo.add,
        onError: (_) => cerrado = true, onDone: () => cerrado = true);
  }

  /// Lo recibido, sin los paquetes de relleno que pone el relevo.
  Uint8List get ts => _sinRelleno(todo.toBytes());

  void cierra() => _c?.close(force: true);
}

Uint8List _sinRelleno(Uint8List ts) {
  final out = BytesBuilder();
  for (var i = 0; i + 188 <= ts.length; i += 188) {
    if (ts[i + 1] == 0x1f && ts[i + 2] == 0xff) continue;
    out.add(Uint8List.sublistView(ts, i, i + 188));
  }
  return out.toBytes();
}

Future<void> _hasta(bool Function() listo, [int segundos = 15]) async {
  final reloj = Stopwatch()..start();
  while (!listo() && reloj.elapsed.inSeconds < segundos) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(listo(), isTrue);
}

int _pid(Uint8List ts, int i) => ((ts[i + 1] & 0x1f) << 8) | ts[i + 2];

/// Saltos (de contador, de serie, de reloj) en el vídeo de [ts], y el número
/// de serie del primer paquete.
({int cc, int serie, int pcr, int video, int primera}) _saltos(Uint8List ts) {
  int? cc, serie, pcr;
  var saltosCc = 0, saltosSerie = 0, saltosPcr = 0, video = 0, primera = -1;
  for (var i = 0; i + 188 <= ts.length; i += 188) {
    expect(ts[i], 0x47);
    if (_pid(ts, i) != _video) continue;
    video++;
    final c = ts[i + 3] & 0xf;
    if (cc != null && c != (cc + 1) & 0xf) saltosCc++;
    cc = c;
    final conPcr = ts[i + 3] & 0x20 != 0;
    final s = ByteData.sublistView(ts, i, i + 188).getUint32(conPcr ? 12 : 4);
    if (serie != null && s != serie + 1) saltosSerie++;
    serie = s;
    if (primera < 0) primera = s;
    if (conPcr) {
      final v = (ts[i + 6] << 25) |
          (ts[i + 7] << 17) |
          (ts[i + 8] << 9) |
          (ts[i + 9] << 1) |
          (ts[i + 10] >> 7);
      if (pcr != null && v != (pcr + 3600) & 0x1ffffffff) saltosPcr++;
      pcr = v;
    }
  }
  return (
    cc: saltosCc,
    serie: saltosSerie,
    pcr: saltosPcr,
    video: video,
    primera: primera
  );
}

void main() {
  group('la lista HLS, leída', () {
    const limites = (maxHeight: 1080, hevc: false, maxBandwidth: 0);
    HlsPlaylist maestra(List<String> lineas) =>
        HlsPlaylist.parse(['#EXTM3U', ...lineas].join('\n'));

    test('de varias calidades toca la de más ancho de banda con la que el '
        'aparato puede, no la mayor', () {
      final lista = maestra([
        '#EXT-X-STREAM-INF:BANDWIDTH=18000000,RESOLUTION=3840x2160,CODECS="avc1.640033"',
        'a',
        '#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=1920x1080,CODECS="hvc1.1.6.L120"',
        'b',
        '#EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"',
        'c',
        '#EXT-X-STREAM-INF:BANDWIDTH=7000000,RESOLUTION=1920x1080,CODECS="av01.0.08M.08"',
        'd',
        '#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720',
        'e',
      ]);
      expect(lista.isMaster, isTrue);
      expect(lista.pick(limites).variant!.uri, 'c');
      // El aparato declara HEVC: la de 1080 en HEVC lleva más.
      expect(
          lista.pick((maxHeight: 1080, hevc: true, maxBandwidth: 0)).variant!.uri,
          'b');
      // Declara 4K.
      expect(
          lista.pick((maxHeight: 2160, hevc: false, maxBandwidth: 0)).variant!.uri,
          'a');
      // Hay preferencia de calidad (un tope de ancho de banda).
      expect(
          lista
              .pick((maxHeight: 2160, hevc: true, maxBandwidth: 3000000))
              .variant!
              .uri,
          'e');
      // Nunca un vídeo que no sea H.264 o HEVC.
      expect(
          maestra(['#EXT-X-STREAM-INF:BANDWIDTH=1,CODECS="av01.0.08M.08"', 'x'])
              .pick(limites)
              .why,
          'sin_variante');
    });

    test('una calidad que no dice su tamaño ni su códec vale', () {
      final lista = maestra(['#EXT-X-STREAM-INF:BANDWIDTH=800000', 'x.m3u8']);
      expect(lista.pick(limites).variant!.uri, 'x.m3u8');
    });

    test('la lista de medios: orden, duración, objetivo y discontinuidades',
        () {
      final lista = HlsPlaylist.parse([
        '\ufeff#EXTM3U',
        '#EXT-X-TARGETDURATION:6',
        '#EXT-X-MEDIA-SEQUENCE:40',
        '# un comentario',
        '#EXTINF:5.96,',
        'a.ts?t=1',
        '#EXT-X-DISCONTINUITY',
        '#EXTINF:6,',
        'b.ts',
      ].join('\r\n'));
      expect(lista.unsupported, isNull);
      expect(lista.targetMs, 6000);
      expect([for (final s in lista.segments) (s.seq, s.uri, s.ms, s.discontinuity)],
          [(40, 'a.ts?t=1', 5960, false), (41, 'b.ts', 6000, true)]);
    });

    test('lo que no es una lista', () {
      expect(HlsPlaylist.parse('<html>').unsupported, 'ilegible');
      expect(HlsPlaylist.looksLike('text/html', '<html>'.codeUnits), isFalse);
      expect(HlsPlaylist.looksLike('text/plain', '#EXTM3U\n'.codeUnits), isTrue);
      expect(
          HlsPlaylist.looksLike('application/x-mpegURL', const []), isTrue);
    });
  });

  group('a dónde puede ir el cliente HLS y con qué galletas', () {
    HlsSource fuente(String url) => HlsSource(
          url: Uri.parse(url),
          client: HttpClient.new,
          net: HlsNet(),
          note: (_, __) {},
          limits: (maxHeight: 1080, hevc: false, maxBandwidth: 0),
          isTs: (_) => true,
        );

    /// Una red cuyo origen es de la clase [origen], que apunta a qué
    /// direcciones llega a intentar conectarse (sin conectarse a nada).
    (HlsNet, List<String>) red(int origen) {
      final intentos = <String>[];
      final net = HlsNet(dial: (a, _) async {
        intentos.add(a.address);
        throw const SocketException('prueba');
      })
        ..origin = origen;
      return (net, intentos);
    }

    /// ¿Llega a intentar conectarse a [destino]?
    Future<bool> va((HlsNet, List<String>) r, String destino) async {
      r.$2.clear();
      try {
        final tarea = await r.$1.connect(Uri.parse(destino), null, null);
        await tarea.socket;
      } catch (_) {}
      return r.$2.isNotEmpty;
    }

    test('de qué red es cada dirección (IPv4 e IPv6)', () {
      int red(String ip) => HlsNet.netOf(InternetAddress(ip));
      expect([red('192.0.2.7'), red('2001:db8::1')], [0, 0]);
      expect([red('127.0.0.1'), red('127.9.9.9'), red('0.0.0.0'), red('::1'),
        red('::'), red('::ffff:127.0.0.1')], everyElement(1));
      expect([red('169.254.169.254'), red('fe80::1')], everyElement(2));
      expect([red('10.0.0.2'), red('172.20.1.9'),
        red('192.168.1.1'), red('100.70.1.2'), red('fd00::1'),
        red('::ffff:10.0.0.2')], everyElement(3));
      expect([red('172.32.0.1'), red('100.128.0.1'), red('192.169.0.1')],
          everyElement(0));
      // Una IPv4 de dentro metida en una IPv6: NAT64, 6to4 y la compatible.
      expect([red('64:ff9b::7f00:1'), red('2002:7f00:1::1'), red('::127.0.0.1')],
          everyElement(1));
      expect([red('64:ff9b::a9fe:a9fe'), red('2002:a9fe:a9fe::1')],
          everyElement(2));
      expect([red('64:ff9b::a00:2'), red('2002:c0a8:101::1'), red('::10.0.0.2'),
        red('2002:a00:2::')], everyElement(3));
      // Con una IPv4 de fuera dentro, de fuera.
      expect([red('64:ff9b::c000:207'), red('2002:c000:207::1'),
        red('::192.0.2.7')], everyElement(0));
    });

    test('con varias direcciones: IPv4 primero, y una que no contesta no se '
        'come el plazo (1,5 s y a la siguiente)', () async {
      final servidor = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(servidor.close);
      servidor.listen((s) => s.destroy());
      final marcadas = <String>[];
      final net = HlsNet(
        resolve: (_) async => [
          InternetAddress('2001:db8::1'),
          InternetAddress('192.0.2.7'), // no contesta
          InternetAddress('192.0.2.8'),
        ],
        dial: (address, port) {
          marcadas.add(address.address);
          if (address.address == '192.0.2.7') {
            return Completer<Socket>().future; // se queda colgada
          }
          return Socket.connect(InternetAddress.loopbackIPv4, servidor.port);
        },
      );
      final reloj = Stopwatch()..start();
      final tarea = await net.connect(
          Uri.parse('http://canal.example/lista.m3u8'), null, null);
      (await tarea.socket).destroy();
      expect(marcadas, ['192.0.2.7', '192.0.2.8'],
          reason: 'IPv4 primero; la IPv6 ni hace falta');
      expect(reloj.elapsedMilliseconds, inInclusiveRange(1400, 2500));
    });

    test('si falla el TLS no queda abierto el enchufe en claro', () async {
      final servidor = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(servidor.close);
      final cerrados = Completer<void>();
      servidor.listen((s) {
        // No habla TLS: contesta basura.
        s.add('no soy TLS\r\n'.codeUnits);
        s.listen((_) {}, onDone: () {
          if (!cerrados.isCompleted) cerrados.complete();
          s.destroy();
        }, onError: (_) {});
      });
      final net = HlsNet(
        resolve: (_) async => [InternetAddress.loopbackIPv4],
        dial: (_, __) =>
            Socket.connect(InternetAddress.loopbackIPv4, servidor.port),
      );
      Object? fallo;
      try {
        await (await net.connect(
                Uri.parse('https://canal.example/lista.m3u8'), null, null))
            .socket;
      } catch (e) {
        fallo = e;
      }
      expect(fallo, isNotNull);
      await cerrados.future.timeout(const Duration(seconds: 5));
    });

    test('una lista de fuera no lleva a este aparato ni a una red privada',
        () async {
      final f = red(0);
      expect(await va(f, 'http://192.0.2.99/t.ts'), isTrue);
      expect(await va(f, 'https://192.0.2.99/t.ts'), isTrue);
      for (final dentro in [
        'http://127.0.0.1/t.ts',
        'http://localhost/t.ts',
        'http://[::1]/t.ts',
        'http://[::ffff:127.0.0.1]/t.ts',
        'http://0.0.0.0/t.ts',
        'http://169.254.169.254/t.ts',
        'http://[fe80::1]/t.ts',
        'http://10.0.0.2/t.ts',
        'http://172.20.1.9/t.ts',
        'http://192.168.1.1/t.ts',
        'http://100.70.1.2/t.ts',
        'http://[fd00::1]/t.ts',
      ]) {
        expect(await va(f, dentro), isFalse, reason: dentro);
        expect(f.$1.blocked, isTrue);
      }
      for (final otro in ['file:///etc/hosts', 'ftp://192.0.2.99/t.ts']) {
        expect(await va(f, otro), isFalse, reason: otro);
      }
    });

    test('con el servidor en casa, a esa misma clase de red sí; a otra no',
        () async {
      final casa = red(3);
      expect(await va(casa, 'http://192.168.1.9/t.ts'), isTrue);
      expect(await va(casa, 'http://10.0.0.2/t.ts'), isTrue);
      expect(await va(casa, 'http://192.0.2.99/t.ts'), isTrue);
      expect(await va(casa, 'http://127.0.0.1/t.ts'), isFalse);
      expect(await va(casa, 'http://169.254.169.254/t.ts'), isFalse);
      final aqui = red(1);
      expect(await va(aqui, 'http://127.0.0.1:9090/t.ts'), isTrue);
      expect(await va(aqui, 'http://localhost/t.ts'), isTrue);
      expect(await va(aqui, 'http://192.168.1.9/t.ts'), isFalse);
    });

    test('la clase de red del origen se fija con la PRIMERA conexión de '
        'verdad y no se vuelve a preguntar: un DNS que contesta primero una '
        'dirección de fuera y luego una de casa no abre la puerta', () async {
      final servidor = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(servidor.close);
      servidor.listen((s) => s.destroy());
      var consultas = 0;
      final marcadas = <String>[];
      final net = HlsNet(
        // El mismo nombre: la 1.ª vez, de fuera; después, de dentro.
        resolve: (host) async => [
          InternetAddress(consultas++ == 0 ? '192.0.2.7' : '192.168.1.10')
        ],
        // Adonde diga que marca, la prueba contesta desde aquí.
        dial: (address, port) {
          marcadas.add(address.address);
          return Socket.connect(InternetAddress.loopbackIPv4, servidor.port);
        },
      );
      final canal = Uri.parse('http://canal.example/lista.m3u8');
      final primera = await net.connect(canal, null, null);
      (await primera.socket).destroy();
      expect(net.origin, 0, reason: 'de fuera, por adonde se conectó');
      expect(marcadas, ['192.0.2.7']);
      // El mismo servidor «pasa a ser» de casa, y un trozo apunta a casa.
      for (final luego in [
        'http://canal.example/t1.ts',
        'http://192.168.1.9/t1.ts',
        'http://otro.example/t1.ts',
      ]) {
        Object? fallo;
        try {
          await (await net.connect(Uri.parse(luego), null, null)).socket;
        } catch (e) {
          fallo = e;
        }
        expect(fallo, isA<SocketException>(), reason: luego);
      }
      expect(net.origin, 0, reason: 'no cambia');
      expect(net.blocked, isTrue);
      expect(marcadas, ['192.0.2.7'], reason: 'a las de dentro ni se marca');
    });

    test('las galletas vuelven solo a quien las puso; con Domain, a los '
        'subdominios del mismo dominio y nunca a otro', () {
      final f = fuente('http://tv.ejemplo.example/canal.m3u8');
      f.keepCookie('tv.ejemplo.example', 'a', '1');
      f.keepCookie('tv.ejemplo.example', 'b', '2', '.ejemplo.example');
      // De otro dominio: no se guarda. Tan ancho como un sufijo, o sin saber
      // cuál es su dominio: solo para quien la puso.
      f.keepCookie('tv.ejemplo.example', 'c', '3', 'otro.example');
      f.keepCookie('tv.ejemplo.example', 'd', '4', 'example');
      f.keepCookie('tv.ejemplo.co.uk', 'e', '5', 'co.uk');
      f.keepCookie('192.0.2.7', 'f', '6', '0.2.7');
      // Dominios cortos con sufijo de dos letras: a ojo no se sabe si
      // `abc.tv` es un dominio o un sufijo, así que no se ensancha.
      f.keepCookie('cdn.abc.tv', 'h', '8', 'abc.tv');
      f.keepCookie('x.yy.me', 'i', '9', '.yy.me');
      expect(f.cookiesFor('cdn.abc.tv'), 'h=8');
      expect(f.cookiesFor('otro.abc.tv'), '');
      expect(f.cookiesFor('abc.tv'), '');
      expect(f.cookiesFor('x.yy.me'), 'i=9');
      expect(f.cookiesFor('z.yy.me'), '');
      expect(f.cookiesFor('tv.ejemplo.co.uk'), 'e=5');
      expect(f.cookiesFor('otra.ejemplo.co.uk'), '');
      expect(f.cookiesFor('tv.ejemplo.example'), 'a=1; b=2; d=4');
      expect(f.cookiesFor('cdn.ejemplo.example'), 'b=2');
      expect(f.cookiesFor('ejemplo.example'), 'b=2');
      expect(f.cookiesFor('otro.example'), '');
      expect(f.cookiesFor('malejemplo.example'), '');
      expect(f.cookiesFor('example'), '');
      expect(f.cookiesFor('ejemplo.co.uk'), '');
      expect(f.cookiesFor('192.0.2.7'), 'f=6');
      f.keepCookie('192.0.2.7', 'g', '7');
      expect(f.cookiesFor('192.0.2.7'), 'f=6; g=7');
      expect(f.cookiesFor('192.0.2.8'), '');
      expect(HlsSource.registrable('a.b.ejemplo.co.uk'), 'ejemplo.co.uk');
      expect(HlsSource.registrable('a.ejemplo.example'), 'ejemplo.example');
      expect(HlsSource.registrable('192.0.2.7'), isNull);
    });

    test('un trozo que pasa del tope de tamaño se deja de bajar y se salta',
        () async {
      HttpOverrides.global = null;
      final p = _Hls();
      await p.abre();
      HlsSource.maxSegmentBytes = 30000; // cada trozo de prueba pesa más
      addTearDown(() async {
        HlsSource.maxSegmentBytes = 64 << 20;
        await p.cierra();
      });
      final cliente = HttpClient();
      addTearDown(() => cliente.close(force: true));
      final dicho = <Map<String, Object>>[];
      final url = Uri.parse(p.canal('canal.m3u8'));
      final f = HlsSource(
        url: url,
        client: () => cliente,
        net: HlsNet(),
        note: (e, d) {
          if (e == 'hls_fallo') dicho.add(d);
        },
        limits: (maxHeight: 1080, hevc: false, maxBandwidth: 0),
        isTs: (_) => true,
      );
      final texto = await (await (await cliente.getUrl(url)).close())
          .transform(const SystemEncoding().decoder)
          .join();
      final flujo = await f.start(texto, url);
      expect(flujo, isA<Stream<List<int>>>());
      var bytes = 0;
      await for (final d in flujo as Stream<List<int>>) {
        bytes += d.length;
      }
      // Como mucho, el tope más lo que ya había llegado de una lectura.
      expect(bytes, lessThan(_trozo(8).length));
      expect(bytes, lessThanOrEqualTo(30000 + 65536));
      expect(dicho, [
        {'que': 'trozo', 'estado': 'grande'}
      ]);
      expect(p.pedidos, [8], reason: 'no sigue bajando en esa sesión');
      // La sesión siguiente empieza por el trozo de después, y avisa del
      // hueco.
      final otra = await f.reopen();
      final primero = await (otra as Stream<List<int>>).first;
      expect(identical(primero, HlsSource.jumpGap), isTrue);
      f.close();
      expect(p.pedidos.contains(8) && p.pedidos.where((s) => s == 8).length == 1,
          isTrue);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('la calidad, según el aparato: HEVC solo si declara un '
        'decodificador por hardware; sin datos, 1080 y sin HEVC', () {
      addTearDown(() => LiveRelay.hlsHevc = false);
      expect((LiveRelay.hlsMaxHeight, LiveRelay.hlsHevc), (1080, false));
      expect(LiveRelay.applyDevice(null), isFalse);
      expect(LiveRelay.applyDevice(const DeviceVideoFacts()), isFalse);
      expect(
          LiveRelay.applyDevice(const DeviceVideoFacts(decoders: [
            VideoCodecInfo('a', 'video/avc', hardware: true),
            VideoCodecInfo('b', 'video/hevc', hardware: false),
          ])),
          isFalse,
          reason: 'HEVC solo por software no cuenta');
      expect(LiveRelay.hlsHevc, isFalse);
      expect(
          LiveRelay.applyDevice(const DeviceVideoFacts(decoders: [
            VideoCodecInfo('c', 'video/hevc', hardware: true),
          ])),
          isTrue);
      expect((LiveRelay.hlsMaxHeight, LiveRelay.hlsHevc), (1080, true));
    });
  });

  group('canal HLS por el relevo', () {
    late _Hls p;
    late List<(String, Map<String, Object>)> pasa;
    late Directory carpeta;
    List<Map<String, Object>> de(String evento) =>
        [for (final e in pasa) if (e.$1 == evento) e.$2];

    setUp(() async {
      HttpOverrides.global = null; // flutter_test contesta 400 a todo HttpClient
      LiveRelay.allowLoopback = true;
      LiveRelay.forced = true;
      LiveRelay.hls = true;
      pasa = [];
      LiveRelay.onEvent = (e, d) => pasa.add((e, d));
      await LiveRelay.ready();
      p = _Hls();
      await p.abre();
      carpeta = Directory.systemTemp.createTempSync('hls');
    });
    tearDown(() async {
      await LiveRelay.stop();
      LiveRelay.onEvent = null;
      LiveRelay.hls = false;
      LiveRelay.hlsMaxHeight = 1080;
      LiveRelay.hlsHevc = false;
      LiveRelay.hlsMaxBandwidth = 0;
      await p.cierra();
      LiveRelay.allowLoopback = false;
      LiveRelay.forced = null;
      carpeta.deleteSync(recursive: true);
    });

    test('llega como un flujo seguido: empieza tres trozos atrás, cada trozo '
        'se pide una vez, nunca hay dos peticiones a la vez, la lista no se '
        'pide más que cada TARGETDURATION y los contadores salen seguidos',
        () async {
      final url = p.canal('canal.m3u8');
      final local = LiveRelay.urlFor(url);
      expect(local, isNot(url));
      final o = _Oyente();
      await o.abre(local);
      expect(o.estado, 200);
      await _hasta(() => p.pedidos.length >= 6, 20);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final segundos = p.reloj.elapsedMilliseconds / 1000;
      o.cierra();
      expect(p.pedidos.take(3), [8, 9, 10], reason: 'tres desde el final');
      expect(p.pedidos, [for (var i = 0; i < p.pedidos.length; i++) 8 + i],
          reason: 'en orden y una vez cada uno');
      expect(p.maxVivas, 1, reason: 'nunca dos peticiones a la vez');
      for (var i = 1; i < p.cuandoLista.length; i++) {
        expect(p.cuandoLista[i] - p.cuandoLista[i - 1],
            greaterThanOrEqualTo(1950),
            reason: 'la lista, como mucho cada TARGETDURATION (2 s)');
      }
      // Por minuto: 30 listas y 30 trozos como mucho con trozos de 2 s.
      expect(p.listas, lessThanOrEqualTo(segundos / 2 + 1));
      final s = _saltos(o.ts);
      expect(s.primera, 8 * _porTrozo * 8);
      expect(s.video, greaterThanOrEqualTo(5 * _porTrozo * 8));
      expect((s.cc, s.serie, s.pcr), (0, 0, 0),
          reason: 'cada trozo trae sus contadores de cero: salen seguidos');
      expect(de('activo'), hasLength(1));
      expect(de('directo'), isEmpty);
      expect(de('corte'), isEmpty);
      expect(de('espera'), isEmpty, reason: 'entre trozos no es una espera');
      expect(de('pausa'), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('una dirección sin extensión que contesta una lista también',
        () async {
      final url = p.canal('canal');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      expect(o.estado, 200);
      await _hasta(() => p.pedidos.length >= 3);
      await _hasta(() => _saltos(o.ts).video >= 3 * _porTrozo * 8);
      o.cierra();
      // La lista que abre el canal vale: no se vuelve a pedir enseguida.
      for (var i = 1; i < p.cuandoLista.length; i++) {
        expect(p.cuandoLista[i] - p.cuandoLista[i - 1],
            greaterThanOrEqualTo(1950));
      }
      expect(p.maxVivas, 1);
    });

    test('con varias calidades pide solo la que toca: 1080 aunque haya 4K, '
        'y la 4K si el aparato la declara', () async {
      p.maestra = true;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('a.m3u8')));
      expect(o.estado, 200);
      await _hasta(() => p.pedidos.length >= 3);
      o.cierra();
      expect(p.variantes.toSet(), {'1080'});
      expect(de('hls').single, {'variantes': 3, 'alto': 1080, 'kbps': 6000});
      expect(p.maxVivas, 1);

      p.variantes.clear();
      LiveRelay.hlsMaxHeight = 2160;
      LiveRelay.hlsHevc = true;
      final o2 = _Oyente();
      await o2.abre(LiveRelay.urlFor(p.canal('b.m3u8')));
      await _hasta(() => p.variantes.isNotEmpty);
      o2.cierra();
      expect(p.variantes.toSet(), {'2160'});

      p.variantes.clear();
      LiveRelay.hlsMaxBandwidth = 3000000;
      final o3 = _Oyente();
      await o3.abre(LiveRelay.urlFor(p.canal('c.m3u8')));
      await _hasta(() => p.variantes.isNotEmpty);
      o3.cierra();
      expect(p.variantes.toSet(), {'720'}, reason: 'preferencia de calidad');
    });

    // Lo que el relevo no cubre lo abre el reproductor, como hoy: 302 a la
    // dirección de verdad y el aviso `directo` con su motivo.
    String lista(int objetivo, List<String> trozos) => [
          '#EXTM3U',
          '#EXT-X-TARGETDURATION:$objetivo',
          '#EXT-X-MEDIA-SEQUENCE:1',
          for (final t in trozos) ...['#EXTINF:$objetivo.0,', t],
          '',
        ].join('\n');
    final noCubierto = <(String, String, void Function(_Hls))>[
      ('fmp4', 'fmp4', (p) => p.extra = ['#EXT-X-MAP:URI="init.mp4"']),
      (
        'cifrado',
        'cifrado',
        (p) => p.extra = ['#EXT-X-KEY:METHOD=AES-128,URI="k.bin"']
      ),
      ('rangos', 'rangos', (p) => p.extra = ['#EXT-X-BYTERANGE:1000@0']),
      ('vod', 'vod', (p) => p.extra = ['#EXT-X-ENDLIST']),
      (
        'baja_latencia',
        'baja_latencia',
        (p) => p.extra = ['#EXT-X-PART-INF:PART-TARGET=0.5']
      ),
      (
        'audio_aparte',
        'audio_aparte',
        (p) => p
          ..maestra = true
          ..audioAparte = true
      ),
      (
        'sin_variante',
        'sin_variante',
        (p) => p
          ..maestra = true
          ..soloGrande = true
      ),
      ('sin_trozos', 'ilegible', (p) => p.cuerpo = '#EXTM3U\n#EXT-X-VERSION:3\n'),
      ('no_ts', 'no_ts', (p) => p.basura = true),
      // Una lista hostil no marca el ritmo: ni sin parar, ni casi nunca.
      ('objetivo_de_1_s', 'ilegible', (p) => p.cuerpo = lista(1, ['t1.ts'])),
      ('objetivo_de_45_s', 'ilegible', (p) => p.cuerpo = lista(45, ['t1.ts'])),
      (
        'demasiados_trozos',
        'ilegible',
        (p) => p.cuerpo = lista(2, [for (var i = 0; i < 2001; i++) 't$i.ts'])
      ),
      // Solo HTTP(S): nunca un archivo de este aparato.
      (
        'trozo_file',
        'ilegible',
        (p) => p.cuerpo = lista(2, ['file:///etc/hosts'])
      ),
    ];
    for (final (nombre, motivo, prepara) in noCubierto) {
      test('no cubierto ($nombre): lo abre el reproductor, con su aviso',
          () async {
        prepara(p);
        final url = p.canal('$nombre.m3u8');
        final local = LiveRelay.urlFor(url);
        expect(local, isNot(url));
        final o = _Oyente();
        await o.abre(local);
        expect(o.estado, HttpStatus.found);
        expect(o.destino, url);
        await _hasta(() => de('directo').isNotEmpty);
        expect(de('directo').single,
            {'motivo': 'hls_$motivo', 'canal': LiveRelay.channelKey(url)});
        expect(de('activo'), isEmpty);
        expect(p.maxVivas, 1);
        // El relevo ya no tiene nada abierto con el proveedor.
        await _hasta(() => p.vivas == 0);
        final antes = p.listas + p.trozos;
        await Future<void>.delayed(const Duration(milliseconds: 2500));
        expect(p.listas + p.trozos, antes, reason: 'no sigue pidiendo');
        // Y la próxima vez ni pasa por él.
        await _hasta(() => LiveRelay.urlFor(url) == url);
        o.cierra();
      });
    }

    // Adonde el relevo no va (SSRF) no es «no cubierto»: es un fallo. No se
    // manda al reproductor a abrirlo por su cuenta, que pediría esas mismas
    // direcciones.
    final haciaDentro = <(String, void Function(_Hls))>[
      // La lista vino de este aparato (la prueba): un trozo en una red
      // privada es OTRA clase de red, y no se pide.
      (
        'trozo_en_red_privada',
        (p) => p.cuerpo = lista(2, ['http://10.2.3.4/t1.ts'])
      ),
      (
        'trozo_en_enlace_local',
        (p) => p.cuerpo = lista(2, ['http://169.254.169.254/t1.ts'])
      ),
      (
        'trozo_en_privada_ipv6',
        (p) => p.cuerpo = lista(2, ['http://[fd00::1]/t1.ts'])
      ),
      (
        'trozo_que_redirige_a_red_privada',
        (p) => p.trozoRedirige = 'http://192.168.1.20/t.ts'
      ),
      (
        'calidad_en_red_privada',
        (p) => p.cuerpo = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n'
            'http://10.2.3.4/v.m3u8\n'
      ),
        ];
    for (final (nombre, prepara) in haciaDentro) {
      test('hacia dentro ($nombre): fallo, sin mandar al reproductor',
          () async {
        prepara(p);
        final url = p.canal('$nombre.m3u8');
        final o = _Oyente();
        await o.abre(LiveRelay.urlFor(url));
        expect(o.estado, HttpStatus.badGateway);
        expect(o.destino, isNull, reason: 'sin Location');
        await _hasta(() => de('fin').isNotEmpty);
        expect(de('fin').last, {'motivo': 'destino'});
        expect(de('directo'), isEmpty);
        expect(de('activo'), isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(LiveRelay.urlFor(url), isNot(url),
            reason: 'no queda marcado para abrirse por fuera');
        o.cierra();
      });
    }

    test('el servidor de dentro al que apunta la lista no recibe NI UNA '
        'petición', () async {
      // Otra clase de red que la del origen (este aparato): la dirección de
      // esta máquina en su red, si la tiene.
      InternetAddress? propia;
      for (final i in await NetworkInterface.list(
          type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (HlsNet.netOf(a) > 1) propia = a;
        }
      }
      if (propia == null) {
        markTestSkipped('esta máquina no tiene dirección en una red privada');
        return;
      }
      var recibidas = 0;
      final dentro = await HttpServer.bind(propia, 0);
      addTearDown(() => dentro.close(force: true));
      dentro.listen((r) {
        recibidas++;
        r.response.close();
      });
      final destino = 'http://${propia.address}:${dentro.port}';
      // De verdad se llega a él desde aquí (si no, la prueba no diría nada).
      final c = HttpClient();
      await (await (await c.getUrl(Uri.parse('$destino/x'))).close()).drain<void>();
      c.close(force: true);
      expect(recibidas, 1);

      p.cuerpo = lista(2, ['$destino/t1.ts', '$destino/t2.ts']);
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('uno.m3u8')));
      expect(o.estado, HttpStatus.badGateway);
      p
        ..cuerpo = null
        ..trozoRedirige = '$destino/t.ts';
      final o2 = _Oyente();
      await o2.abre(LiveRelay.urlFor(p.canal('dos.m3u8')));
      expect(o2.estado, HttpStatus.badGateway);
      p
        ..trozoRedirige = null
        ..cuerpo = '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\n$destino/v.m3u8\n';
      final o3 = _Oyente();
      await o3.abre(LiveRelay.urlFor(p.canal('tres.m3u8')));
      expect(o3.estado, HttpStatus.badGateway);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(recibidas, 1, reason: 'solo la de comprobación de la prueba');
      expect(de('fin').map((e) => e['motivo']), everyElement('destino'));
      expect(de('directo'), isEmpty);
    });

    test('EXT-X-DISCONTINUITY llega aguas abajo como «discontinuidad», con '
        'los contadores seguidos', () async {
      p.discontinuidad.add(10);
      p.saltaEn = 10;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.length >= 4, 20);
      await _hasta(() => _saltos(o.ts).video >= 3 * _porTrozo * 8);
      o.cierra();
      expect(de('discontinuidad'), [
        {'motivo': 'hls'}
      ]);
      final s = _saltos(o.ts);
      expect((s.cc, s.serie, s.pcr), (0, 1, 1),
          reason: 'el contenido salta una vez; los contadores no');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('un trozo que se corta a medias se repite y se cose sin repetir ni '
        'perder nada («empalme exacto»)', () async {
      p.cortaEn = 11;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.where((s) => s == 12).isNotEmpty, 30);
      await _hasta(() => _saltos(o.ts).video >= 5 * _porTrozo * 8);
      o.cierra();
      expect(p.pedidos.where((s) => s == 11), hasLength(2));
      expect(de('corte'), hasLength(1));
      expect(de('empalme').single['modo'], 'exacto');
      expect(de('discontinuidad'), isEmpty);
      final s = _saltos(o.ts);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(p.maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('un trozo que el proveedor niega dos veces se salta, y se dice '
        '(«discontinuidad», hueco)', () async {
      p.niega[11] = 99;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.contains(13), 40);
      await _hasta(() => _saltos(o.ts).video >= 5 * _porTrozo * 8);
      o.cierra();
      expect(p.pedidos.where((s) => s == 11), hasLength(2),
          reason: 'dos intentos y fuera');
      expect(de('discontinuidad'), [
        {'motivo': 'hueco'}
      ]);
      final s = _saltos(o.ts);
      expect((s.cc, s.serie, s.pcr), (0, 1, 1));
      expect(p.maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('si la lista deja de contestar se reintenta con tope (como un flujo '
        'continuo), sin pasar del ritmo, y el canal se acaba', () async {
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.length >= 3);
      final antes = p.listas;
      p.estadoLista = HttpStatus.internalServerError;
      await _hasta(() => o.cerrado, 40);
      expect(de('fin').last['motivo'], 'sin_respuesta');
      // La que falla en marcha y los tres intentos de siempre.
      expect(p.listas - antes, 4);
      for (var i = 1; i < p.cuandoLista.length; i++) {
        expect(p.cuandoLista[i] - p.cuandoLista[i - 1],
            greaterThanOrEqualTo(1950));
      }
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(p.listas - antes, 4, reason: 'acabado, no pide más');
      expect(p.maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('un 403 a la lista acaba el canal, como en un flujo continuo',
        () async {
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.length >= 3);
      final antes = p.listas;
      p.estadoLista = HttpStatus.forbidden;
      await _hasta(() => o.cerrado, 30);
      expect(de('fin').last, {'motivo': 'estado', 'estado': 403});
      expect(p.listas - antes, 2);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('redirección con testigo y galleta: los trozos se piden donde toca '
        'y con la galleta, y nada de eso sale en los avisos', () async {
      p.redirige = true;
      p.exigeGalleta = true;
      final url = p.canal('canal.m3u8');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      expect(o.estado, 200);
      await _hasta(() => p.pedidos.length >= 5, 20);
      o.cierra();
      expect(p.sinGalleta, 0);
      final s = _saltos(o.ts);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(p.maxVivas, 1);
      final dicho = pasa.map((e) => '${e.$1} ${e.$2}').join('\n');
      for (final privado in [
        '127.0.0.1',
        '${p.server.port}',
        'ficha-secreta',
        'token',
        'abc123',
        '.ts',
        '.m3u8',
        'galleta',
        '/u/p',
      ]) {
        expect(dicho, isNot(contains(privado)), reason: privado);
      }
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('la galleta que pone la redirección de la PRIMERA petición también '
        'se guarda: los trozos la llevan', () async {
      p
        ..redirige = true
        ..exigeGalleta = true
        ..galletaEnSalto = true;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      expect(o.estado, 200);
      await _hasta(() => p.pedidos.length >= 4, 20);
      o.cierra();
      expect(p.sinGalleta, 0);
      expect(p.maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('si la lista corre mucho no se bajan todos los trozos que faltan: '
        'se salta al final, y se dice (hueco)', () async {
      p.ventana = 30;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.length >= 3);
      p.ultimo += 20;
      await _hasta(() => de('discontinuidad').isNotEmpty, 20);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      o.cierra();
      expect(de('discontinuidad'), [
        {'motivo': 'hueco'}
      ]);
      expect(p.pedidos.length, lessThanOrEqualTo(3 + 3 + 2),
          reason: 'los tres del principio y los del final, no los veinte');
      expect(p.pedidos.toSet().length, p.pedidos.length);
      final s = _saltos(o.ts);
      expect((s.cc, s.serie), (0, 1));
      expect(p.maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('una lista servida a goteo se deja a los 15 s', () async {
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('canal.m3u8')));
      await _hasta(() => p.pedidos.length >= 3);
      p.gotea = true;
      final reloj = Stopwatch()..start();
      await _hasta(
          () => de('hls_fallo').any((e) => e['que'] == 'lista'), 30);
      expect(reloj.elapsed.inSeconds, inInclusiveRange(12, 22));
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('si la lista pasa a ser algo no cubierto, el canal se acaba y la '
        'próxima vez lo abre el reproductor', () async {
      final url = p.canal('canal.m3u8');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => p.pedidos.length >= 3);
      p.extra = ['#EXT-X-KEY:METHOD=AES-128,URI="k.bin"'];
      await _hasta(() => o.cerrado, 30);
      expect(de('directo').single,
          {'motivo': 'hls_cifrado', 'canal': LiveRelay.channelKey(url)});
      await _hasta(() => LiveRelay.urlFor(url) == url);
      final antes = p.listas + p.trozos;
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(p.listas + p.trozos, antes);
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('se graba como cualquier canal, también sin reproductor: el archivo '
        'sale seguido y con una sola petición cada vez', () async {
      final url = p.canal('canal.m3u8');
      final archivo = '${carpeta.path}/hls.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, open: true, keepAlive: true, freeBytes: 1 << 40),
          isTrue);
      await _hasta(() => p.pedidos.length >= 6, 30);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final total = await LiveRelay.stopRecording(url);
      final ts = File(archivo).readAsBytesSync();
      expect(ts.length, total);
      final s = _saltos(_sinRelleno(ts));
      expect(s.video, greaterThanOrEqualTo(5 * _porTrozo * 8));
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(p.maxVivas, 1);
      await _hasta(() => p.vivas == 0);
      final antes = p.listas + p.trozos;
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(p.listas + p.trozos, antes, reason: 'parada: no pide más');
    }, timeout: const Timeout(Duration(seconds: 90)));
  });

  group('con el interruptor apagado nada cambia', () {
    late _Hls p;
    late HttpServer continuo;
    late List<(String, Map<String, Object>)> pasa;
    var conexiones = 0;

    /// Lo que manda el flujo continuo de prueba: siempre lo mismo.
    final emitido = () {
      final b = BytesBuilder();
      // 450 fotogramas: un número entero de tandas de 90 paquetes.
      for (var f = 0; f < 450; f++) {
        b.add(_fotograma(f));
      }
      return b.toBytes();
    }();

    setUp(() async {
      HttpOverrides.global = null;
      LiveRelay.allowLoopback = true;
      LiveRelay.forced = true;
      pasa = [];
      conexiones = 0;
      LiveRelay.onEvent = (e, d) => pasa.add((e, d));
      await LiveRelay.ready();
      p = _Hls();
      await p.abre();
      continuo = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      continuo.listen((r) async {
        conexiones++;
        // /salta/N/…: N redirecciones (a un «balanceador») antes del canal.
        // /lento/N/…: lo mismo, tardando 2 s cada una. /sinfin/…: siempre.
        final partes = r.uri.pathSegments;
        if (partes.first == 'sinfin') {
          r.response.statusCode = HttpStatus.found;
          r.response.headers.set(HttpHeaders.locationHeader,
              '/sinfin/${int.parse(partes[1]) + 1}/c');
          return r.response.close();
        }
        if (partes.first == 'salta' || partes.first == 'lento') {
          final quedan = int.parse(partes[1]);
          if (quedan > 0) {
            if (partes.first == 'lento') {
              await Future<void>.delayed(const Duration(seconds: 2));
            }
            r.response.statusCode = HttpStatus.found;
            r.response.headers.set(HttpHeaders.locationHeader,
                '/${partes.first}/${quedan - 1}/${partes.skip(2).join('/')}');
            return r.response.close();
          }
        }
        r.response.headers.contentType = ContentType('video', 'mp2t');
        r.response.contentLength = -1;
        try {
          for (var at = 0; at < emitido.length; at += 188 * 90) {
            final fin =
                at + 188 * 90 < emitido.length ? at + 188 * 90 : emitido.length;
            r.response.add(Uint8List.sublistView(emitido, at, fin));
            await r.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          // Y se queda abierta, callada.
          await Future<void>.delayed(const Duration(seconds: 30));
        } catch (_) {}
      });
    });
    tearDown(() async {
      await LiveRelay.stop();
      LiveRelay.onEvent = null;
      LiveRelay.hls = false;
      await p.cierra();
      await continuo.close(force: true);
      LiveRelay.allowLoopback = false;
      LiveRelay.forced = null;
    });

    test('de fábrica está apagado', () => expect(LiveRelay.hls, isFalse));

    test('una lista .m3u8 ni pasa por el relevo', () {
      final url = p.canal('canal.m3u8');
      expect(LiveRelay.urlFor(url), url);
      expect(p.listas + p.trozos, 0);
    });

    test('una dirección sin extensión que contesta una lista se manda al '
        'reproductor como siempre: una petición, 302 y el aviso de siempre',
        () async {
      final url = p.canal('canal');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      expect(o.estado, HttpStatus.found);
      expect(o.destino, url);
      await _hasta(() => de0(pasa, 'directo').isNotEmpty);
      expect(de0(pasa, 'directo').single, {
        'motivo': 'application/vnd.apple.mpegurl',
        'canal': LiveRelay.channelKey(url),
      });
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect((p.listas, p.trozos), (1, 0));
      expect(de0(pasa, 'hls'), isEmpty);
      o.cierra();
    });

    test('un flujo continuo sale byte a byte como lo manda el proveedor, con '
        'el interruptor apagado y encendido', () async {
      final salidas = <Uint8List>[];
      final avisos = <List<String>>[];
      for (final encendido in [false, true]) {
        LiveRelay.hls = encendido;
        pasa.clear();
        final url = 'http://127.0.0.1:${continuo.port}/u/p/${encendido ? 2 : 1}';
        final o = _Oyente();
        await o.abre(LiveRelay.urlFor(url));
        expect(o.estado, 200);
        await _hasta(() => o.ts.length >= emitido.length);
        o.cierra();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        salidas.add(o.ts);
        avisos.add([for (final e in pasa) e.$1]);
      }
      expect(conexiones, 2, reason: 'una conexión por canal');
      expect(salidas[0], emitido, reason: 'apagado: tal cual');
      expect(salidas[1], emitido, reason: 'encendido: tal cual también');
      expect(avisos[0], avisos[1], reason: 'y los mismos avisos');
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('un flujo continuo tras una o dos redirecciones (un balanceador) '
        'sale byte a byte igual, con los mismos avisos y las mismas '
        'conexiones, con el interruptor apagado y encendido', () async {
      for (final saltos in [1, 2]) {
        final salidas = <Uint8List>[];
        final avisos = <List<String>>[];
        final pedidas = <int>[];
        for (final encendido in [false, true]) {
          LiveRelay.hls = encendido;
          pasa.clear();
          conexiones = 0;
          final url = 'http://127.0.0.1:${continuo.port}/salta/$saltos/u/p/'
              '${encendido ? 'b' : 'a'}$saltos';
          final o = _Oyente();
          await o.abre(LiveRelay.urlFor(url));
          expect(o.estado, 200);
          await _hasta(() => o.ts.length >= emitido.length);
          o.cierra();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          salidas.add(o.ts);
          avisos.add(_avisos(pasa));
          pedidas.add(conexiones);
        }
        expect(salidas[0], emitido, reason: 'apagado, $saltos saltos');
        expect(salidas[1], emitido, reason: 'encendido, $saltos saltos');
        expect(avisos[0].take(2), ['pide', 'abre 200 ${saltos + 1}']);
        expect(avisos[1], avisos[0], reason: '$saltos saltos');
        expect(pedidas, [saltos + 1, saltos + 1]);
      }
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('redirecciones sin fin: un fallo (504), nunca un 3xx sin destino, '
        'igual apagado que encendido', () async {
      for (final encendido in [false, true]) {
        LiveRelay.hls = encendido;
        pasa.clear();
        conexiones = 0;
        final o = _Oyente();
        await o.abre(LiveRelay.urlFor(
            'http://127.0.0.1:${continuo.port}/sinfin/0/${encendido ? 'b' : 'a'}'));
        expect(o.estado, HttpStatus.gatewayTimeout, reason: '$encendido');
        expect(o.destino, isNull);
        expect(conexiones, 6, reason: 'la petición y cinco saltos');
        expect(_avisos(pasa), ['pide', 'abre fallo null']);
        o.cierra();
      }
    });

    test('la cadena de redirecciones entera tiene 5 s, no 5 s por salto, '
        'igual apagado que encendido', () async {
      for (final encendido in [false, true]) {
        LiveRelay.hls = encendido;
        final reloj = Stopwatch()..start();
        final o = _Oyente();
        // Cuatro saltos de 2 s: 8 s en total, cada uno dentro de su plazo.
        await o.abre(LiveRelay.urlFor(
            'http://127.0.0.1:${continuo.port}/lento/4/${encendido ? 'b' : 'a'}'));
        expect(o.estado, HttpStatus.gatewayTimeout, reason: '$encendido');
        expect(reloj.elapsedMilliseconds, inInclusiveRange(4500, 6500),
            reason: '$encendido');
        o.cierra();
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}

/// Nombre de cada aviso y, de `abre`, su estado y sus conexiones.
List<String> _avisos(List<(String, Map<String, Object>)> pasa) => [
      for (final e in pasa)
        e.$1 == 'abre'
            ? 'abre ${e.$2['estado']} ${e.$2['conexiones']}'
            : e.$1
    ];

List<Map<String, Object>> de0(
        List<(String, Map<String, Object>)> pasa, String evento) =>
    [for (final e in pasa) if (e.$1 == evento) e.$2];
