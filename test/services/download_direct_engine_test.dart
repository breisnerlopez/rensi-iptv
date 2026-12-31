// El motor que escribe directamente en la unidad, contra un servidor de verdad:
// descargar, pausar, seguir con Range, servidor sin Range y errores. La última
// prueba recorre el servicio entero.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/descargas_prefs.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:rensi_iptv/services/downloads/direct_download_engine.dart';
import 'package:rensi_iptv/services/downloads/download_engine.dart';

import '../helpers/download_harness.dart';

class _Server {
  _Server(this._http);
  final HttpServer _http;
  final body = List.generate(300000, (i) => (i * 7) % 251);
  final ranges = <String?>[];
  final agents = <String?>[];
  bool acceptRanges = true;
  bool chunked = false;

  /// Se queda a la mitad del archivo hasta que se complete.
  Completer<void>? gate;
  int status = 200;

  String url(String path) => 'http://127.0.0.1:${_http.port}/$path';

  static Future<_Server> start() async {
    final s = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s._http.listen((r) async {
      try {
        await s._serve(r);
      } catch (_) {/* el cliente cortó */}
    });
    return s;
  }

  Future<void> _serve(HttpRequest r) async {
    final range = r.headers.value('range');
    ranges.add(range);
    agents.add(r.headers.value('user-agent'));
    final out = r.response;
    if (status != 200) {
      out.statusCode = status;
      return out.close();
    }
    var from = 0;
    if (range != null && acceptRanges) {
      from = int.parse(RegExp(r'\d+').firstMatch(range)![0]!);
      out.statusCode = 206;
      out.headers.set(
          'content-range', 'bytes $from-${body.length - 1}/${body.length}');
    }
    if (!chunked) out.contentLength = body.length - from;
    final half = from + (body.length - from) ~/ 2;
    out.add(body.sublist(from, half));
    await out.flush();
    await gate?.future;
    out.add(body.sublist(half));
    await out.close();
  }

  Future<void> close() => _http.close(force: true);
}

void main() {
  // `flutter_test` sustituye HttpClient por uno que no conecta.
  setUp(() => HttpOverrides.global = null);

  late _Server server;
  late Directory dir;
  late DirectDownloadEngine engine;
  final events = <DownloadEvent>[];

  setUp(() async {
    server = await _Server.start();
    dir = Directory.systemTemp.createTempSync('rensi_directo');
    engine = DirectDownloadEngine();
    events.clear();
    engine.events.listen(events.add);
  });
  tearDown(() async {
    if (!(server.gate?.isCompleted ?? true)) server.gate!.complete();
    await server.close();
    dir.deleteSync(recursive: true);
  });

  DownloadJob job() => DownloadJob(
        rowId: 1,
        url: server.url('movie/u/p/1.mkv'),
        headers: const {'User-Agent': kDownloadUserAgent},
        directory: dir,
        fileName: 'uno.mkv',
        title: 'Uno',
        wifiOnly: false,
      );

  Future<T> next<T extends DownloadEvent>() =>
      engine.events.where((e) => e is T).cast<T>().first.timeout(
            const Duration(seconds: 10),
          );

  Future<void> until(bool Function() ok) async {
    for (var i = 0; !ok() && i < 500; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ok(), isTrue);
  }

  File part() => File('${dir.path}/uno.mkv.part');

  test('baja el archivo entero, con el User-Agent del reproductor', () async {
    final done = next<DownloadFinished>();
    await engine.start(job());
    final e = await done;
    expect(File(e.path).readAsBytesSync(), server.body);
    expect(part().existsSync(), isFalse);
    expect(server.agents.single, kDownloadUserAgent);
  });

  test('pausar y seguir: pide solo lo que falta y el archivo queda igual',
      () async {
    server.gate = Completer();
    final paused = next<DownloadPaused>();
    await engine.start(job());
    await until(() => part().existsSync() && part().lengthSync() > 0);
    await engine.pause(1);
    await paused;
    final have = part().lengthSync();
    expect(have, inExclusiveRange(0, server.body.length));
    expect(await engine.alive(), isEmpty);

    server.gate = null;
    // Otra instancia: como si la app se hubiera cerrado entre medias.
    engine = DirectDownloadEngine();
    final done = next<DownloadFinished>();
    await engine.start(job());
    final e = await done;
    expect(server.ranges.last, 'bytes=$have-');
    expect(File(e.path).readAsBytesSync(), server.body);
  });

  test('si el servidor ignora Range, empieza de cero sin mezclar', () async {
    part().writeAsBytesSync(List.filled(1000, 1));
    server.acceptRanges = false;
    final done = next<DownloadFinished>();
    await engine.start(job());
    expect(File((await done).path).readAsBytesSync(), server.body);
  });

  test('cancelar borra lo que llevara', () async {
    server.gate = Completer();
    await engine.start(job());
    await until(() => part().existsSync() && part().lengthSync() > 0);
    final canceled = next<DownloadCanceled>();
    await engine.cancel(1);
    await canceled;
    expect(dir.listSync(), isEmpty);
  });

  test('un corte a mitad es un fallo de red y conserva lo bajado', () async {
    server.gate = Completer();
    final failed = next<DownloadFailed>();
    await engine.start(job());
    await until(() => part().existsSync() && part().lengthSync() > 0);
    await server.close();
    expect((await failed).httpCode, isNull);
    expect(part().lengthSync(), greaterThan(0));
  });

  test('sin tamaño anunciado cuenta lo escrito', () async {
    server.chunked = true;
    final done = next<DownloadFinished>();
    await engine.start(job());
    await done;
    final seen = events.whereType<DownloadProgressed>();
    expect(seen, isNotEmpty);
    expect(seen.every((e) => e.total == null && e.received! > 0), isTrue);
  });

  test('distingue unidad llena de archivo demasiado grande', () {
    DownloadFailed of(int code) => DirectDownloadEngine.failureOf(
        1, FileSystemException('write', '/x', OSError('', code)));
    expect((of(28).noSpace, of(28).tooBig), (true, false));
    expect((of(27).noSpace, of(27).tooBig), (false, true));
  });

  test('un rechazo llega con su código y no crea archivo', () async {
    server.status = 403;
    final failed = next<DownloadFailed>();
    await engine.start(job());
    expect((await failed).httpCode, 403);
    expect(dir.listSync(), isEmpty);
    expect(server.ranges, hasLength(1), reason: 'el motor no reintenta');
  });

  test('servicio completo: una temporada al USB, de una en una', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    final h = DownloadHarness()
      ..tv = true
      ..install();
    addTearDown(h.close);
    h.storage.units['1A2B-3C4D'] = 50 * gb;
    await dlLocation.write('1A2B-3C4D');
    h.service = DownloadService(
      background: h.engine,
      direct: engine,
      storage: h.storage,
      playback: () => const [],
      network: () async => DownloadNetwork.wifi,
      isTv: () => true,
      autoTick: false,
    );
    await h.service.enqueueAll([
      for (var i = 1; i <= 3; i++)
        h.movie('$i', url: server.url('series/u/p/$i.mkv')),
    ]);
    List<String> done = const [];
    for (var i = 0; done.length < 3 && i < 500; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await h.service.settle();
      done = [
        for (final d in await h.service.all())
          if (d.status == 'complete') d.filePath!,
      ];
    }
    expect(done, hasLength(3));
    expect(done.toSet(), hasLength(3));
    for (final path in done) {
      expect(path, contains('1A2B-3C4D'));
      expect(File(path).readAsBytesSync(), server.body);
    }
  });
}
