// R1: una grabación que no muere con el reproductor. El canal del relevo
// tiene cero o un oyente y UNA conexión con el proveedor, pase lo que pase.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/playback/live_relay/ts_join.dart';
import 'package:rensi_iptv/playback/live_relay/ts_ring.dart';

const _video = 0x100, _pmt = 0x1000;

/// Cada cuántos fotogramas hay una imagen completa.
const _gop = 25;

/// El flujo marca sus imágenes completas.
var _claves = true;

/// Un paquete TS con su número de serie dentro.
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

/// PAT (un programa, que cuelga de [_pmt]) o su PMT (un vídeo H.264).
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

/// El fotograma [f]: cada 10, PAT y PMT; 8 paquetes de vídeo (PCR en el
/// primero; cada [_gop], imagen completa) y uno de relleno.
Uint8List _fotograma(int f) {
  final out = BytesBuilder();
  if (f % 10 == 0) {
    out
      ..add(_tabla(0, f ~/ 10))
      ..add(_tabla(_pmt, f ~/ 10));
  }
  for (var k = 0; k < 8; k++) {
    out.add(_paquete(_video, f * 8 + k, f * 8 + k,
        inicio: k == 0,
        pcr: k == 0 ? f * 3600 : null,
        clave: _claves && k == 0 && f % _gop == 0));
  }
  out.add(_paquete(0x1fff, 0, 0));
  return out.toBytes();
}

/// Lo que lleva un canal del proveedor.
class _Canal {
  int conexiones = 0, vivas = 0, maxVivas = 0, emitido = 0;
}

/// Como un proveedor: cada conexión empieza 100 fotogramas atrás (ya
/// emitidos), sigue deprisa y cierra a los [corte] fotogramas nuevos.
class _Proveedor {
  int corte = 150;

  /// Lo que contesta en vez del canal (200: el canal).
  int estado = HttpStatus.ok;

  /// Contesta una página en vez del canal.
  bool pagina = false;

  /// Contesta una lista HLS en vez de un flujo continuo.
  bool lista = false;

  /// Lo que tarda en contestar (ms).
  int retraso = 0;

  /// Las próximas [rechazos] peticiones se contestan con 403.
  int rechazos = 0;

  /// A qué canal le toca [estado] y [pagina] (`null`: a todos).
  String? solo;

  /// Fotogramas por tanda (cada 10 ms).
  int tanda = 10;

  late final HttpServer server;
  final canales = <String, _Canal>{};
  _Canal de(String n) => canales[n] ??= _Canal();

  Future<void> abre() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final nombre = r.uri.pathSegments.last;
      final c = de(nombre);
      c.conexiones++;
      if (retraso > 0) {
        await Future<void>.delayed(Duration(milliseconds: retraso));
      }
      if (rechazos > 0) {
        rechazos--;
        r.response.statusCode = HttpStatus.forbidden;
        return r.response.close().catchError((_) {});
      }
      if (lista) {
        r.response.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        r.response.write('#EXTM3U\n#EXT-X-VERSION:3\n');
        return r.response.close().catchError((_) {});
      }
      bool falla() =>
          (solo == null || solo == nombre) &&
          (estado != HttpStatus.ok || pagina);
      if (falla()) {
        r.response.statusCode = estado;
        if (pagina) {
          r.response.headers.contentType = ContentType.html;
          r.response.write('<html><body>Mantenimiento</body></html>');
        }
        return r.response.close().catchError((_) {});
      }
      c.vivas++;
      if (c.vivas > c.maxVivas) c.maxVivas = c.vivas;
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.headers.chunkedTransferEncoding = false;
      r.response.persistentConnection = false;
      final s = await r.response.detachSocket();
      var fuera = false;
      var contada = true;
      void sale() {
        fuera = true;
        if (contada) c.vivas--;
        contada = false;
      }

      s.listen((_) {}, onDone: sale, onError: (_) => sale());
      try {
        var f = c.emitido > 100 ? c.emitido - 100 : 0;
        final fin = c.emitido + corte;
        while (!fuera && f < fin && !falla()) {
          final trozo = BytesBuilder();
          for (var i = 0; i < tanda && f < fin; i++, f++) {
            trozo.add(_fotograma(f));
          }
          if (f > c.emitido) c.emitido = f;
          s.add(trozo.toBytes());
          await s.flush();
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      } catch (_) {
      } finally {
        sale();
        s.destroy();
      }
    });
  }

  String canal(String n) => 'http://127.0.0.1:${server.port}/u/p/$n';
}

/// Un reproductor: lee lo que le den.
class _Oyente {
  int bytes = 0;
  bool cerrado = false;
  int? estado;
  final principio = BytesBuilder();
  HttpClient? _c;
  StreamSubscription<List<int>>? _s;

  Future<void> abre(String url) async {
    final c = _c = HttpClient();
    final r = await (await c.getUrl(Uri.parse(url))).close();
    estado = r.statusCode;
    _s = r.listen((d) {
      bytes += d.length;
      if (principio.length < 188 * 40) principio.add(d);
    }, onError: (_) => cerrado = true, onDone: () => cerrado = true);
  }

  void pausa() => _s?.pause();
  void cierra() => _c?.close(force: true);
}

/// Pone a [carpeta] y a lo que tiene dentro la fecha de hace [edad].
Future<void> _envejece(Directory carpeta, String edad) async {
  await Process.run('touch', [
    '-d',
    edad,
    ...carpeta.listSync().map((e) => e.path),
    carpeta.path,
  ]);
}

Future<void> _hasta(bool Function() listo, [int segundos = 15]) async {
  final reloj = Stopwatch()..start();
  while (!listo() && reloj.elapsed.inSeconds < segundos) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(listo(), isTrue);
}

int _pid(Uint8List ts, int i) => ((ts[i + 1] & 0x1f) << 8) | ts[i + 2];

/// Saltos (de contador, de serie, de reloj) en el vídeo de [ts].
({int cc, int serie, int pcr, int video}) _saltos(Uint8List ts) {
  int? cc, serie, pcr;
  var saltosCc = 0, saltosSerie = 0, saltosPcr = 0, video = 0;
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
  return (cc: saltosCc, serie: saltosSerie, pcr: saltosPcr, video: video);
}

void main() {
  group('dónde engancharse', () {
    test('el PID del vídeo sale de la PMT', () {
      final tablas = BytesBuilder()
        ..add(_tabla(0, 0))
        ..add(_tabla(_pmt, 0));
      expect(TsJoin.videoPid(tablas.toBytes()), _video);
      expect(TsJoin.videoPid(_tabla(0, 0)), -1);
      expect(TsJoin.videoPid(Uint8List(0)), -1);
    });

    test('se empieza en la primera imagen completa; sin marcas, en el primer '
        'inicio de imagen', () {
      // Fotogramas 1 a 30: la imagen completa es el 25.
      final datos = BytesBuilder();
      for (var f = 1; f <= 30; f++) {
        datos.add(_fotograma(f));
      }
      final ts = datos.toBytes();
      final en = TsJoin.start(ts, _video);
      expect(en, greaterThan(0));
      expect(en % 188, 0);
      expect(ByteData.sublistView(ts, en, en + 188).getUint32(12), 25 * 8);
      expect(TsJoin.start(ts, _video, anyStart: true), 0);
      expect(TsJoin.start(Uint8List.sublistView(ts, 0, en), _video), -1);
    });
  });

  group('anillo', () {
    late Directory carpeta;
    setUp(() => carpeta = Directory.systemTemp.createTempSync('anillo'));
    tearDown(() => carpeta.deleteSync(recursive: true));
    Uint8List tablas() => (BytesBuilder()
          ..add(_tabla(0, 0))
          ..add(_tabla(_pmt, 0)))
        .toBytes();

    test('si el disco no da abasto se apaga con «lento» y borra lo suyo',
        () async {
      final dicho = <String>[];
      final anillo = TsRing(carpeta.path,
          windowMs: 60000,
          maxBytes: 1 << 30,
          reserveBytes: 0,
          onOff: dicho.add);
      // De golpe, más de lo que se deja en cola sin escribir.
      final tramo = BytesBuilder();
      for (var f = 0; f < 500; f++) {
        tramo.add(_fotograma(f));
      }
      final datos = tramo.toBytes();
      for (var n = 0; n < 30 && !anillo.off; n++) {
        anillo.add(datos, tablas());
      }
      expect(anillo.off, isTrue);
      expect(dicho, ['lento']);
      anillo.add(datos, tablas()); // apagado: no hace nada
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(Directory(anillo.dir).existsSync(), isFalse);
      expect(anillo.keptMs, 0);
      expect(anillo.pin(1000), isNull);
      expect(dicho, ['lento']);
    });

    test('el barrido solo se lleva anillos sin dueño de la subcarpeta del '
        'relevo: ni lo ajeno, ni uno recién creado, ni el de otro proceso',
        () async {
      final raiz = carpeta.path;
      final casa = '$raiz/${TsRing.folder}';
      Future<Directory> anillo(String nombre, {bool viejo = true}) async {
        final d = Directory('$casa/$nombre')..createSync(recursive: true);
        File('${d.path}/000000.ts').writeAsStringSync('x');
        if (viejo) await _envejece(d, '2 hours ago');
        return d;
      }

      // Sin la marca del relevo, esa carpeta no es suya: no se toca nada.
      final resto = await anillo('r-1-abc-0');
      await TsRing.sweep(raiz);
      expect(resto.existsSync(), isTrue);

      File('$casa/${TsRing.marker}').createSync();
      final ajena = await anillo('r-fotos');
      final fuera = Directory('$raiz/r-2-abc-0')..createSync();
      final reciente = await anillo('r-3-abc-0', viejo: false);
      // Otro proceso (otra instancia de la app) con su anillo en uso.
      final deOtro = await anillo('r-4-abc-0');
      final cerrojo = '${deOtro.path}/${TsRing.lockName}';
      final otro = await Process.start('python3', [
        '-c',
        'import fcntl,sys,time\n'
            'f=open(sys.argv[1],"w")\n'
            'fcntl.lockf(f,fcntl.LOCK_EX)\n'
            'print("ok",flush=True)\n'
            'time.sleep(60)',
        cerrojo,
      ]);
      addTearDown(otro.kill);
      await otro.stdout.first;
      await _envejece(deOtro, '2 hours ago');
      // Y uno vivo de este proceso.
      final vivo = TsRing(raiz,
          windowMs: 60000, maxBytes: 1 << 30, reserveBytes: 0, onOff: (_) {});
      final tramo = BytesBuilder();
      for (var f = 0; f < 50; f++) {
        tramo.add(_fotograma(f));
      }
      vivo.add(tramo.toBytes(), tablas());
      await _hasta(() => File('${vivo.dir}/000000.ts').existsSync());
      await Process.run('touch', ['-d', '2 hours ago', vivo.dir]);

      await TsRing.sweep(raiz);
      expect(resto.existsSync(), isFalse, reason: 'resto sin dueño');
      expect(ajena.existsSync(), isTrue, reason: 'no se llama como un anillo');
      expect(fuera.existsSync(), isTrue, reason: 'fuera de la subcarpeta');
      expect(reciente.existsSync(), isTrue, reason: 'recién creado');
      expect(deOtro.existsSync(), isTrue, reason: 'de otro proceso, en uso');
      expect(Directory(vivo.dir).existsSync(), isTrue, reason: 'vivo aquí');

      // El otro proceso se acaba: su anillo ya es un resto.
      otro.kill();
      await otro.exitCode;
      await TsRing.sweep(raiz);
      expect(deOtro.existsSync(), isFalse);
      expect(Directory(vivo.dir).existsSync(), isTrue);
      vivo.dispose();
      await _hasta(() => !Directory(vivo.dir).existsSync());
    });

    test('en una unidad sin cerrojos el anillo funciona igual, y sus restos '
        'se barren por edad (un día), no nunca', () async {
      TsRing.noLocks = true;
      addTearDown(() => TsRing.noLocks = false);
      final raiz = carpeta.path;
      final dicho = <String>[];
      final vivo = TsRing(raiz,
          windowMs: 60000,
          maxBytes: 1 << 30,
          reserveBytes: 0,
          onOff: dicho.add);
      final tramo = BytesBuilder();
      for (var f = 0; f < 50; f++) {
        tramo.add(_fotograma(f));
      }
      vivo.add(tramo.toBytes(), tablas());
      var leido = 0;
      for (var i = 0; i < 200 && leido == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        leido = (await vivo.read(0, 0, 188))?.length ?? -1;
      }
      expect(leido, 188);
      expect(dicho, isEmpty, reason: 'sin cerrojo no se apaga');
      expect(vivo.off, isFalse);

      // Restos de otra ejecución (con su archivo de cerrojo, que aquí no se
      // puede preguntar): el de hace dos horas puede ser de otro que sigue
      // vivo; el de hace más de un día, no.
      Future<Directory> resto(String nombre, String edad) async {
        final d = Directory('${vivo.home}/$nombre')..createSync();
        File('${d.path}/000000.ts').writeAsStringSync('x');
        File('${d.path}/${TsRing.lockName}').writeAsStringSync('');
        await _envejece(d, edad);
        return d;
      }

      final deHoy = await resto('r-7-abc-0', '2 hours ago');
      final deAyer = await resto('r-8-abc-0', '25 hours ago');
      await TsRing.sweep(raiz);
      expect(deHoy.existsSync(), isTrue);
      expect(deAyer.existsSync(), isFalse);
      expect(Directory(vivo.dir).existsSync(), isTrue);
      vivo.dispose();
      await _hasta(() => !Directory(vivo.dir).existsSync());
    });

    test('si no se puede escribir se apaga con «error»', () async {
      final dicho = <String>[];
      // La carpeta del anillo no se puede crear: en su sitio hay un archivo.
      final estorbo = File('${carpeta.path}/estorbo')..writeAsStringSync('x');
      final anillo = TsRing(estorbo.path,
          windowMs: 60000,
          maxBytes: 1 << 30,
          reserveBytes: 0,
          onOff: dicho.add);
      final tramo = BytesBuilder();
      for (var f = 0; f < 50; f++) {
        tramo.add(_fotograma(f));
      }
      anillo.add(tramo.toBytes(), tablas());
      await _hasta(() => dicho.isNotEmpty);
      expect(dicho, ['error']);
      expect(anillo.off, isTrue);
      expect(await anillo.read(0, 0, 100), isNull);
    });
  });

  group('grabación que sigue sin reproductor', () {
    late _Proveedor p;
    late Directory carpeta;
    late List<(String, Map<String, Object>)> pasa, graba;
    List<Map<String, Object>> de(String evento) =>
        [for (final e in graba) if (e.$1 == 'grabación $evento') e.$2];

    setUp(() async {
      HttpOverrides.global = null; // flutter_test contesta 400 a todo HttpClient
      LiveRelay.allowLoopback = true;
      LiveRelay.forced = true;
      pasa = [];
      graba = [];
      _claves = true;
      LiveRelay.onEvent = (e, d) => pasa.add((e, d));
      LiveRelay.onRecording = (e, d) => graba.add((e, d));
      await LiveRelay.ready();
      p = _Proveedor();
      await p.abre();
      carpeta = Directory.systemTemp.createTempSync('grabar');
    });
    tearDown(() async {
      await LiveRelay.stop();
      LiveRelay.onEvent = null;
      LiveRelay.onRecording = null;
      LiveRelay.recordingPatience = null;
      LiveRelay.minPartBytes = 64 << 20;
      LiveRelay.ringChunkBytes = 4 << 20;
      LiveRelay.ringChunkMs = 10000;
      LiveRelay.ringFreeBytes = null;
      LiveRelay.keepBack(Duration.zero,
          directory: '', maxBytes: 0, reserveBytes: 0);
      await p.server.close(force: true);
      LiveRelay.allowLoopback = false;
      LiveRelay.forced = null;
      // El anillo puede estar aún borrando lo suyo: se reintenta.
      for (var i = 0; carpeta.existsSync(); i++) {
        try {
          carpeta.deleteSync(recursive: true);
        } on FileSystemException {
          if (i > 20) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    });

    test('el reproductor se va y vuelve: se sigue grabando con la misma '
        'conexión, el reenganche no abre otra y empieza en una imagen '
        'completa, y lo grabado es un TS seguido', () async {
      final url = p.canal('1');
      final dueno = LiveRelay.newOwner();
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url, owner: dueno));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/a.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, keepAlive: true),
          isTrue);
      var r = (await LiveRelay.recording())!;
      expect((r.url, r.path, r.keepAlive, r.listening, r.retrying),
          (url, archivo, true, true, false));
      expect(LiveRelay.isRecording(url), isTrue);
      expect(LiveRelay.isRecording(p.canal('2')), isFalse);

      // El reproductor se cierra, como lo hace: corta lo suyo y suelta.
      LiveRelay.closeOwner(dueno);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => de('sola').isNotEmpty);
      expect(de('sola').single,
          {'url': url, 'path': archivo, 'motivo': 'cierre'});
      int escrito() => File(archivo).lengthSync();
      final solo = escrito();
      // Sola, a través de cortes del proveedor.
      final cortes = p.de('1').conexiones;
      await _hasta(() =>
          escrito() > solo + 188 * 3000 && p.de('1').conexiones >= cortes + 2);
      r = (await LiveRelay.recording())!;
      expect(r.listening, isFalse);
      expect(r.bytes, greaterThan(solo));
      expect(de('fin'), isEmpty);
      expect(p.de('1').maxVivas, 1);

      // Vuelve OTRO reproductor al mismo canal: ni una conexión más.
      final otro = LiveRelay.newOwner();
      final o2 = _Oyente();
      final vivas = <int>[];
      final mira = Timer.periodic(const Duration(milliseconds: 5),
          (_) => vivas.add(p.de('1').vivas));
      await o2.abre(LiveRelay.urlFor(url, owner: otro));
      await _hasta(() => o2.bytes > 188 * 40);
      mira.cancel();
      expect(o2.estado, 200);
      expect(p.de('1').maxVivas, 1, reason: 'nunca dos a la vez');
      expect(de('enganche').single, {'url': url, 'path': archivo});
      final ts = o2.principio.toBytes();
      expect(_pid(ts, 0), 0, reason: 'PAT');
      expect(_pid(ts, 188), _pmt, reason: 'PMT');
      expect(_pid(ts, 376), _video);
      expect(ts[376 + 1] & 0x40, isNot(0), reason: 'inicio de imagen');
      expect(ts[376 + 5] & 0x40, isNot(0), reason: 'imagen completa');
      expect((await LiveRelay.recording())!.listening, isTrue);

      // El canal es ahora del que volvió: el cierre del primero no le toca.
      LiveRelay.closeOwner(dueno);
      final antes = o2.bytes;
      await _hasta(() => o2.bytes > antes + 188 * 500);
      expect(de('sola'), hasLength(1));
      expect(o2.cerrado, isFalse);

      // La para la app con el reproductor puesto: él sigue viendo.
      final total = await LiveRelay.stopRecording(url);
      expect(await LiveRelay.recording(), isNull);
      expect(LiveRelay.isRecording(url), isFalse);
      final sigue = o2.bytes;
      await _hasta(() => o2.bytes > sigue + 188 * 500);
      expect(o2.cerrado, isFalse);
      o2.cierra();

      final grabado = File(archivo).readAsBytesSync();
      expect(grabado.length, total);
      expect(grabado.length % 188, 0);
      expect(_pid(grabado, 0), 0, reason: 'PAT');
      final s = _saltos(grabado);
      // ignore: avoid_print
      print('SOLA bytes=${grabado.length} video=${s.video}'
          ' conexiones=${p.de('1').conexiones} saltos=${(s.cc, s.serie, s.pcr)}');
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('fin'), isEmpty, reason: 'la paró la app: sin aviso');
      expect(p.de('1').maxVivas, 1);
    });

    test('parar una grabación sola cierra también la conexión', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/b.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, keepAlive: true),
          isTrue);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => de('sola').isNotEmpty);
      final antes = File(archivo).lengthSync();
      await _hasta(() => File(archivo).lengthSync() > antes + 188 * 500);
      final total = await LiveRelay.stopRecording(url);
      expect(total, File(archivo).lengthSync());
      expect(await LiveRelay.recording(), isNull);
      await _hasta(() => p.de('1').vivas == 0);
      final conexiones = p.de('1').conexiones;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(p.de('1').conexiones, conexiones, reason: 'nadie insiste');
      expect(de('fin'), isEmpty);
    });

    test('sin keepAlive, como siempre: el canal se cierra con el reproductor '
        'y la grabación acaba con «canal»', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/c.ts',
              reserveBytes: 0),
          isTrue);
      LiveRelay.closeAll();
      await _hasta(() => de('fin').isNotEmpty);
      expect(de('fin').single['motivo'], 'canal');
      expect(de('sola'), isEmpty);
      await _hasta(() => p.de('1').vivas == 0);
      expect(await LiveRelay.recording(), isNull);
      // Y al reproductor le llega lo mismo, sin la dirección ni la ruta.
      final fin = pasa.singleWhere((e) => e.$1 == 'grabación fin').$2;
      expect(fin.keys.toSet(), {'motivo', 'bytes', 'ms'});
      o.cierra();
    });

    test('ver OTRO canal mientras se graba: dos canales vivos, cada uno con '
        'su única conexión; si el otro falla, su fin dice que se grababa',
        () async {
      final a = p.canal('1'), b = p.canal('2');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(a));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/d.ts';
      expect(
          await LiveRelay.startRecording(a, archivo,
              reserveBytes: 0, keepAlive: true),
          isTrue);
      // Zapea a B.
      LiveRelay.closeAll();
      final o2 = _Oyente();
      await o2.abre(LiveRelay.urlFor(b));
      o.cierra();
      await _hasta(() => o2.bytes > 188 * 500);
      final antes = File(archivo).lengthSync();
      final visto = o2.bytes;
      await _hasta(() =>
          File(archivo).lengthSync() > antes + 188 * 2000 &&
          o2.bytes > visto + 188 * 2000);
      expect(p.de('1').vivas, 1);
      expect(p.de('2').vivas, 1);
      expect(p.de('1').maxVivas, 1);
      expect(p.de('2').maxVivas, 1);
      expect((await LiveRelay.recording())!.url, a);
      expect(de('fin'), isEmpty);
      expect(pasa.where((e) => e.$1 == 'fin'), isEmpty);

      // B deja de servir (como al pasarse de conexiones): su fin lo dice.
      p.solo = '2';
      p.estado = HttpStatus.forbidden;
      await _hasta(() => pasa.any((e) => e.$1 == 'fin'));
      final fin = pasa.firstWhere((e) => e.$1 == 'fin').$2;
      expect(fin['motivo'], 'estado');
      expect(fin['estado'], 403);
      expect(fin['grabando'], 1);
      o2.cierra();
      // Volver a A: enganche, sin conexión nueva.
      p.estado = HttpStatus.ok;
      final o3 = _Oyente();
      await o3.abre(LiveRelay.urlFor(a));
      await _hasta(() => o3.bytes > 0 || de('fin').isNotEmpty);
      expect(p.de('1').maxVivas, 1);
      await LiveRelay.stopRecording(a);
      o3.cierra();
    });

    test('un canal que no es un flujo continuo: «directo» dice de qué canal '
        'es', () async {
      p.lista = true;
      final url = p.canal('7');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => pasa.any((e) => e.$1 == 'directo'));
      final directo = pasa.singleWhere((e) => e.$1 == 'directo').$2;
      // De qué canal es, sin su dirección (esto va al registro).
      expect(directo['canal'], LiveRelay.channelKey(url));
      expect(LiveRelay.channelKey(url), isNot(LiveRelay.channelKey('$url/')));
      // Un número de orden de esta ejecución: nada que salga de la dirección
      // (ni de la cuenta), ni que valga en otra ejecución.
      expect(LiveRelay.channelKey(url), matches(RegExp(r'^c\d{1,4}$')));
      expect(LiveRelay.channelKey('http://otro.example/a/b/9'),
          matches(RegExp(r'^c\d{1,4}$')));
      expect('$directo', isNot(contains('127.0.0.1')));
      expect('$directo', isNot(contains('/u/p/')));
      expect(directo['motivo'], 'application/vnd.apple.mpegurl');
      // Y un canal así no se graba por el relevo, ni abriéndolo él.
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/l.ts',
              reserveBytes: 0, open: true),
          isFalse);
      expect(File('${carpeta.path}/l.ts').existsSync(), isFalse);
      o.cierra();
    });

    test('sin grabación, el fin de un canal no dice «grabando»', () async {
      p.estado = HttpStatus.forbidden;
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(p.canal('1')));
      expect(o.estado, 403);
      expect(pasa.where((e) => e.$2.containsKey('grabando')), isEmpty);
    });

    test('el proveedor se cae grabando sola: insiste con una conexión cada '
        'vez, lo dice, y al volver sigue el mismo archivo sin saltos',
        () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/e.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0,
              keepAlive: true,
              giveUpAfter: const Duration(minutes: 5)),
          isTrue);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => de('sola').isNotEmpty);
      p.estado = HttpStatus.serviceUnavailable;
      await _hasta(() => de('espera').isNotEmpty, 30);
      expect((await LiveRelay.recording())!.retrying, isTrue);
      expect(de('fin'), isEmpty);
      final caido = File(archivo).lengthSync();
      p.estado = HttpStatus.ok;
      await _hasta(() => de('vuelve').isNotEmpty, 40);
      await _hasta(() => File(archivo).lengthSync() > caido + 188 * 2000);
      expect((await LiveRelay.recording())!.retrying, isFalse);
      final total = await LiveRelay.stopRecording(url);
      final grabado = File(archivo).readAsBytesSync();
      expect(grabado.length, total);
      final s = _saltos(grabado);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(p.de('1').maxVivas, 1);
      expect(de('fin'), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('el proveedor se cae con el reproductor puesto, y él vuelve a pedir '
        'el canal DURANTE la caída: se le suelta, se engancha sin gastar '
        'conexiones, y cuando vuelven los datos ve el canal', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/m.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0,
              keepAlive: true,
              giveUpAfter: const Duration(minutes: 5)),
          isTrue);
      // Se cae con el reproductor enganchado: donde el relevo se rendiría,
      // solo se le suelta; la grabación insiste.
      p.estado = HttpStatus.serviceUnavailable;
      await _hasta(() => de('espera').isNotEmpty, 30);
      await _hasta(() => o.cerrado);
      expect(de('sola').single['motivo'], 'espera');
      expect(de('fin'), isEmpty);
      expect(pasa.where((e) => e.$1 == 'fin').single.$2['motivo'],
          'sin_respuesta');
      o.cierra();

      // El reproductor reabre el canal en plena caída: se engancha al canal
      // vivo. Contesta 200 y late, sin una sola petición suya al proveedor.
      final o2 = _Oyente();
      await o2.abre(LiveRelay.urlFor(url));
      expect(o2.estado, 200);
      await _hasta(() => de('enganche').isNotEmpty);
      var r = (await LiveRelay.recording())!;
      expect((r.listening, r.retrying), (true, true));
      await _hasta(() => o2.bytes >= 188 * 3, 10);
      final latido = o2.principio.toBytes();
      for (var i = 0; i + 188 <= latido.length; i += 188) {
        expect(_pid(latido, i), 0x1fff, reason: 'solo relleno: no hay canal');
      }
      expect(p.de('1').vivas, 0);
      expect(p.de('1').maxVivas, 1);
      expect(o2.cerrado, isFalse);

      // Vuelven los datos con él enganchado: le llega el canal, desde las
      // tablas y una imagen completa, por la misma y única conexión.
      p.estado = HttpStatus.ok;
      await _hasta(() => de('vuelve').isNotEmpty, 40);
      final o3 = _Oyente();
      if (o2.cerrado) {
        // Tardó más que su paciencia (25 s): reabre, como haría él.
        await o3.abre(LiveRelay.urlFor(url));
      }
      final ve = o2.cerrado ? o3 : o2;
      final antes = ve.bytes;
      await _hasta(() => ve.bytes > antes + 188 * 2000, 30);
      expect(p.de('1').maxVivas, 1, reason: 'nunca dos a la vez');
      r = (await LiveRelay.recording())!;
      expect((r.listening, r.retrying), (true, false));
      final total = await LiveRelay.stopRecording(url);
      final grabado = File(archivo).readAsBytesSync();
      expect(grabado.length, total);
      final s = _saltos(grabado);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('fin'), isEmpty);
      ve.cierra();
    }, timeout: const Timeout(Duration(seconds: 150)));

    test('si el proveedor no vuelve en el plazo que fija la app, acaba con '
        '«proveedor» y se cierra todo', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/f.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0,
              keepAlive: true,
              giveUpAfter: const Duration(seconds: 6)),
          isTrue);
      await _hasta(() => File(archivo).lengthSync() > 0);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => de('sola').isNotEmpty);
      p.estado = HttpStatus.serviceUnavailable;
      await _hasta(() => de('fin').isNotEmpty, 40);
      final fin = de('fin').single;
      expect(fin['motivo'], 'proveedor');
      expect(fin['url'], url);
      expect(fin['path'], archivo);
      expect(fin['bytes'], File(archivo).lengthSync());
      expect(fin.containsKey('estado'), isFalse);
      expect(await LiveRelay.recording(), isNull);
      final conexiones = p.de('1').conexiones;
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(p.de('1').conexiones, conexiones, reason: 'ya no insiste');
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('un proveedor que rechaza (403) una y otra vez grabando sola acaba '
        'la grabación, con su código, pero no a la primera', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/g.ts',
              reserveBytes: 0, keepAlive: true),
          isTrue);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => de('sola').isNotEmpty);
      p.estado = HttpStatus.forbidden;
      final reloj = Stopwatch()..start();
      final antes = p.de('1').conexiones;
      await _hasta(() => de('fin').isNotEmpty, 40);
      expect(de('fin').single['motivo'], 'proveedor');
      expect(de('fin').single['estado'], 403);
      // Un rechazo pasajero de unos segundos no la habría acabado.
      expect(reloj.elapsed.inSeconds, greaterThanOrEqualTo(5));
      expect(p.de('1').conexiones - antes, greaterThanOrEqualTo(5));
      expect(await LiveRelay.recording(), isNull);
    });

    test('un reproductor que no lee (pausa larga) no frena la grabación: se '
        'le suelta, y se dice por qué', () async {
      p.tanda = 200;
      p.corte = 1 << 30;
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/h.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, keepAlive: true),
          isTrue);
      o.pausa();
      await _hasta(() => de('sola').isNotEmpty, 60);
      expect(de('sola').single['motivo'], 'pausa');
      final antes = File(archivo).lengthSync();
      expect(antes, greaterThan(16 << 20));
      await _hasta(() => File(archivo).lengthSync() > antes + (1 << 20));
      expect(de('fin'), isEmpty);
      expect(p.de('1').maxVivas, 1);
      expect((await LiveRelay.recording())!.listening, isFalse);
      await LiveRelay.stopRecording(url);
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('sin keepAlive tampoco: con el reproductor en pausa la grabación '
        'sigue creciendo; al reanudar se reengancha sin otra conexión, y al '
        'cerrarse el reproductor acaba con «canal»', () async {
      p.tanda = 200;
      p.corte = 1 << 30;
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/p.ts';
      expect(await LiveRelay.startRecording(url, archivo, reserveBytes: 0),
          isTrue);
      o.pausa();
      // Nada más pausar ya no frena: el archivo crece sin esperar a nadie.
      var antes = File(archivo).lengthSync();
      for (var i = 0; i < 3; i++) {
        await _hasta(() => File(archivo).lengthSync() > antes + (2 << 20));
        antes = File(archivo).lengthSync();
      }
      await _hasta(() => de('sola').isNotEmpty, 60);
      expect(de('sola').single['motivo'], 'pausa');
      antes = File(archivo).lengthSync();
      await _hasta(() => File(archivo).lengthSync() > antes + (1 << 20));
      expect(de('fin'), isEmpty);
      // Reanuda: el reproductor reabre el canal.
      o.cierra();
      final o2 = _Oyente();
      await o2.abre(LiveRelay.urlFor(url));
      await _hasta(() => o2.bytes > 188 * 40);
      expect(de('enganche'), hasLength(1));
      expect(p.de('1').conexiones, 1);
      expect(p.de('1').maxVivas, 1);
      expect(de('fin'), isEmpty);
      // Y se cierra: la grabación era de las que mueren con él.
      LiveRelay.closeAll();
      await _hasta(() => de('fin').isNotEmpty);
      expect(de('fin').single['motivo'], 'canal');
      expect(de('fin').single['path'], archivo);
      expect(de('fin').single['url'], url);
      await _hasta(() => p.de('1').vivas == 0);
      o2.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('sin keepAlive y en pausa: si el reproductor se cierra, la '
        'grabación acaba con «canal» y no queda conexión', () async {
      p.tanda = 200;
      p.corte = 1 << 30;
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/q.ts',
              reserveBytes: 0),
          isTrue);
      o.pausa();
      await _hasta(() => de('sola').isNotEmpty, 60);
      LiveRelay.closeAll();
      await _hasta(() => de('fin').isNotEmpty);
      expect(de('fin').single['motivo'], 'canal');
      await _hasta(() => p.de('1').vivas == 0);
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('si no se puede empezar, no queda un archivo vacío', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/v.ts';
      // Sin sitio.
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 1000, freeBytes: 10),
          isFalse);
      expect(File(archivo).existsSync(), isFalse);
      // Dos órdenes a la vez: una graba, la otra no deja nada.
      final otro = '${carpeta.path}/w.ts';
      final dos = await Future.wait([
        LiveRelay.startRecording(url, archivo, reserveBytes: 0),
        LiveRelay.startRecording(url, otro, reserveBytes: 0),
      ]);
      expect(dos, [true, false]);
      expect(File(otro).existsSync(), isFalse);
      expect((await LiveRelay.recording())!.path, archivo);
      await LiveRelay.stopRecording(url);
      o.cierra();
    });

    test('un rechazo suelto al reconectar no acaba la grabación', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      final archivo = '${carpeta.path}/r.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, keepAlive: true),
          isTrue);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => de('sola').isNotEmpty);
      // Cuatro 403 seguidos (los tres intentos rápidos y uno más), y vuelve.
      final antes = p.de('1').conexiones;
      p.rechazos = 4;
      await _hasta(() => p.rechazos == 0 && p.de('1').conexiones >= antes + 6,
          30);
      final tras = File(archivo).lengthSync();
      await _hasta(() => File(archivo).lengthSync() > tras + 188 * 2000);
      expect(de('fin'), isEmpty);
      expect((await LiveRelay.recording())!.retrying, isFalse);
      final total = await LiveRelay.stopRecording(url);
      final grabado = File(archivo).readAsBytesSync();
      expect(grabado.length, total);
      final s = _saltos(grabado);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(p.de('1').maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('el archivo empieza siempre en una imagen completa, con las tablas '
        'por delante', () async {
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      for (var n = 0; n < 5; n++) {
        final archivo = '${carpeta.path}/s$n.ts';
        // A mitad de emisión, cada vez en un punto distinto.
        await Future<void>.delayed(Duration(milliseconds: 37 * n + 11));
        expect(await LiveRelay.startRecording(url, archivo, reserveBytes: 0),
            isTrue);
        await _hasta(() => File(archivo).lengthSync() > 188 * 300);
        await LiveRelay.stopRecording(url);
        final ts = File(archivo).readAsBytesSync();
        expect(_pid(ts, 0), 0, reason: 'PAT ($n)');
        expect(_pid(ts, 188), _pmt, reason: 'PMT ($n)');
        expect(_pid(ts, 376), _video, reason: 'vídeo ($n)');
        expect(ts[376 + 1] & 0x40, isNot(0), reason: 'inicio de imagen ($n)');
        expect(ts[376 + 5] & 0x40, isNot(0), reason: 'imagen completa ($n)');
        final s = _saltos(ts);
        expect((s.cc, s.serie, s.pcr), (0, 0, 0), reason: '$n');
      }
      o.cierra();
    });

    test('seguir en otro archivo (partes) sin cerrar la conexión: el cambio '
        'cae en una imagen completa y entre partes no falta ni sobra nada',
        () async {
      final url = p.canal('1');
      final a = '${carpeta.path}/t1.ts', b = '${carpeta.path}/t2.ts';
      expect(await LiveRelay.rotateRecording(url, b), isFalse,
          reason: 'no se graba');
      expect(
          await LiveRelay.startRecording(url, a, reserveBytes: 0, open: true),
          isTrue);
      await _hasta(() => File(a).lengthSync() > 188 * 2000);
      expect(await LiveRelay.rotateRecording(url, b), isTrue);
      await _hasta(() => de('parte').isNotEmpty);
      final parte = de('parte').single;
      // Lo que va al registro (por `onEvent`) no lleva ni direcciones ni
      // rutas: tampoco la de la parte que sigue.
      final alRegistro = [
        for (final e in pasa)
          if (e.$1 == 'grabación parte') e.$2
      ].single;
      expect(alRegistro.keys.toSet().intersection({'url', 'path', 'siguiente'}),
          isEmpty);
      expect('$alRegistro', isNot(contains(carpeta.path)));
      expect(parte['url'], url);
      expect(parte['path'], a);
      expect(parte['siguiente'], b);
      expect(parte['bytes'], File(a).lengthSync());
      expect((await LiveRelay.recording())!.path, b);
      await _hasta(() => File(b).lengthSync() > 188 * 2000);
      expect(p.de('1').maxVivas, 1);
      final total = await LiveRelay.stopRecording(url);
      final t1 = File(a).readAsBytesSync(), t2 = File(b).readAsBytesSync();
      expect(t2.length, total);
      for (final ts in [t1, t2]) {
        expect(_pid(ts, 0), 0, reason: 'PAT');
        expect(_pid(ts, 188), _pmt, reason: 'PMT');
        expect(ts[376 + 5] & 0x40, isNot(0), reason: 'imagen completa');
        final s = _saltos(ts);
        expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      }
      // Seguidas: el vídeo de las dos, una detrás de otra, no tiene saltos.
      final s = _saltos(Uint8List.fromList([...t1, ...t2]));
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('fin'), isEmpty);
    });

    test('con tope por parte el relevo parte solo: ningún archivo pasa del '
        'tope, cada uno se abre solo y seguidos no tienen saltos', () async {
      const tope = 600000;
      LiveRelay.minPartBytes = 100000;
      final url = p.canal('1');
      final primero = '${carpeta.path}/m.ts';
      expect(
          await LiveRelay.startRecording(url, primero,
              reserveBytes: 0, open: true, maxPartBytes: tope),
          isTrue);
      await _hasta(() => de('parte').length >= 3, 40);
      final ultima = await LiveRelay.stopRecording(url);
      final partes = de('parte');
      final archivos = [
        primero,
        for (var n = 2; n <= partes.length + 1; n++)
          '${carpeta.path}/m.part${'$n'.padLeft(3, '0')}.ts',
      ];
      for (var i = 0; i < partes.length; i++) {
        expect(partes[i]['path'], archivos[i]);
        expect(partes[i]['siguiente'], archivos[i + 1]);
        expect(partes[i]['bytes'], File(archivos[i]).lengthSync());
      }
      expect(File(archivos.last).lengthSync(), ultima);
      final todo = BytesBuilder();
      for (final archivo in archivos) {
        final ts = File(archivo).readAsBytesSync();
        expect(ts.length, lessThanOrEqualTo(tope), reason: archivo);
        if (archivo != archivos.last) {
          expect(ts.length, greaterThan(tope ~/ 2), reason: archivo);
        }
        expect(_pid(ts, 0), 0, reason: 'PAT');
        expect(_pid(ts, 188), _pmt, reason: 'PMT');
        expect(ts[376 + 5] & 0x40, isNot(0), reason: 'imagen completa');
        todo.add(ts);
      }
      final s = _saltos(todo.toBytes());
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('fin'), isEmpty);
      expect(p.de('1').maxVivas, 1);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('parar mientras aún arranca una grabación con open: no llega a '
        'grabar, no queda conexión ni archivo', () async {
      p.retraso = 400;
      final url = p.canal('1');
      final archivo = '${carpeta.path}/u.ts';
      final empieza =
          LiveRelay.startRecording(url, archivo, reserveBytes: 0, open: true);
      expect(await LiveRelay.stopRecording(url), 0);
      expect(await empieza, isFalse);
      expect(await LiveRelay.recording(), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(p.de('1').vivas, 0);
      expect(File(archivo).existsSync(), isFalse);
      expect(await LiveRelay.recording(), isNull);
      // Y se puede empezar de nuevo.
      p.retraso = 0;
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, open: true),
          isTrue);
      await LiveRelay.stopRecording(url);
    });

    test('si la respuesta no llega a tiempo, startRecording dice que no y '
        'nada empieza después: ni grabación, ni conexión, ni archivo',
        () async {
      p.retraso = 1500;
      LiveRelay.recordingPatience = const Duration(milliseconds: 300);
      final url = p.canal('1');
      final archivo = '${carpeta.path}/x.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, open: true),
          isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 3000));
      expect(await LiveRelay.recording(), isNull);
      expect(p.de('1').vivas, 0);
      expect(File(archivo).existsSync(), isFalse);
      expect(de('fin'), isEmpty);
    });

    test('pedir grabar con el canal aún abriéndose espera a que abra',
        () async {
      p.retraso = 600;
      final url = p.canal('1');
      final o = _Oyente();
      final abre = o.abre(LiveRelay.urlFor(url));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final archivo = '${carpeta.path}/y.ts';
      expect(await LiveRelay.startRecording(url, archivo, reserveBytes: 0),
          isTrue);
      await abre;
      await _hasta(() => File(archivo).lengthSync() > 188 * 300);
      expect(p.de('1').conexiones, 1);
      await LiveRelay.stopRecording(url);
      o.cierra();
    });

    test('parar mientras se espera a que el canal abra: la grabación no '
        'arranca después', () async {
      p.retraso = 700;
      final url = p.canal('1');
      final o = _Oyente();
      final abre = o.abre(LiveRelay.urlFor(url));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final archivo = '${carpeta.path}/n.ts';
      final empieza =
          LiveRelay.startRecording(url, archivo, reserveBytes: 0);
      expect(await LiveRelay.stopRecording(url), 0);
      expect(await empieza, isFalse);
      await abre;
      await _hasta(() => o.bytes > 188 * 500);
      expect(await LiveRelay.recording(), isNull);
      expect(LiveRelay.isRecording(url), isFalse);
      expect(File(archivo).existsSync(), isFalse);
      // El canal sigue, y se puede grabar de verdad.
      expect(await LiveRelay.startRecording(url, archivo, reserveBytes: 0),
          isTrue);
      await LiveRelay.stopRecording(url);
      o.cierra();
    });

    test('si quien pide grabar deja de esperar mientras el canal abre, la '
        'grabación no arranca después', () async {
      p.retraso = 1200;
      LiveRelay.recordingPatience = const Duration(milliseconds: 300);
      final url = p.canal('1');
      final o = _Oyente();
      final abre = o.abre(LiveRelay.urlFor(url));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final archivo = '${carpeta.path}/o.ts';
      expect(await LiveRelay.startRecording(url, archivo, reserveBytes: 0),
          isFalse);
      await abre;
      await _hasta(() => o.bytes > 188 * 500);
      expect(await LiveRelay.recording(), isNull);
      expect(File(archivo).existsSync(), isFalse);
      o.cierra();
    });

    test('un canal que no llega a abrir (rechazo): pedir grabarlo mientras '
        'tanto contesta que no, sin quedarse esperando', () async {
      p.retraso = 500;
      p.estado = HttpStatus.forbidden;
      final url = p.canal('1');
      final o = _Oyente();
      final abre = o.abre(LiveRelay.urlFor(url));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final reloj = Stopwatch()..start();
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/q2.ts',
              reserveBytes: 0),
          isFalse);
      expect(reloj.elapsed.inSeconds, lessThan(5));
      await abre;
      expect(o.estado, 403);
      expect(await LiveRelay.recording(), isNull);
    });

    test('parar antes de la primera imagen completa no deja un archivo '
        'vacío; y mientras arranca con open ya consta que se graba',
        () async {
      p.retraso = 500;
      // Un flujo que no marca sus imágenes completas: se tarda 2 s en dar
      // con dónde empezar.
      _claves = false;
      final url = p.canal('1');
      final archivo = '${carpeta.path}/e0.ts';
      final empieza =
          LiveRelay.startRecording(url, archivo, reserveBytes: 0, open: true);
      expect(LiveRelay.isRecording(url), isTrue, reason: 'conexión tomada');
      expect(await empieza, isTrue);
      expect(File(archivo).existsSync(), isTrue);
      expect(await LiveRelay.stopRecording(url), 0);
      expect(File(archivo).existsSync(), isFalse);
      expect(LiveRelay.isRecording(url), isFalse);
      // Y si no arranca, deja de constar.
      p.estado = HttpStatus.forbidden;
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, open: true),
          isFalse);
      expect(LiveRelay.isRecording(url), isFalse);
    });

    test('si el relevo se muere grabando, quien lleva la grabación se entera',
        () async {
      final url = p.canal('1');
      final archivo = '${carpeta.path}/z.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, open: true),
          isTrue);
      await _hasta(() => File(archivo).lengthSync() > 188 * 300);
      LiveRelay.crash();
      await _hasta(() => de('fin').isNotEmpty);
      final fin = de('fin').single;
      expect(fin['motivo'], 'error');
      expect(fin['url'], url);
      expect(fin['path'], archivo);
      expect(fin['bytes'], File(archivo).lengthSync());
      expect(await LiveRelay.recording(), isNull);
    });

    test('open: una grabación programada abre ella el canal, sin '
        'reproductor; si luego llega uno, se engancha sin otra conexión',
        () async {
      final url = p.canal('1');
      final archivo = '${carpeta.path}/i.ts';
      // Sin open, un canal que nadie ha abierto no se graba.
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, keepAlive: true),
          isFalse);
      expect(p.de('1').conexiones, 0);
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, open: true),
          isTrue);
      final r = (await LiveRelay.recording())!;
      expect((r.url, r.keepAlive, r.listening), (url, true, false));
      await _hasta(() => File(archivo).lengthSync() > 188 * 3000);
      expect(p.de('1').maxVivas, 1);
      // Una a la vez.
      expect(
          await LiveRelay.startRecording(p.canal('2'), '${carpeta.path}/j.ts',
              reserveBytes: 0, open: true),
          isFalse);
      expect(p.de('2').conexiones, 0);

      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 188 * 40);
      expect(p.de('1').maxVivas, 1);
      expect(de('enganche'), hasLength(1));
      final total = await LiveRelay.stopRecording(url);
      final grabado = File(archivo).readAsBytesSync();
      expect(grabado.length, total);
      expect(_pid(grabado, 0), 0, reason: 'PAT');
      final s = _saltos(grabado);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      o.cierra();
    });

    test('open con un proveedor que no da vídeo: no se graba, no queda '
        'ninguna conexión y se puede volver a intentar', () async {
      final url = p.canal('1');
      p.pagina = true;
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/k.ts',
              reserveBytes: 0, open: true),
          isFalse);
      expect(await LiveRelay.recording(), isNull);
      expect(p.de('1').conexiones, 1);
      expect(p.de('1').vivas, 0);
      p.pagina = false;
      p.estado = HttpStatus.forbidden;
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/k.ts',
              reserveBytes: 0, open: true),
          isFalse);
      p.estado = HttpStatus.ok;
      expect(
          await LiveRelay.startRecording(url, '${carpeta.path}/k.ts',
              reserveBytes: 0, open: true),
          isTrue);
      await LiveRelay.stopRecording(url);
      await _hasta(() => p.de('1').vivas == 0);
    });

    /// Los trozos de los anillos que haya en [raiz].
    List<File> trozos(String raiz) {
      // El anillo puede estar borrando lo suyo mientras se mira: lo que ya no
      // está no cuenta (quien espera vuelve a mirar).
      final List<FileSystemEntity> todo;
      try {
        if (!Directory(raiz).existsSync()) return [];
        todo = Directory(raiz).listSync(recursive: true);
      } on FileSystemException {
        return [];
      }
      return [
        for (final e in todo)
          if (e is File &&
              e.path.contains('/${TsRing.folder}/') &&
              e.path.endsWith('.ts') &&
              TsRing.name.hasMatch(e.parent.path.split('/').last))
            e,
      ];
    }

    test('con lo ya visto guardado, grabar «desde hace un rato» empieza por '
        'lo de antes y sigue con lo nuevo sin costura; al cerrar el canal no '
        'queda nada del anillo', () async {
      final raiz = '${carpeta.path}/anillo';
      // Restos de otra ejecución del relevo, y cosas que no son suyas.
      final casa = '$raiz/${TsRing.folder}';
      final viejo = Directory('$casa/r-1-abc-0')..createSync(recursive: true);
      File('$casa/${TsRing.marker}').createSync();
      File('${viejo.path}/000000.ts').writeAsBytesSync([1, 2, 3]);
      await _envejece(viejo, '2 hours ago');
      final ajenas = [
        '$raiz/r-fotos/playa.ts',
        '$raiz/r-9-abc-0/mio.ts',
        '$casa/r-fotos/otra.ts',
        '$casa/notas.txt',
      ];
      for (final ajena in ajenas) {
        File(ajena)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('del usuario');
        await Process.run('touch', ['-d', '2 hours ago', File(ajena).parent.path]);
      }
      LiveRelay.ringChunkBytes = 300000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.keepBack(const Duration(seconds: 60),
          directory: raiz, maxBytes: 200 << 20, reserveBytes: 0);
      final url = p.canal('1');
      expect(await LiveRelay.kept(url), Duration.zero);
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 0);
      // Unos segundos viendo, con cortes del proveedor por medio.
      await _hasta(() => p.de('1').conexiones >= 4, 30);
      var guardado = Duration.zero;
      final reloj = Stopwatch()..start();
      while (guardado.inMilliseconds < 3000 && reloj.elapsed.inSeconds < 30) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        guardado = await LiveRelay.kept(url);
      }
      expect(guardado.inMilliseconds, greaterThanOrEqualTo(3000));
      expect(trozos(raiz).length, greaterThan(3));
      await _hasta(() => !viejo.existsSync());
      for (final ajena in ajenas) {
        expect(File(ajena).readAsStringSync(), 'del usuario', reason: ajena);
      }

      final emitido = p.de('1').emitido;
      final archivo = '${carpeta.path}/atras.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, backlog: const Duration(seconds: 2)),
          isTrue);
      // Sigue un rato, con más cortes.
      final antes = p.de('1').conexiones;
      await _hasta(() => p.de('1').conexiones >= antes + 2, 30);
      final total = await LiveRelay.stopRecording(url);
      final ts = File(archivo).readAsBytesSync();
      expect(ts.length, total);
      expect(_pid(ts, 0), 0, reason: 'PAT');
      expect(_pid(ts, 188), _pmt, reason: 'PMT');
      expect(_pid(ts, 376), _video);
      expect(ts[376 + 5] & 0x40, isNot(0), reason: 'imagen completa');
      final primera =
          ByteData.sublistView(ts, 376, 376 + 188).getUint32(12) ~/ 8;
      var ultima = 0;
      for (var i = ts.length - 188; i >= 0; i -= 188) {
        if (_pid(ts, i) != _video) continue;
        final conPcr = ts[i + 3] & 0x20 != 0;
        ultima = ByteData.sublistView(ts, i, i + 188)
                .getUint32(conPcr ? 12 : 4) ~/
            8;
        break;
      }
      // ignore: avoid_print
      print('ATRAS primera=$primera al_pedir=$emitido ultima=$ultima'
          ' guardado_ms=${guardado.inMilliseconds} bytes=${ts.length}');
      // Lo de antes de pedirlo: bastante más que la ráfaga de 100 fotogramas
      // que el proveedor repite al reconectar.
      expect(primera, lessThan(emitido - 300));
      expect(ultima, greaterThan(emitido));
      final s = _saltos(ts);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('fin'), isEmpty);
      expect(graba.where((e) => e.$1 == 'anillo'), isEmpty);
      expect(p.de('1').maxVivas, 1);

      // Grabando no se escribe dos veces; al acabar vuelve a guardarse.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect((await LiveRelay.kept(url)).inMilliseconds, greaterThan(500));
      // Lo que dura lo grabado cuenta lo de antes.
      final otro = '${carpeta.path}/atras2.ts';
      expect(
          await LiveRelay.startRecording(url, otro,
              reserveBytes: 0, backlog: const Duration(seconds: 30)),
          isTrue);
      expect((await LiveRelay.recording())!.ms, greaterThan(400));
      await LiveRelay.stopRecording(url);
      LiveRelay.closeAll();
      o.cierra();
      await _hasta(() => trozos(raiz).isEmpty);
      for (final ajena in ajenas) {
        expect(File(ajena).readAsStringSync(), 'del usuario', reason: ajena);
      }
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('parar a media copia de lo ya visto no deja fuera lo más reciente',
        () async {
      final raiz = '${carpeta.path}/anillo';
      p.tanda = 50;
      p.corte = 1 << 30;
      LiveRelay.ringChunkBytes = 500000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.keepBack(const Duration(seconds: 60),
          directory: raiz, maxBytes: 500 << 20, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 30 << 20, 40);
      final archivo = '${carpeta.path}/media.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, backlog: const Duration(seconds: 60)),
          isTrue);
      // Nada más empezar, con la copia a medias.
      final alParar = p.de('1').emitido;
      final total = await LiveRelay.stopRecording(url);
      final ts = File(archivo).readAsBytesSync();
      expect(ts.length, total);
      expect(ts.length, greaterThan(20 << 20), reason: 'todo lo guardado');
      var ultima = 0;
      for (var i = ts.length - 188; i >= 0; i -= 188) {
        if (_pid(ts, i) != _video) continue;
        final conPcr = ts[i + 3] & 0x20 != 0;
        ultima = ByteData.sublistView(ts, i, i + 188)
                .getUint32(conPcr ? 12 : 4) ~/
            8;
        break;
      }
      // Hasta lo que se estaba entregando al parar (el proveedor lleva algo
      // por delante de lo que ha llegado).
      expect(ultima, greaterThan(alParar - 1500));
      final s = _saltos(ts);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('aviso'), isEmpty);
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('parar con la copia de lo ya visto LENTA (más de 10 s) devuelve '
        'el tamaño de verdad, y hasta entonces el canal cuenta como grabando',
        () async {
      final raiz = '${carpeta.path}/anillo';
      p.tanda = 50;
      p.corte = 1 << 30;
      LiveRelay.ringChunkBytes = 500000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.ringReadDelayMs = 300;
      addTearDown(() => LiveRelay.ringReadDelayMs = 0);
      LiveRelay.keepBack(const Duration(seconds: 60),
          directory: raiz, maxBytes: 500 << 20, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 30 << 20, 40);
      final archivo = '${carpeta.path}/lenta.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, backlog: const Duration(seconds: 60)),
          isTrue);
      final reloj = Stopwatch()..start();
      int? total;
      unawaited(LiveRelay.stopRecording(url).then((n) => total = n));
      // Pasados los 10 s de una pregunta normal sigue cerrando: la conexión
      // es suya y nadie debe creerla libre.
      await Future<void>.delayed(const Duration(seconds: 11));
      expect(total, isNull, reason: 'aún copiando');
      expect(LiveRelay.isRecording(url), isTrue);
      await _hasta(() => total != null, 50);
      expect(reloj.elapsed.inSeconds, greaterThan(11));
      expect(LiveRelay.isRecording(url), isFalse);
      final ts = File(archivo).readAsBytesSync();
      expect(total, ts.length);
      expect(ts.length, greaterThan(20 << 20), reason: 'todo lo guardado');
      final s = _saltos(ts);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(de('aviso'), isEmpty);
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 150)));

    test('si la parada no contesta a tiempo, el canal sigue contando como '
        'grabando hasta que el relevo suelta de verdad', () async {
      final raiz = '${carpeta.path}/anillo';
      p.tanda = 50;
      p.corte = 1 << 30;
      LiveRelay.ringChunkBytes = 500000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.ringReadDelayMs = 200;
      LiveRelay.stopPatience = const Duration(seconds: 1);
      addTearDown(() {
        LiveRelay.ringReadDelayMs = 0;
        LiveRelay.stopPatience = const Duration(seconds: 60);
      });
      LiveRelay.keepBack(const Duration(seconds: 60),
          directory: raiz, maxBytes: 500 << 20, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 15 << 20, 40);
      final archivo = '${carpeta.path}/tarde.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, backlog: const Duration(seconds: 60)),
          isTrue);
      expect(await LiveRelay.stopRecording(url), 0, reason: 'no contestó');
      expect(LiveRelay.isRecording(url), isTrue, reason: 'sigue cerrando');
      await _hasta(() => !LiveRelay.isRecording(url), 40);
      expect(File(archivo).lengthSync(), greaterThan(10 << 20));
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('keepBack(cero) deja de guardar también en el canal abierto y '
        'borra lo suyo', () async {
      final raiz = '${carpeta.path}/anillo';
      LiveRelay.ringChunkBytes = 200000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.keepBack(const Duration(minutes: 1),
          directory: raiz, maxBytes: 100 << 20, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => trozos(raiz).length >= 3);
      LiveRelay.keepBack(Duration.zero,
          directory: '', maxBytes: 0, reserveBytes: 0);
      await _hasta(() => trozos(raiz).isEmpty);
      expect(await LiveRelay.kept(url), Duration.zero);
      final antes = o.bytes;
      await _hasta(() => o.bytes > antes + (1 << 20));
      expect(trozos(raiz), isEmpty);
      o.cierra();
    });

    test('un anillo que no puede escribir lo dice («error») y el canal '
        'sigue', () async {
      final estorbo = File('${carpeta.path}/estorbo')..writeAsStringSync('x');
      LiveRelay.keepBack(const Duration(minutes: 1),
          directory: estorbo.path, maxBytes: 1 << 30, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => graba.any((e) => e.$1 == 'anillo'));
      expect(graba.firstWhere((e) => e.$1 == 'anillo').$2,
          {'url': url, 'motivo': 'error'});
      final antes = o.bytes;
      await _hasta(() => o.bytes > antes + (1 << 20));
      expect(await LiveRelay.kept(url), Duration.zero);
      o.cierra();
    });

    test('con el reproductor YA en pausa: grabar (también «desde hace un '
        'rato») no se queda esperándole', () async {
      final raiz = '${carpeta.path}/anillo';
      LiveRelay.ringChunkBytes = 300000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.keepBack(const Duration(seconds: 60),
          directory: raiz, maxBytes: 200 << 20, reserveBytes: 0);
      p.tanda = 50;
      p.corte = 1 << 30;
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 4 << 20);
      // En pausa: deja de leer, y el relevo deja de leer del proveedor.
      o.pausa();
      var emitido = -1;
      await _hasta(() {
        final parado = p.de('1').emitido == emitido;
        emitido = p.de('1').emitido;
        return parado;
      }, 30);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(p.de('1').emitido, emitido, reason: 'parado por la pausa');
      final guardado = await LiveRelay.kept(url);
      expect(guardado.inMilliseconds, greaterThan(0));

      final archivo = '${carpeta.path}/pausa.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, backlog: const Duration(seconds: 30)),
          isTrue);
      // Lo de antes entra, y lo nuevo también: el proveedor vuelve a emitir.
      await _hasta(() => p.de('1').emitido > emitido + 3000, 30);
      await _hasta(() => File(archivo).lengthSync() > 5 << 20, 30);
      expect(de('fin'), isEmpty);
      expect(de('sola').single['motivo'], 'pausa');
      final total = await LiveRelay.stopRecording(url);
      final ts = File(archivo).readAsBytesSync();
      expect(ts.length, total);
      expect(_pid(ts, 0), 0, reason: 'PAT');
      expect(ts[376 + 5] & 0x40, isNot(0), reason: 'imagen completa');
      final primera =
          ByteData.sublistView(ts, 376, 376 + 188).getUint32(12) ~/ 8;
      expect(primera, lessThan(emitido - 500), reason: 'lo ya visto');
      final s = _saltos(ts);
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(p.de('1').maxVivas, 1);
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('el anillo no pasa de su tope: se va borrando lo más antiguo',
        () async {
      final raiz = '${carpeta.path}/anillo';
      LiveRelay.ringChunkBytes = 200000;
      LiveRelay.ringChunkMs = 1000;
      LiveRelay.keepBack(const Duration(minutes: 10),
          directory: raiz, maxBytes: 1500000, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 12 << 20, 40);
      int ocupa() => trozos(raiz).fold(0, (n, f) => n + f.lengthSync());
      expect(ocupa(), lessThan(1500000 + 3 * 300000));
      expect(ocupa(), greaterThan(500000));
      expect(trozos(raiz).first.path, isNot(endsWith('000000.ts')));
      o.cierra();
      LiveRelay.closeAll();
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('sin keepBack no se escribe nada, y backlog no cambia nada',
        () async {
      final raiz = '${carpeta.path}/anillo';
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 2 << 20);
      expect(await LiveRelay.kept(url), Duration.zero);
      expect(Directory(raiz).existsSync(), isFalse);
      final emitido = p.de('1').emitido;
      final archivo = '${carpeta.path}/sin.ts';
      expect(
          await LiveRelay.startRecording(url, archivo,
              reserveBytes: 0, backlog: const Duration(seconds: 5)),
          isTrue);
      await _hasta(() => File(archivo).lengthSync() > 188 * 500);
      await LiveRelay.stopRecording(url);
      final ts = File(archivo).readAsBytesSync();
      final primera =
          ByteData.sublistView(ts, 376, 376 + 188).getUint32(12) ~/ 8;
      expect(primera, greaterThan(emitido - 200), reason: 'desde ahora');
      o.cierra();
    });

    test('si falta sitio el anillo se apaga solo, lo dice, borra lo suyo y '
        'el canal sigue', () async {
      final raiz = '${carpeta.path}/anillo';
      p.tanda = 200;
      LiveRelay.ringFreeBytes = 1000;
      LiveRelay.keepBack(const Duration(minutes: 10),
          directory: raiz, maxBytes: 500 << 20, reserveBytes: 1 << 20);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => graba.any((e) => e.$1 == 'anillo'), 60);
      final aviso = graba.firstWhere((e) => e.$1 == 'anillo').$2;
      expect(aviso, {'url': url, 'motivo': 'espacio'});
      expect(pasa.firstWhere((e) => e.$1 == 'anillo').$2, {'motivo': 'espacio'});
      await _hasta(() => trozos(raiz).isEmpty);
      expect(await LiveRelay.kept(url), Duration.zero);
      final antes = o.bytes;
      await _hasta(() => o.bytes > antes + (1 << 20));
      expect(o.cerrado, isFalse);
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('«desde hace un rato» con tope por parte: se parte también lo '
        'copiado, ninguna parte pasa del tope y seguidas no tienen saltos',
        () async {
      const tope = 1200000;
      LiveRelay.minPartBytes = 100000;
      final raiz = '${carpeta.path}/anillo';
      LiveRelay.ringChunkBytes = 100000;
      LiveRelay.ringChunkMs = 500;
      LiveRelay.keepBack(const Duration(seconds: 60),
          directory: raiz, maxBytes: 200 << 20, reserveBytes: 0);
      final url = p.canal('1');
      final o = _Oyente();
      await o.abre(LiveRelay.urlFor(url));
      await _hasta(() => o.bytes > 6 << 20, 40);
      final primero = '${carpeta.path}/bp.ts';
      expect(
          await LiveRelay.startRecording(url, primero,
              reserveBytes: 0,
              backlog: const Duration(seconds: 30),
              maxPartBytes: tope),
          isTrue);
      await _hasta(() => de('parte').length >= 5, 40);
      await LiveRelay.stopRecording(url);
      final partes = de('parte');
      final archivos = [
        primero,
        for (final parte in partes) parte['siguiente']! as String,
      ];
      final todo = BytesBuilder();
      for (final archivo in archivos) {
        if (!File(archivo).existsSync()) continue; // la última, sin empezar
        final ts = File(archivo).readAsBytesSync();
        expect(ts.length, lessThanOrEqualTo(tope), reason: archivo);
        expect(_pid(ts, 0), 0, reason: 'PAT en $archivo');
        expect(_pid(ts, 188), _pmt, reason: 'PMT en $archivo');
        todo.add(ts);
      }
      final s = _saltos(todo.toBytes());
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
      expect(s.video, greaterThan(20000));
      o.cierra();
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('el tope de parte es duro: un flujo que no marca sus imágenes '
        'completas se corta en límite de paquete antes de pasarse', () async {
      const tope = 400000;
      LiveRelay.minPartBytes = 100000;
      _claves = false;
      p.tanda = 300; // tramos de más de medio mega
      final url = p.canal('1');
      final primero = '${carpeta.path}/duro.ts';
      expect(
          await LiveRelay.startRecording(url, primero,
              reserveBytes: 0, open: true, maxPartBytes: tope),
          isTrue);
      await _hasta(() => de('parte').length >= 6, 40);
      await LiveRelay.stopRecording(url);
      final archivos = [
        primero,
        for (final parte in de('parte')) parte['siguiente']! as String,
      ];
      final todo = BytesBuilder();
      for (final archivo in archivos) {
        if (!File(archivo).existsSync()) continue;
        final ts = File(archivo).readAsBytesSync();
        expect(ts.length, lessThanOrEqualTo(tope), reason: archivo);
        expect(ts.length % 188, 0);
        expect(_pid(ts, 0), 0, reason: 'PAT en $archivo');
        todo.add(ts);
      }
      final s = _saltos(todo.toBytes());
      expect((s.cc, s.serie, s.pcr), (0, 0, 0));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('un tope de parte por debajo del mínimo se sube al mínimo',
        () async {
      LiveRelay.minPartBytes = 2000000;
      final url = p.canal('1');
      final primero = '${carpeta.path}/min.ts';
      expect(
          await LiveRelay.startRecording(url, primero,
              reserveBytes: 0, open: true, maxPartBytes: 1000),
          isTrue);
      await _hasta(() => de('parte').isNotEmpty, 40);
      expect(de('parte').first['bytes']! as int, greaterThan(1000000));
      await LiveRelay.stopRecording(url);
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
