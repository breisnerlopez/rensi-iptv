import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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
  int maxOpen = 0; // 0 = sin límite
  bool refuse = false;

  /// Rechaza lo que se pida a partir de este byte.
  int? refuseFrom;

  /// Corta la conexión tras estos bytes, una vez.
  int? cutAfter;

  String url(String name) => 'http://127.0.0.1:${_server.port}/movie/u/p/$name';

  Future<void> _serve(HttpRequest r) async {
    final from = int.parse(RegExp(r'bytes=(\d+)-')
        .firstMatch(r.headers.value('range') ?? 'bytes=0-')![1]!);
    asked.add(from);
    agents.add(r.headers.value('user-agent'));
    open++;
    try {
      final bytes = files[r.uri.pathSegments.last]!;
      if (refuse || from >= (refuseFrom ?? from + 1) || (maxOpen > 0 && open > maxOpen)) {
        r.response.statusCode = 403;
        return await r.response.close();
      }
      r.response
        ..bufferOutput = false
        ..statusCode = 206
        ..contentLength = bytes.length - from;
      r.response.headers
        ..set('content-type', 'video/mp4')
        ..set('content-range', 'bytes $from-${bytes.length - 1}/${bytes.length}');
      final cut = cutAfter;
      cutAfter = null;
      const step = 64 * 1024;
      for (var at = from; at < bytes.length; at += step) {
        if (cut != null && at - from >= cut) {
          return await r.response.close(); // faltan bytes: corta la conexión
        }
        final end = at + step < bytes.length ? at + step : bytes.length;
        r.response.add(Uint8List.sublistView(bytes, at, end));
        await r.response.flush();
      }
      await r.response.close();
    } catch (_) {
      // El cliente cortó.
    } finally {
      open--;
    }
  }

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
