// Límites de la conexión por debajo del WebSocket. `dart:io` solo entrega cada
// mensaje ya montado en memoria, así que un tope aplicado al recibirlo llega
// tarde: aquí se leen las cabeceras de las tramas según entran y se corta en
// cuanto una ANUNCIA más de lo permitido.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;

/// Topes de un socket. Suben al emparejar.
class CastSocketLimits {
  CastSocketLimits({required this.maxMessage, this.maxTotal});

  /// Bytes por mensaje, sumando sus fragmentos.
  int maxMessage;

  /// Bytes totales de la conexión; null = sin tope.
  int? maxTotal;
}

/// Acepta la conexión sin compresión (un mensaje comprimido ocupa mil veces más
/// al expandirse) y con [limits] vigilados byte a byte.
Future<WebSocket> upgradeGuarded(HttpRequest req, CastSocketLimits limits) async {
  final key = req.headers.value('Sec-WebSocket-Key') ?? '';
  final accept = base64.encode(
      sha1.convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes);
  req.response
    ..statusCode = HttpStatus.switchingProtocols
    ..headers.set(HttpHeaders.connectionHeader, 'Upgrade')
    ..headers.set(HttpHeaders.upgradeHeader, 'websocket')
    ..headers.set('Sec-WebSocket-Accept', accept)
    ..headers.contentLength = 0;
  final socket = await req.response.detachSocket();
  return WebSocket.fromUpgradedSocket(_GuardedSocket(socket, limits),
      serverSide: true, compression: CompressionOptions.compressionOff);
}

/// Cuenta las tramas de un flujo WebSocket sin guardarlas.
class CastFrameMeter {
  CastFrameMeter(this.limits);
  final CastSocketLimits limits;

  int _total = 0;
  int _message = 0; // bytes del mensaje en curso
  int _payloadLeft = 0;
  final List<int> _head = [];

  /// false = se superó un tope y hay que cortar.
  bool accept(Uint8List data) {
    _total += data.length;
    final maxTotal = limits.maxTotal;
    if (maxTotal != null && _total > maxTotal) return false;
    var i = 0;
    while (i < data.length) {
      if (_payloadLeft > 0) {
        final n = data.length - i < _payloadLeft ? data.length - i : _payloadLeft;
        _payloadLeft -= n;
        i += n;
        continue;
      }
      _head.add(data[i++]);
      if (_head.length < 2) continue;
      final short = _head[1] & 0x7f;
      final extended = short == 126 ? 2 : (short == 127 ? 8 : 0);
      final masked = _head[1] & 0x80 != 0 ? 4 : 0;
      // La longitud basta para decidir; la máscara solo se salta.
      if (_head.length < 2 + extended + masked) continue;
      var length = short;
      if (extended > 0) {
        length = 0;
        for (var k = 0; k < extended; k++) {
          length = (length << 8) | _head[2 + k];
        }
      }
      final control = _head[0] & 0x08 != 0;
      final last = _head[0] & 0x80 != 0;
      _head.clear();
      if (length < 0 || length > limits.maxMessage) return false;
      _payloadLeft = length;
      if (control) continue;
      _message += length;
      if (_message > limits.maxMessage) return false;
      if (last) _message = 0;
    }
    return true;
  }
}

class _GuardedSocket extends StreamView<Uint8List> implements Socket {
  _GuardedSocket(this._socket, CastSocketLimits limits)
      : super(_guard(_socket, limits));

  final Socket _socket;

  static Stream<Uint8List> _guard(Socket socket, CastSocketLimits limits) {
    final meter = CastFrameMeter(limits);
    return socket.transform(StreamTransformer.fromHandlers(
      handleData: (data, sink) {
        if (meter.accept(data)) {
          sink.add(data);
        } else {
          socket.destroy();
          sink.close();
        }
      },
    ));
  }

  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding value) => _socket.encoding = value;
  @override
  void add(List<int> data) => _socket.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _socket.addStream(stream);
  @override
  void write(Object? object) => _socket.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _socket.writeln(object);
  @override
  Future<void> flush() => _socket.flush();
  @override
  Future<void> close() async => _socket.close();
  @override
  Future<void> get done => _socket.done;
  @override
  void destroy() => _socket.destroy();
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
}

/// Descomprime sin pasar de [max] bytes: unos pocos KB pueden expandirse a GB.
List<int> castGunzip(List<int> data, {required int max}) {
  final sink = _CappedSink(max);
  final input = gzip.decoder.startChunkedConversion(sink);
  const step = 4096;
  for (var i = 0; i < data.length; i += step) {
    input.add(data.sublist(i, i + step < data.length ? i + step : data.length));
  }
  input.close();
  return sink.bytes.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.max);
  final int max;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > max) {
      throw const FormatException('demasiado grande');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
