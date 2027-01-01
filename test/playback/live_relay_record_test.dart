import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

const _video = 0x100, _pmt = 0x1000;

/// Un paquete TS con su número de serie dentro.
Uint8List _paquete(int pid, int cc, int serie, {bool inicio = false, int? pcr}) {
  final p = Uint8List(188)..fillRange(0, 188, 0xff);
  p[0] = 0x47;
  p[1] = (inicio ? 0x40 : 0) | (pid >> 8);
  p[2] = pid & 0xff;
  var at = 4;
  if (pcr != null) {
    p[3] = 0x30 | (cc & 0xf);
    p[4] = 7;
    p[5] = 0x10;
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

/// PAT (un programa, que cuelga de [_pmt]) o una PMT de relleno.
Uint8List _tabla(int pid, int cc) {
  final p = Uint8List(188)..fillRange(0, 188, 0xff);
  p.setAll(0, [0x47, 0x40 | (pid >> 8), pid & 0xff, 0x10 | (cc & 0xf), 0]);
  if (pid == 0) {
    p.setAll(5, [0, 0xb0, 13, 0, 1, 0xc1, 0, 0, 0, 1, 0xe0 | (_pmt >> 8), _pmt & 0xff, 1, 2, 3, 4]);
  } else {
    p.setAll(5, [2, 0xb0, 13, 0, 1, 0xc1, 0, 0, 0xe1, 0, 0xf0, 0, 9, 9, 9, 9]);
  }
  return p;
}

/// El fotograma [f]: cada 10, PAT y PMT; 8 paquetes de vídeo (PCR en el primero)
/// y uno de relleno.
Uint8List _fotograma(int f) {
  final out = BytesBuilder();
  if (f % 10 == 0) {
    out
      ..add(_tabla(0, f ~/ 10))
      ..add(_tabla(_pmt, f ~/ 10));
  }
  for (var k = 0; k < 8; k++) {
    out.add(_paquete(_video, f * 8 + k, f * 8 + k,
        inicio: k == 0, pcr: k == 0 ? f * 3600 : null));
  }
  out.add(_paquete(0x1fff, 0, 0));
  return out.toBytes();
}

/// Como un proveedor: cada conexión empieza 100 fotogramas atrás (ya
/// emitidos), sigue deprisa y cierra a los [corte] fotogramas nuevos.
class _Proveedor {
  static const corte = 150;
  late final HttpServer server;
  int conexiones = 0, vivas = 0, _emitido = 0;

  Future<void> abre() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      conexiones++;
      vivas++;
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.headers.chunkedTransferEncoding = false;
      r.response.persistentConnection = false;
      final s = await r.response.detachSocket();
      var fuera = false;
      s.listen((_) {}, onDone: () => fuera = true, onError: (_) => fuera = true);
      try {
        var f = _emitido > 100 ? _emitido - 100 : 0;
        final fin = _emitido + corte;
        while (!fuera && f < fin) {
          final trozo = BytesBuilder();
          for (var i = 0; i < 10 && f < fin; i++, f++) {
            trozo.add(_fotograma(f));
          }
          if (f > _emitido) _emitido = f;
          s.add(trozo.toBytes());
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      } catch (_) {
      } finally {
        vivas--;
        s.destroy();
      }
    });
  }

  String canal(String n) => 'http://127.0.0.1:${server.port}/u/p/$n';
}

class _Oyente {
  int bytes = 0;
  HttpClient? _c;

  Future<void> abre(String url) async {
    final c = _c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(url))).close();
    r.listen((d) => bytes += d.length, onError: (_) {}, cancelOnError: true);
  }

  void cierra() => _c?.close(force: true);
}

Future<void> _hasta(bool Function() listo, [int segundos = 15]) async {
  final reloj = Stopwatch()..start();
  while (!listo() && reloj.elapsed.inSeconds < segundos) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(listo(), isTrue);
}

void main() {
  late _Proveedor p;
  late Directory carpeta;
  late List<(String, Map<String, Object>)> pasa;
  List<Map<String, Object>> fines() =>
      [for (final e in pasa) if (e.$1 == 'grabación fin') e.$2];

  setUp(() async {
    HttpOverrides.global = null; // flutter_test contesta 400 a todo HttpClient
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
    pasa = [];
    LiveRelay.onEvent = (e, d) => pasa.add((e, d));
    await LiveRelay.ready();
    p = _Proveedor();
    await p.abre();
    carpeta = Directory.systemTemp.createTempSync('grabar');
  });
  tearDown(() async {
    await LiveRelay.stop();
    LiveRelay.onEvent = null;
    await p.server.close(force: true);
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
    carpeta.deleteSync(recursive: true);
  });

  test('lo grabado con 3 cortes del proveedor es un TS seguido: empieza por '
      'las tablas, contadores y reloj sin saltos, nada repetido', () async {
    final url = p.canal('1');
    final o = _Oyente();
    await o.abre(LiveRelay.urlFor(url));
    await _hasta(() => o.bytes > 0);
    final archivo = '${carpeta.path}/a.ts';
    expect(
        await LiveRelay.startRecording(url, archivo, reserveBytes: 0), isTrue);
    await _hasta(
        () => pasa.where((e) => e.$1 == 'empalme').length >= 3 && o.bytes > 0);
    final antes = o.bytes;
    await _hasta(() => o.bytes > antes + 188 * 200);
    final escrito = await LiveRelay.stopRecording(url);
    o.cierra();

    final ts = File(archivo).readAsBytesSync();
    expect(ts.length, escrito);
    expect(ts.length % 188, 0);
    expect(ts.length, greaterThan(188 * 2000));
    int pid(int i) => ((ts[i + 1] & 0x1f) << 8) | ts[i + 2];
    expect(pid(0), 0, reason: 'PAT');
    expect(pid(188), _pmt, reason: 'PMT');
    int? cc, serie, pcr;
    var saltosCc = 0, saltosSerie = 0, saltosPcr = 0, video = 0;
    for (var i = 0; i + 188 <= ts.length; i += 188) {
      expect(ts[i], 0x47);
      if (pid(i) != _video) continue;
      video++;
      final c = ts[i + 3] & 0xf;
      if (cc != null && c != (cc + 1) & 0xf) saltosCc++;
      cc = c;
      final conPcr = ts[i + 3] & 0x20 != 0;
      final s =
          ByteData.sublistView(ts, i, i + 188).getUint32(conPcr ? 12 : 4);
      if (serie != null && s != serie + 1) saltosSerie++;
      serie = s;
      if (conPcr) {
        final v = (ts[i + 6] << 25) |
            (ts[i + 7] << 17) |
            (ts[i + 8] << 9) |
            (ts[i + 9] << 1) |
            (ts[i + 10] >> 7);
        if (pcr != null && v != pcr + 3600) saltosPcr++;
        pcr = v;
      }
    }
    // ignore: avoid_print
    print('GRABADO bytes=${ts.length} video=$video conexiones=${p.conexiones}'
        ' saltos_cc=$saltosCc saltos_serie=$saltosSerie saltos_pcr=$saltosPcr');
    expect(p.conexiones, greaterThanOrEqualTo(4));
    expect(saltosCc, 0);
    expect(saltosSerie, 0);
    expect(saltosPcr, 0);
    expect(fines(), isEmpty, reason: 'la paró la app: sin aviso');
  });

  test('para sola cuando queda menos del margen libre, y lo dice', () async {
    final url = p.canal('1');
    final o = _Oyente();
    await o.abre(LiveRelay.urlFor(url));
    await _hasta(() => o.bytes > 0);
    final archivo = '${carpeta.path}/b.ts';
    expect(
        await LiveRelay.startRecording(url, archivo,
            reserveBytes: 1000000, freeBytes: 1300000),
        isTrue);
    await _hasta(() => fines().isNotEmpty);
    final fin = fines().single;
    expect(fin['motivo'], 'espacio');
    final escrito = fin['bytes']! as int;
    expect(escrito, inInclusiveRange(300000, 400000));
    expect(File(archivo).lengthSync(), escrito);
    // El canal sigue: lo que se corta es la grabación.
    final antes = o.bytes;
    await _hasta(() => o.bytes > antes);
    expect(await LiveRelay.stopRecording(url), escrito);
    o.cierra();
  });

  test('sin sitio desde el principio, o un canal que no está abierto: no '
      'empieza', () async {
    final url = p.canal('1');
    expect(
        await LiveRelay.startRecording(url, '${carpeta.path}/c.ts',
            reserveBytes: 0),
        isFalse);
    final o = _Oyente();
    await o.abre(LiveRelay.urlFor(url));
    await _hasta(() => o.bytes > 0);
    expect(
        await LiveRelay.startRecording(url, '${carpeta.path}/c.ts',
            reserveBytes: 2000, freeBytes: 1000),
        isFalse);
    expect(File('${carpeta.path}/c.ts').existsSync(), isFalse);
    expect(
        await LiveRelay.startRecording(url, '${carpeta.path}/no/hay/c.ts',
            reserveBytes: 0),
        isFalse);
    o.cierra();
  });

  test('al cambiar de canal el archivo se cierra bien, y lo dice', () async {
    final url = p.canal('1');
    final o = _Oyente();
    await o.abre(LiveRelay.urlFor(url));
    await _hasta(() => o.bytes > 0);
    final archivo = '${carpeta.path}/d.ts';
    expect(
        await LiveRelay.startRecording(url, archivo, reserveBytes: 0), isTrue);
    final antes = o.bytes;
    await _hasta(() => o.bytes > antes + 188 * 500);
    LiveRelay.closeAll(); // lo que hace el reproductor antes de abrir otro
    await _hasta(() => fines().isNotEmpty);
    final fin = fines().single;
    expect(fin['motivo'], 'canal');
    final escrito = fin['bytes']! as int;
    expect(escrito, greaterThan(188 * 400));
    expect(escrito % 188, 0);
    expect(File(archivo).lengthSync(), escrito);
    expect(fin['ms'], isA<int>());
    o.cierra();
  });
}
