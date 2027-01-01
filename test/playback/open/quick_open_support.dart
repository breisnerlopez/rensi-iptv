import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Un proveedor de mentira que apunta cada petición.
class FakeProvider {
  FakeProvider._(this._server, this.files) {
    _server.listen(_serve, onError: (_) {});
  }
  static Future<FakeProvider> start(Map<String, Uint8List> files) async =>
      FakeProvider._(
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0), files);

  final HttpServer _server;
  final Map<String, Uint8List> files;

  /// Byte por el que empezó cada petición, en orden.
  final asked = <int>[];
  final agents = <String?>[];
  int open = 0;

  /// Las que llegaron a coincidir, contando cada una hasta que el cliente cierra.
  int most = 0;

  /// Lo que tarda el proveedor en dar una respuesta.
  Duration latency = Duration.zero;

  /// Lo que tarda en dejar de contar una conexión cerrada.
  Duration grace = Duration.zero;
  /// Espera entre trozos de 64 KB.
  Duration pace = Duration.zero;
  /// Una red lenta, sin depender del reloj: de lo pedido desde el byte 0 solo da estos
  /// bytes y se queda esperando.
  int? holdAfter;

  /// Como un canal: sin tamaño ni saltos.
  bool endless = false;
  final _over = Stopwatch();

  /// Cuánto han llegado a coincidir dos, en total.
  int get overlap => _over.elapsedMilliseconds;
  int maxOpen = 0; // 0 = sin límite
  bool refuse = false;

  /// Rechaza lo que se pida a partir de este byte.
  int? refuseFrom;

  /// Corta la conexión tras estos bytes, una vez.
  int? cutAfter;

  /// Cuenta de una conexión: al entrar otra, echa a la que hubiera.
  bool evict = false;

  final _sockets = <Socket>{};

  /// Echa a quien esté conectado.
  Future<void> kick() async {
    for (final s in _sockets.toList()) {
      s.destroy();
    }
  }

  int get port => _server.port;

  String url(String name) => 'http://127.0.0.1:${_server.port}/movie/u/p/$name';

  Future<void> _serve(HttpRequest r) async {
    final from = int.parse(RegExp(r'bytes=(\d+)-')
        .firstMatch(r.headers.value('range') ?? 'bytes=0-')![1]!);
    asked.add(from);
    agents.add(r.headers.value('user-agent'));
    final bytes = files[r.uri.pathSegments.last]!;
    final socket = await r.response.detachSocket(writeHeaders: false);
    if (evict) await kick();
    _sockets.add(socket);
    var gone = false, counting = false;
    void leave([_]) {
      if (gone) return;
      gone = true;
      _sockets.remove(socket);
      if (!counting) return;
      if (--open < 2) _over.stop();
      Timer(grace, () => _counted--);
    }

    socket.listen((_) {}, onDone: leave, onError: leave, cancelOnError: true);
    unawaited(socket.done.then(leave, onError: leave));
    // Con la máquina cargada, el cierre de la anterior puede estar aún sin leer en
    // este mismo hilo. Un solape de verdad dura lo que tarda en abrir la nueva.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (gone) return;
    counting = true;
    if (++open > most) most = open;
    if (open > 1) _over.start();
    final counted = ++_counted;
    try {
      if (latency > Duration.zero) await Future<void>.delayed(latency);
      if (refuse ||
          from >= (refuseFrom ?? from + 1) ||
          (maxOpen > 0 && counted > maxOpen)) {
        refused++;
        socket.write('HTTP/1.1 403 No\r\nContent-Length: 0\r\n'
            'Connection: close\r\n\r\n');
        await socket.flush();
        return;
      }
      socket.write(endless
          ? 'HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\n'
              'Connection: close\r\n\r\n'
          : 'HTTP/1.1 206 OK\r\nContent-Type: video/mp4\r\n'
          'Content-Length: ${bytes.length - from}\r\n'
          'Content-Range: bytes $from-${bytes.length - 1}/${bytes.length}\r\n'
          'Connection: close\r\n\r\n');
      final cut = cutAfter;
      cutAfter = null;
      const step = 64 * 1024;
      for (var at = from; at < bytes.length && !gone; at += step) {
        if (cut != null && at - from >= cut) return; // faltan bytes
        while (from == 0 && at >= (holdAfter ?? bytes.length) && !gone) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        if (gone) return;
        final end = at + step < bytes.length ? at + step : bytes.length;
        socket.add(Uint8List.sublistView(bytes, at, end));
        await socket.flush();
        if (pace > Duration.zero) await Future<void>.delayed(pace);
      }
    } catch (_) {
      // El cliente cortó.
    } finally {
      await socket.close().catchError((_) => socket);
      socket.destroy();
      leave();
    }
  }

  int _counted = 0;
  int refused = 0;

  Future<void> stop() => _server.close(force: true);
}

/// El clip de pruebas con [padding] bytes de relleno delante del índice, que está
/// al final: así el índice cae lejos, como en una película.
Uint8List clipWithFarIndex(int padding) {
  final clip = File('test/fixtures/h264_60s.mp4').readAsBytesSync();
  final data = ByteData.sublistView(clip);
  var at = 0;
  while (String.fromCharCodes(clip, at + 4, at + 8) != 'moov') {
    at += data.getUint32(at);
  }
  final free = ByteData(8)
    ..setUint32(0, padding)
    ..setUint32(4, 0x66726565); // «free»
  return (BytesBuilder()
        ..add(Uint8List.sublistView(clip, 0, at))
        ..add(free.buffer.asUint8List())
        ..add(Uint8List(padding - 8))
        ..add(Uint8List.sublistView(clip, at)))
      .toBytes();
}

/// Compara muchos megas en un momento: `expect` con dos listas tarda segundos, y con
/// la máquina cargada se come el plazo de la prueba.
void expectBytes(Uint8List got, Uint8List all, int from, [int? to]) {
  final end = to ?? all.length;
  expect(got.length, end - from, reason: 'bytes recibidos desde $from');
  for (var i = 0; i < got.length; i++) {
    if (got[i] != all[from + i]) fail('el byte ${from + i} no es el del archivo');
  }
}

/// Un lector como FFmpeg: conexión cruda, un salto = otra conexión.
class Reader {
  Reader._(this._socket) {
    _incoming = _socket.listen((d) {
      _in.add(d);
      // Como FFmpeg, que no lee más de lo que necesita.
      if (_bodyAt >= 0 && _in.length >= _bodyAt + _wanted) _incoming.pause();
      _tick();
    }, onDone: () {
      closed = true;
      _tick();
    }, onError: (Object _) {
      closed = true;
      _tick();
    });
  }

  static Future<Reader> open(String url, int from) async {
    final u = Uri.parse(url);
    final socket = await Socket.connect(u.host, u.port);
    // SO_RCVBUF fijo: si no, el sistema admite megas que FFmpeg no habría leído.
    socket.setRawOption(RawSocketOption.fromInt(1, 8, 64 * 1024));
    socket.write('GET ${u.path} HTTP/1.1\r\nHost: ${u.host}\r\n'
        'User-Agent: libmpv\r\nRange: bytes=$from-\r\nConnection: close\r\n\r\n');
    final reader = Reader._(socket);
    await reader._until(() => reader._bodyAt >= 0 || reader.closed);
    return reader;
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _incoming;
  int _wanted = 0;
  final _in = BytesBuilder(copy: false);
  bool closed = false;
  Completer<void> _changed = Completer<void>();

  void _tick() {
    _changed.complete();
    _changed = Completer<void>();
  }

  Future<void> _until(bool Function() ready) async {
    while (!ready()) {
      await _changed.future.timeout(const Duration(seconds: 20));
    }
  }

  int _body = -1;
  int get _bodyAt => _body >= 0 ? _body : _body = _findBody();
  int _findBody() {
    final b = _in.toBytes();
    for (var i = 0; i + 3 < b.length && i < 4096; i++) {
      if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) {
        return i + 4;
      }
    }
    return -1;
  }

  String get head => String.fromCharCodes(_in.toBytes(), 0, _bodyAt);
  int get status => int.parse(head.split(' ')[1]);

  Future<Uint8List> read(int count) async {
    final at = _bodyAt;
    _wanted = count;
    if (_incoming.isPaused) _incoming.resume();
    await _until(() => _in.length >= at + count || closed);
    final b = _in.toBytes();
    return Uint8List.sublistView(
        b, at, at + count < b.length ? at + count : b.length);
  }

  void close() => _socket.destroy();
}
