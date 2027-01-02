import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:rensi_iptv/services/local_hub/lan_listener.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';

/// Entrega un token válido; `rejected` es el que Google acaba de rechazar.
typedef DriveTokenProvider = Future<String> Function({String? rejected});

class DriveStreamError {
  const DriveStreamError(this.fileId, this.error);
  final String fileId;
  final DriveError error;
}

/// Servidor HTTP local que pone la autorización de Drive a los vídeos.
///
/// El reproductor abre una dirección normal; este servidor pide el archivo a
/// Drive con la cabecera de autorización, reenvía `Range` (los saltos) y, si el
/// token caduca o la conexión se corta a mitad, renueva y continúa desde el
/// byte exacto sin que el motor lo note. Corre en su propio isolate para no
/// competir con la interfaz. La dirección lleva un secreto aleatorio: otra app
/// del aparato no puede usarla.
class DriveStreamProxy {
  DriveStreamProxy._(
    this._isolate,
    this._commands,
    this._receive,
    this._base,
    this._errors,
  );

  final Isolate _isolate;
  final SendPort _commands;
  final ReceivePort _receive;
  final String _base;
  final StreamController<DriveStreamError> _errors;
  bool _closed = false;

  Stream<DriveStreamError> get errors => _errors.stream;

  /// Escucha solo en 127.0.0.1: la dirección vale con cualquier red, y al pasar
  /// de wifi a datos sigue siendo la misma. Para otros aparatos, [publish].
  static Future<DriveStreamProxy> start({
    required String apiBase,
    required DriveTokenProvider token,
    String apiKey = '',
    Duration stallTimeout = const Duration(seconds: 30),
    Duration retryDelay = const Duration(milliseconds: 500),
    Duration lanIdle = const Duration(minutes: 15),
  }) async {
    final receive = ReceivePort();
    final errors = StreamController<DriveStreamError>.broadcast();
    final ready = Completer<(SendPort, int)>();
    final random = Random.secure();
    final secret = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();

    receive.listen((message) async {
      switch (message) {
        case ('ready', final SendPort port, final int number):
          ready.complete((port, number));
        case ('failed', final String why):
          if (!ready.isCompleted) {
            ready.completeError(DriveException(DriveError.server, why));
          }
        case ('token', final int id, final String? rejected, final SendPort p):
          try {
            p.send((id, await token(rejected: rejected), null));
          } on DriveException catch (e) {
            p.send((id, null, e.error.index));
          } catch (_) {
            p.send((id, null, DriveError.server.index));
          }
        case ('error', final String fileId, final int index):
          if (!errors.isClosed) {
            errors.add(DriveStreamError(fileId, DriveError.values[index]));
          }
      }
    });

    final isolate = await Isolate.spawn(
      _proxyMain,
      _ProxyArgs(
        main: receive.sendPort,
        apiBase: apiBase,
        apiKey: apiKey,
        secret: secret,
        stallTimeout: stallTimeout,
        retryDelay: retryDelay,
        lanIdle: lanIdle,
      ),
      debugName: 'drive-proxy',
    );
    try {
      final (commands, port) =
          await ready.future.timeout(const Duration(seconds: 10));
      return DriveStreamProxy._(isolate, commands, receive,
          'http://127.0.0.1:$port/$secret', errors);
    } catch (_) {
      isolate.kill(priority: Isolate.immediate);
      receive.close();
      unawaited(errors.close());
      rethrow;
    }
  }

  /// Dirección reproducible de un archivo. El nombre va al final para que el
  /// motor vea la extensión.
  /// [byLink]: compartido por enlace, se pide con la clave y no con la cuenta.
  String urlFor(String fileId, String fileName, {bool byLink = false}) =>
      '$_base/${byLink ? _linkMark : ''}${Uri.encodeComponent(fileId)}/${Uri.encodeComponent(fileName)}';

  /// La dirección con la que OTRO aparato de la red (la TV a la que se envía)
  /// puede pedir el archivo de [localUrl], o null si no es de este servidor o
  /// no se pudo abrir la red. Se escucha en [lanIp] con otro secreto y solo
  /// para los archivos publicados; se cierra solo cuando nadie lo usa.
  Future<String?> publish(String localUrl, String lanIp) async {
    if (_closed || !owns(localUrl)) return null;
    final path = localUrl.substring(_base.length + 1);
    final reply = ReceivePort();
    _commands.send((
      'publish',
      lanIp,
      Uri.decodeComponent(path.split('/').first),
      reply.sendPort,
    ));
    try {
      final base = await reply.first.timeout(const Duration(seconds: 5));
      return base is String ? '$base/$path' : null;
    } on TimeoutException {
      return null;
    } finally {
      reply.close();
    }
  }

  bool owns(String url) => url.startsWith('$_base/');

  /// Deja de servir a la red local.
  void unpublish() {
    if (!_closed) _commands.send('unpublish');
  }

  Future<void> stop() async {
    if (_closed) return;
    _closed = true;
    // Se cierra él: matarlo dejaría el puerto abierto, aceptando conexiones que
    // nadie contesta.
    final gone = ReceivePort();
    _isolate.addOnExitListener(gone.sendPort);
    _commands.send('stop');
    await gone.first.timeout(
      const Duration(seconds: 3),
      onTimeout: () => _isolate.kill(priority: Isolate.immediate),
    );
    gone.close();
    _receive.close();
    await _errors.close();
  }
}

/// Los identificadores de Drive no llevan nunca este signo.
const _linkMark = '~';

// ── Isolate del servidor ───────────────────────────────────────────────────

class _ProxyArgs {
  const _ProxyArgs({
    required this.main,
    required this.apiBase,
    required this.apiKey,
    required this.secret,
    required this.stallTimeout,
    required this.retryDelay,
    required this.lanIdle,
  });
  final SendPort main;
  final String apiBase;
  final String apiKey;
  final String secret;
  final Duration stallTimeout;
  final Duration retryDelay;
  final Duration lanIdle;
}

Future<void> _proxyMain(_ProxyArgs args) async {
  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  } catch (_) {
    args.main.send(('failed', 'bind'));
    return;
  }
  final proxy = _ProxyServer(args);
  final lan = _LanShare(proxy, args.lanIdle);
  final commands = ReceivePort();
  commands.listen((message) async {
    switch (message) {
      case ('publish', final String ip, final String file, final SendPort to):
        to.send(await lan.publish(ip, file));
      case 'unpublish':
        await lan.close();
      default:
        commands.close();
        proxy.close();
        await lan.close();
        await server.close(force: true);
        Isolate.exit();
    }
  });
  server.listen((r) => unawaited(proxy.handle(r, args.secret)),
      onError: (_) {});
  args.main.send(('ready', commands.sendPort, server.port));
}

/// Lo que se ofrece a la red local mientras dura un envío a la TV.
class _LanShare {
  _LanShare(this.proxy, this.idle);

  final _ProxyServer proxy;
  final Duration idle;

  LanListener? _server;
  String _ip = '';
  String _secret = '';
  final _files = <String>{};
  int _active = 0;
  Timer? _timer;

  /// Base de la dirección, o null si esa IP ya no es de este aparato.
  Future<String?> publish(String ip, String file) async {
    if (_server == null || _ip != ip) {
      await close();
      try {
        // Solo si esa dirección es privada y de este aparato (LanListener).
        final server =
            await LanListener.open(addresses: [InternetAddress(ip)]);
        if (server == null) return null;
        _server = server;
        _ip = ip;
        final random = Random.secure();
        _secret = [
          for (var i = 0; i < 16; i++)
            random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ].join();
        server.requests.listen(_serve, onError: (_) {});
      } catch (_) {
        return null;
      }
    }
    _files.add(file);
    _rest();
    return 'http://$ip:${_server!.port}/$_secret';
  }

  Future<void> _serve(HttpRequest r) async {
    _active++;
    _timer?.cancel();
    try {
      await proxy.handle(r, _secret, only: _files);
    } finally {
      _active--;
      _rest();
    }
  }

  void _rest() {
    _timer?.cancel();
    if (_active == 0 && _server != null) {
      _timer = Timer(idle, () => unawaited(close()));
    }
  }

  Future<void> close() async {
    _timer?.cancel();
    _files.clear();
    final s = _server;
    _server = null;
    await s?.close();
  }
}

class _Failure implements Exception {
  const _Failure(this.error, this.status);
  final DriveError error;
  final int status;
}

class _ProxyServer {
  _ProxyServer(this.args) {
    _tokens.listen((message) {
      final (int id, String? token, int? error) =
          message as (int, String?, int?);
      final waiting = _waiting.remove(id);
      if (token != null) {
        _token = token;
        waiting?.complete(token);
      } else {
        waiting?.completeError(
          _Failure(DriveError.values[error!], HttpStatus.unauthorized),
        );
      }
    });
  }

  final _ProxyArgs args;
  final _tokens = ReceivePort();
  final _waiting = <int, Completer<String>>{};
  int _nextId = 0;
  String? _token;

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 20)
    ..autoUncompress = false;

  void close() {
    _tokens.close();
    _http.close(force: true);
  }

  Future<String> _askToken(String? rejected) {
    final c = Completer<String>();
    _waiting[_nextId] = c;
    args.main.send(('token', _nextId++, rejected, _tokens.sendPort));
    return c.future;
  }

  Future<void> handle(
    HttpRequest request,
    String secret, {
    Set<String>? only,
  }) async {
    final response = request.response;
    final segments = request.uri.pathSegments;
    if (segments.length != 3 ||
        segments[0] != secret ||
        !(only?.contains(segments[1]) ?? true)) {
      return _finish(response, HttpStatus.notFound);
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      return _finish(response, HttpStatus.methodNotAllowed);
    }
    final fileId = segments[1], head = request.method == 'HEAD';
    final range = request.headers.value(HttpHeaders.rangeHeader);
    var sentHeaders = false;
    try {
      // HEAD se resuelve con un byte: basta para saber el tamaño total.
      final upstream = await _open(fileId, head ? 'bytes=0-0' : range);
      final part = _ContentRange.parse(upstream);
      response.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..contentType = _contentType(segments[2]);
      if (head) {
        unawaited(upstream.drain<void>().catchError((_) {}));
        response.contentLength = part.total ?? -1;
        return await _finish(response, HttpStatus.ok);
      }
      response.statusCode = upstream.statusCode;
      final contentRange =
          upstream.headers.value(HttpHeaders.contentRangeHeader);
      if (contentRange != null) {
        response.headers.set(HttpHeaders.contentRangeHeader, contentRange);
      }
      response.contentLength = upstream.contentLength;
      // Sin almacenar: `addStream` traslada la contrapresión del reproductor
      // hasta Drive, y la memoria no crece con archivos de varios GB.
      response.bufferOutput = false;
      sentHeaders = true;
      await response.addStream(_body(fileId, upstream, part));
      await response.close();
    } on _Failure catch (f) {
      args.main.send(('error', fileId.replaceFirst(_linkMark, ''), f.error.index));
      if (sentHeaders) {
        await _abort(response);
      } else {
        await _finish(response, f.status);
      }
    } catch (_) {
      // El reproductor cortó (salto o cierre): lo normal, no es un error.
      if (sentHeaders) {
        await _abort(response);
      } else {
        await _finish(response, HttpStatus.badGateway);
      }
    }
  }

  /// Cuerpo de la respuesta; si Drive corta antes de tiempo, reabre desde el
  /// byte siguiente al último entregado.
  Stream<List<int>> _body(
    String fileId,
    HttpClientResponse first,
    _ContentRange part,
  ) async* {
    Stream<List<int>> upstream = first;
    var offset = part.start;
    var drops = 0;
    while (true) {
      final it = StreamIterator(upstream);
      try {
        // El plazo solo corre mientras se espera a Drive: con el vídeo en
        // pausa el generador está detenido en `yield`.
        while (await it.moveNext().timeout(args.stallTimeout)) {
          offset += it.current.length;
          drops = 0;
          yield it.current;
        }
      } on Exception {
        // Se comprueba abajo si faltaba algo.
      } finally {
        unawaited(it.cancel().then<void>((_) {}, onError: (_) {}));
      }
      final end = part.end;
      if (end == null || offset > end) return;
      if (++drops > 5) {
        throw const _Failure(DriveError.offline, HttpStatus.badGateway);
      }
      await Future<void>.delayed(args.retryDelay * drops);
      final HttpClientResponse next;
      try {
        next = await _open(fileId, 'bytes=$offset-$end');
      } on _Failure catch (f) {
        if (f.error == DriveError.offline || f.error == DriveError.server) {
          // Cuenta como otro corte: el bucle espera más y lo reintenta.
          upstream = const Stream.empty();
          continue;
        }
        rethrow;
      }
      if (next.statusCode != HttpStatus.partialContent) {
        throw const _Failure(DriveError.server, HttpStatus.badGateway);
      }
      upstream = next;
    }
  }

  Future<HttpClientResponse> _open(String fileId, String? range) async {
    var acknowledgeAbuse = false;
    var renewed = false;
    for (var attempt = 1;; attempt++) {
      final byLink = fileId.startsWith(_linkMark);
      final token = byLink ? '' : _token ?? await _askToken(null);
      _Failure failure;
      try {
        final uri = Uri.parse(
          '${args.apiBase}/drive/v3/files/'
          '${Uri.encodeComponent(byLink ? fileId.substring(1) : fileId)}',
        ).replace(queryParameters: {
          'alt': 'media',
          'supportsAllDrives': 'true',
          if (byLink) 'key': args.apiKey,
          if (acknowledgeAbuse) 'acknowledgeAbuse': 'true',
        });
        final request = await _http.getUrl(uri);
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (!byLink) {
          request.headers
              .set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
        final r = await request.close().timeout(args.stallTimeout);
        if (r.statusCode == HttpStatus.ok ||
            r.statusCode == HttpStatus.partialContent) {
          return r;
        }
        final body = await r
            .transform(const Utf8Decoder(allowMalformed: true))
            .join()
            .timeout(args.stallTimeout);
        if (r.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
          throw const _Failure(
            DriveError.invalidResponse,
            HttpStatus.requestedRangeNotSatisfiable,
          );
        }
        if (r.statusCode == HttpStatus.unauthorized && !byLink && !renewed) {
          renewed = true;
          // Otra conexión pudo renovarlo mientras tanto.
          if (_token == token || _token == null) await _askToken(token);
          continue;
        }
        if (!acknowledgeAbuse &&
            DriveException.reasonOf(body) == 'cannotDownloadAbusiveFile') {
          acknowledgeAbuse = true;
          continue;
        }
        failure = _Failure(
          DriveException.fromResponse(r.statusCode, body).error,
          r.statusCode,
        );
      } on SocketException {
        failure = const _Failure(DriveError.offline, HttpStatus.badGateway);
      } on HttpException {
        failure = const _Failure(DriveError.offline, HttpStatus.badGateway);
      } on HandshakeException {
        failure = const _Failure(DriveError.offline, HttpStatus.badGateway);
      } on TimeoutException {
        failure = const _Failure(DriveError.offline, HttpStatus.gatewayTimeout);
      }
      final retriable = switch (failure.error) {
        DriveError.offline ||
        DriveError.server ||
        DriveError.rateLimited =>
          true,
        _ => false,
      };
      if (!retriable || attempt >= 4) throw failure;
      await Future<void>.delayed(args.retryDelay * (1 << (attempt - 1)));
    }
  }

  static Future<void> _finish(HttpResponse response, int status) async {
    try {
      response.statusCode = status;
      await response.close();
    } catch (_) {}
  }

  /// Corta la conexión para que el motor note el fallo y no lo tome por el
  /// final del vídeo.
  static Future<void> _abort(HttpResponse response) async {
    try {
      final socket = await response.detachSocket(writeHeaders: false);
      socket.destroy();
    } catch (_) {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  static ContentType _contentType(String name) {
    final ext = name.split('.').last.toLowerCase();
    return switch (ext) {
      'mp4' || 'm4v' => ContentType('video', 'mp4'),
      'mkv' => ContentType('video', 'x-matroska'),
      'webm' => ContentType('video', 'webm'),
      'avi' => ContentType('video', 'x-msvideo'),
      'mov' => ContentType('video', 'quicktime'),
      'ts' || 'm2ts' => ContentType('video', 'mp2t'),
      'mpg' || 'mpeg' => ContentType('video', 'mpeg'),
      _ => ContentType.binary,
    };
  }
}

class _ContentRange {
  const _ContentRange(this.start, this.end, this.total);
  final int start;

  /// Último byte prometido; null si Drive no dice cuánto mide.
  final int? end;
  final int? total;

  static _ContentRange parse(HttpClientResponse r) {
    final m = RegExp(r'bytes (\d+)-(\d+)/(\d+|\*)')
        .firstMatch(r.headers.value(HttpHeaders.contentRangeHeader) ?? '');
    if (m != null) {
      return _ContentRange(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.tryParse(m.group(3)!),
      );
    }
    final n = r.contentLength;
    return n < 0 ? const _ContentRange(0, null, null) : _ContentRange(0, n - 1, n);
  }
}
