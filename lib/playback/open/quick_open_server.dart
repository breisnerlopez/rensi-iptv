import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const _mega = 1024 * 1024;

/// Lo recibido desde el principio del archivo se conserva hasta aquí mientras el
/// reproductor va a buscar el índice: al volver, ya está.
const _keepHead = 8 * _mega;

/// Antes de soltar la conexión del principio se junta esto, o lo que llegue en
/// ese rato: la primera imagen sale de aquí mientras se abre la continuación.
const _headStart = 3 * _mega ~/ 2;
const _headWait = Duration(milliseconds: 400);

/// Tras la apertura solo se lee por delante esto; lo demás lo guarda mpv.
const _ahead = 1 * _mega;

/// Un índice mayor no se guarda. El de una película de 2 h ocupa unos 4 MB, y con
/// muchas pistas pasa de 15: justo los que más tardan en bajar.
const _maxIndex = 40 * _mega;

/// Punto de entrada del isolate. Mensajes: `(id, url, reanuda)` da de alta un
/// título; `null` termina.
Future<void> quickOpenMain((SendPort, String, String) args) async {
  final (main, secret, cachePath) = args;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final proxy = _Proxy(main, secret, IndexCache(Directory(cachePath)));
  _Route.oneUse.addAll(await proxy.cache.oneUse());
  final commands = ReceivePort();
  commands.listen((message) async {
    if (message case (final int id, final String url, final bool resume)) {
      proxy.register(id, url, resume: resume);
      return;
    }
    if (message case (
      'ahead',
      final int id,
      final String url,
      final String agent,
      final SendPort done
    )) {
      unawaited(proxy.ahead(id, url, agent).then((_) => done.send(null)));
      return;
    }
    if (message == 'session') {
      proxy.newSession();
      return;
    }
    if (message case ('private', final bool on)) {
      await proxy.setPrivate(on);
      return;
    }
    if (message case ('stop', final SendPort done)) {
      proxy.stopAhead();
      done.send(null);
      return;
    }
    commands.close();
    proxy.close();
    await server.close(force: true);
  });
  server.listen((r) => unawaited(proxy.handle(r)), onError: (_) {});
  main.send((commands.sendPort, server.port));
}

class _Title {
  _Title(this.url);
  final String url;
  bool resume = false;

  /// Lo recibido desde el byte 0, mientras pueda servir para la vuelta.
  _Source? head;
  final sources = <_Source>{};
  final clients = <_Client>{};
  int requests = 0; // desde que se dio de alta para abrir
  IndexPiece? cachedHead, cachedTail;
  Future<void>? loading;

  /// Ya se intentó adelantar su índice: no se insiste.
  bool tried = false;

  /// A dónde manda el proveedor al pedirlo, si redirige.
  final route = _Route();

  /// Se ve en incógnito, o es de los que no se enseñan sin más: de él no se
  /// escribe nada en el disco. Vale hasta que se vuelva a dar de alta.
  bool private = false;

  /// Piezas (`true`, el índice) que este reproductor ha escrito sin que hubiera
  /// ya un archivo: si pasa a incógnito, se borran. No depende de que en ese
  /// momento haya alguien leyendo: entre una petición y otra puede no haberlo.
  final created = <bool>{};
  bool hadHead = false, hadTail = false;
}

/// Muchos paneles contestan a la dirección de la lista con un 302 a otra, con un
/// pase: cada petición son dos viajes. Mientras se abre un título hay varias
/// seguidas (principio, índice, el punto donde se quedó), así que la dirección a
/// la que mandó la primera se vuelve a usar durante [life]. Si el proveedor no la
/// admite una segunda vez, se pide como siempre y con ese servidor no se vuelve
/// a intentar: se recuerda también entre arranques, sin su nombre.
class _Route {
  static const life = Duration(seconds: 60);

  /// Lo que se espera a un pase ya usado antes de pedir como siempre.
  static const patience = Duration(seconds: 4);

  /// Servidores (los de la lista) cuyos pases valen una sola vez: el resumen de
  /// `servidor:puerto`, nunca el nombre.
  static final oneUse = <String>{};

  /// Veces que un pase ya usado no ha contestado, por servidor. Una puede ser
  /// la red; a la segunda se deja de intentar.
  static final _silent = <String, int>{};
  static const silences = 2;

  static String keyOf(Uri origin) =>
      '${sha1.convert(utf8.encode(origin.authority.toLowerCase()))}';

  Uri? _pass;
  DateTime _since = DateTime(0);
  String? _key;

  /// Lo que medía el archivo cuando se dio el pase; -1 si no lo dijo.
  int total = -1;

  /// Avisa de un pase que no sirvió: qué contestó (504 si calló), cuánto tardó y
  /// si con eso el servidor queda como de un solo uso.
  void Function(int status, int ms, bool oneUse)? onFailed;

  /// El servidor queda como de un solo uso.
  void Function(String key)? onOneUse;

  /// El pase, si aún sirve para [origin].
  Uri? passFor(Uri origin) =>
      _pass != null &&
              !oneUse.contains(_key ??= keyOf(origin)) &&
              DateTime.now().difference(_since) < life
          ? _pass
          : null;

  void learn(Uri? pass) {
    _pass = pass;
    _since = DateTime.now();
  }

  /// El pase ya usado no sirvió para [origin]. [refused]: contestó otra cosa y
  /// acto seguido el proveedor dio uno nuevo que sí vale. [silent]: lo mismo,
  /// pero no contestó a tiempo.
  void failed(Uri origin, int status, int ms,
      {required bool refused, required bool silent}) {
    _pass = null;
    final key = _key ??= keyOf(origin);
    if (silent) _silent[key] = (_silent[key] ?? 0) + 1;
    if ((refused || (_silent[key] ?? 0) >= silences) && oneUse.add(key)) {
      onOneUse?.call(key);
    }
    onFailed?.call(status, ms, oneUse.contains(key));
  }
}

/// La conexión del reproductor, sin la capa HTTP: así se sabe en el acto si la
/// cierra, también mientras se espera al proveedor.
class _Client {
  _Client(this.socket) {
    if (Platform.isAndroid || Platform.isLinux) {
      try {
        // SOL_SOCKET, SO_SNDBUF. Con los megas que el sistema admite de más no se
        // sabría cuánto ha leído de verdad el reproductor.
        socket.setRawOption(RawSocketOption.fromInt(1, 7, _mega ~/ 4));
      } catch (_) {}
    }
    socket.listen((_) {},
        onDone: _leave, onError: (Object _) => _leave(), cancelOnError: true);
    unawaited(socket.done.then((_) => _leave(), onError: (Object _) => _leave()));
  }
  final Socket socket;
  final _gone = Completer<void>();
  Future<void> get gone => _gone.future;
  bool get isGone => _gone.isCompleted;

  /// Aviso al irse para quien esté esperando por él. `gone` no sirve en el bucle
  /// de envío: cada `then` se quedaría apuntado hasta el final de la película.
  void Function()? onLeave;
  Completer<void>? _sending;

  void _leave() {
    if (isGone) return;
    _gone.complete();
    _sent();
    onLeave?.call();
  }

  void _sent() {
    final s = _sending;
    _sending = null;
    s?.complete();
  }

  /// Devuelve cuando el reproductor ha admitido los datos, o si se fue.
  Future<void> send(List<int> bytes) {
    if (isGone) return Future.value();
    final wait = _sending = Completer<void>();
    try {
      socket.add(bytes);
      socket.flush().then((_) => _sent(), onError: (Object _) => _leave());
    } catch (_) {
      _leave();
    }
    return wait.future;
  }

  void close() {
    _leave();
    socket.destroy();
  }
}

class _Refused implements Exception {
  const _Refused(this.status);
  final int status;
}

/// Con el proveedor hay UNA conexión como mucho: muchas cuentas no admiten más, y
/// rechazan la segunda o cortan la primera. FFmpeg abre la nueva antes de cerrar
/// la anterior; aquí se cierra primero ([_alone]).
class _Proxy {
  _Proxy(this.main, this.secret, this.cache);

  final SendPort main;
  final String secret;
  final IndexCache cache;
  final _titles = <int, _Title>{};

  /// Los de todos los títulos, por orden. La conexión es para el último.
  final _clients = <_Client>{};
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..idleTimeout = const Duration(seconds: 3)
    ..autoUncompress = false
    // Como mpv, que no comprueba el certificado: muchos paneles no lo tienen bien.
    ..badCertificateCallback = ((_, __, ___) => true);

  void close() => _http.close(force: true);

  void register(int id, String url, {required bool resume}) {
    final t = _titles[id] ??= _Title(url);
    t
      ..resume = resume
      ..requests = 0
      ..private = _private
      ..loading = null; // se lee al pedirlo: una serie entera pasa por aquí
  }

  /// Otro reproductor: lo que escribió el anterior ya no es «de esta vez».
  void newSession() {
    for (final t in _titles.values) {
      t.created.clear();
    }
  }

  bool _private = false;

  /// Con [on], nada de lo que se abra desde ahora, ni de lo que ya está
  /// abierto, deja rastro en el disco: ni piezas, ni fecha de uso, ni la nota
  /// de servidores de un solo uso. Lo guardado de otra vez sí se lee. Lo que
  /// este reproductor hubiera escrito de nuevas, se borra.
  Future<void> setPrivate(bool on) async {
    _private = on;
    if (!on) return;
    stopAhead();
    for (final t in _titles.values) {
      t.private = true;
    }
    await _written;
    for (final t in _titles.values) {
      for (final tail in t.created.toList()) {
        await cache.remove(t.url, tail: tail);
      }
      t.created.clear();
    }
  }

  Future<void> _load(_Title t) async {
    final savedHead = await cache.read(t.url, tail: false, touch: !t.private);
    final savedTail = await cache.read(t.url, tail: true, touch: !t.private);
    t
      ..hadHead = savedHead != null
      ..hadTail = savedTail != null;
    // Lo recién bajado puede no estar aún en el disco, y puede llegar mientras se
    // lee: manda lo que haya en memoria.
    t.cachedHead ??= savedHead;
    t.cachedTail ??= savedTail;
    // Piezas de versiones distintas del archivo: no se mezclan. El índice sirve sin
    // el principio, que con una red lenta no llega a guardarse: al abrir se
    // comprueba que el archivo mide lo mismo.
    final head = t.cachedHead, tail = t.cachedTail;
    if (head != null && tail != null && head.total != tail.total) {
      t.cachedTail = null;
    }
  }

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.pathSegments;
    final title = path.length == 3 && path[0] == secret
        ? _titles[int.tryParse(path[1])]
        : null;
    if (title == null || request.method != 'GET') {
      request.response.statusCode = HttpStatus.notFound;
      return request.response.close();
    }
    final headers = <String, String>{};
    request.headers.forEach((name, values) {
      if (!const {'host', 'connection', 'range'}.contains(name)) {
        headers[name] = values.join(', ');
      }
    });
    final ask = RegExp(r'^bytes=(\d+)-$')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? 'bytes=0-');
    final socket = await request.response.detachSocket(writeHeaders: false);
    final client = _Client(socket);
    if (ask == null) {
      await client.send(_head(HttpStatus.requestedRangeNotSatisfiable));
      return client.close();
    }
    title.clients.add(client);
    _clients.add(client);
    try {
      await _serve(title, client, int.parse(ask[1]!), headers);
    } catch (_) {
      // El reproductor cortó o el proveedor también: abajo se cierra.
    } finally {
      client.close();
      title.clients.remove(client);
      _clients.remove(client);
      _sweep(title);
    }
  }

  /// Nada queda abierto con el proveedor si el reproductor ya no está.
  void _sweep(_Title t) {
    if (t.clients.isNotEmpty) return;
    for (final s in t.sources.toList()) {
      if (s.live) _lastClosed = DateTime.now();
      s.cancel();
    }
    t.sources.clear();
    t
      ..head = null
      ..cachedHead = null
      ..cachedTail = null
      ..loading = null;
    t.requests = 0;
  }

  /// Cuándo se cerró la última conexión: el proveedor puede tardar en enterarse.
  DateTime _lastClosed = DateTime(0);

  int get _live => [
        for (final t in _titles.values) ...t.sources.where((s) => s.live),
      ].length;

  /// Cierra lo que haya abierto con el proveedor, de este título o de otro.
  Future<void> _alone(_Title t) async {
    final head = t.head;
    if (head != null && head.live) {
      if (!t.resume) await head.gather(_headStart, _headWait);
      if (t.cachedHead == null && head.partial) {
        final record = _recorder(t, head);
        head.kept.forEach(record.add);
        record.finish();
      }
    }
    for (final other in _titles.values) {
      for (final s in other.sources) {
        if (s.retire()) _lastClosed = DateTime.now();
      }
    }
    // Que el cierre salga antes que la petición siguiente.
    final left = _closing - DateTime.now().difference(_lastClosed);
    if (left > Duration.zero) await Future<void>.delayed(left);
  }

  static const _closing = Duration(milliseconds: 40);

  _Source? _early;
  Object? _errand;

  /// Sin haber adelantado nada, abrir se comporta como si esto no existiera.
  bool _aheadUsed = false;

  /// Baja el índice del final de [url] sin que haya empezado a verse, para que al
  /// darle a reproducir ya esté. Dos peticiones, una detrás de otra: el principio
  /// dice dónde está el índice. Cualquier petición del reproductor lo corta, con
  /// [_alone], antes de abrir la suya; lo que hubiera bajado le sirve.
  ///
  /// Al primer corte o rechazo se abandona y se avisa: puede ser otro aparato con
  /// la misma cuenta, e insistir sería echarlo.
  Future<void> ahead(int id, String url, String agent) async {
    if (_private || _errand != null || _clients.isNotEmpty || _live > 0) return;
    final errand = _errand = Object();
    bool stopped() => !identical(_errand, errand) || _clients.isNotEmpty;
    _aheadUsed = true;
    cache.maxAge = const Duration(days: 14);
    final t = _titles[id] ??= _Title(url);
    final clock = Stopwatch()..start();
    try {
      await _load(t);
      if (t.tried || t.cachedTail != null || stopped()) return;
      t.tried = true;
      final headers = {HttpHeaders.userAgentHeader: agent};
      var far = await _take(t, 0, headers, stopped);
      // Entre los datos y el índice puede haber una caja de relleno.
      for (var hops = 0; far != null && hops < 2; hops++) {
        await Future<void>.delayed(_closing);
        if (stopped()) return;
        far = await _take(t, far, headers, stopped);
      }
    } catch (_) {
      if (!stopped()) main.send('dropped');
    } finally {
      final got = t.cachedTail;
      if (got != null) {
        main.send(('ahead', got.bytes.length, clock.elapsedMilliseconds, got.whole));
      }
      await _written;
      if (identical(_errand, errand)) _errand = null;
      // Son megas: si nadie lo está viendo, basta con el disco.
      if (t.clients.isEmpty) t.cachedHead = t.cachedTail = null;
    }
  }

  void stopAhead() {
    _errand = null;
    if (_early?.retire() ?? false) _lastClosed = DateTime.now();
  }

  /// Pide desde [from] hasta tener la pieza y cierra. Devuelve dónde buscar el
  /// índice; null si es esto, si va delante o si no es un MP4.
  Future<int?> _take(_Title t, int from, Map<String, String> headers,
      bool Function() stopped) async {
    final source = _early = _source(t, from, headers)..once = true;
    int? far;
    _Recorder? record;
    try {
      await source.open();
      if (!source.partial) return null;
      record = _recorder(t, source);
      for (var at = from; !record.over && !stopped();) {
        final chunk = await source.chunkAt(at, stopped);
        if (chunk == null) break;
        if (at == from) far = farIndex(chunk, source.total, from);
        record.add(chunk);
        source.consumed(at += chunk.length);
      }
      if (source.dropped && !stopped()) throw const _Refused(HttpStatus.badGateway);
    } finally {
      if (source.live) _lastClosed = DateTime.now();
      t.sources.remove(source..cancel());
      _early = null;
      record?.finish();
    }
    return far;
  }

  Future<void> _written = Future.value();

  Future<void> _serve(
      _Title t, _Client client, int from, Map<String, String> headers) async {
    await (t.loading ??= _load(t));
    final order = ++t.requests;

    // 1. Lo guardado de otra vez.
    final piece = from == 0
        ? (t.resume ? t.cachedHead : null)
        : [t.cachedTail].nonNulls.where((p) => p.covers(from)).firstOrNull;
    if (piece != null) {
      await client.send(_partial(from, piece.total, piece.type));
      // Por trozos: de una vez, el sistema llega a copiar varias veces los megas
      // de un índice grande, y en una TV de 32 bits no caben.
      while (from < piece.end && !client.isGone) {
        final chunk = piece.slice(from);
        await client.send(chunk);
        from += chunk.length;
      }
      if (client.isGone) return;
      if (from >= piece.total) return client.gone;
      // Lo normal es que se vaya a otro punto: solo si se queda hace falta pedir
      // la continuación.
      if (piece.whole || !_aheadUsed) {
        await Future.any([
          client.gone,
          Future<void>.delayed(const Duration(milliseconds: 800)),
        ]);
        if (client.isGone) return;
      }
      if (t.requests != order) {
        await Future.any(
            [client.gone, Future<void>.delayed(const Duration(seconds: 10))]);
        if (client.isGone) return;
      }
      final source = await _open(t, client, from, headers);
      if (source != null) await _pump(t, source, client, from);
      return;
    }

    // 2. Lo que ya se recibió del principio.
    final head = t.head;
    if (head != null && head.covers(from)) {
      t.head = null;
      head.reader = client;
      await client.send(_partial(from, head.total, head.type));
      return _pump(t, head..pinned = false, client, from);
    }
    if (order >= 3) t.head = null;

    // 3. El proveedor.
    final source = await _open(t, client, from, headers, answer: true);
    if (source == null) return;
    if (from == 0 && order == 1 && !t.resume) {
      t.head = source..pinned = true;
    }
    await _pump(t, source, client, from,
        record: order <= 3 && source.partial ? _recorder(t, source) : null);
  }

  _Source _source(_Title t, int from, Map<String, String> headers) {
    final clock = Stopwatch()..start();
    t.route
      ..onFailed = ((status, ms, oneUse) =>
          main.send(('pass', status, ms, oneUse)))
      ..onOneUse = (key) {
        if (!t.private && !_private) unawaited(cache.addOneUse(key));
      };
    late final _Source source;
    source = _Source(
        _http,
        Uri.parse(t.url),
        from,
        headers,
        t.route,
        (at, status) => main.send((
              'asked',
              t.url,
              at,
              status,
              clock.elapsedMilliseconds,
              _live,
              source.trips,
            )));
    t.sources.add(source);
    return source;
  }

  /// Pide al proveedor desde [from]. Con [answer], contesta la cabecera (o el
  /// rechazo) al reproductor. null si no hay nada que servir.
  Future<_Source?> _open(
      _Title t, _Client client, int from, Map<String, String> headers,
      {bool answer = false}) async {
    await _alone(t);
    while (!client.isGone && _clients.last != client) {
      // Llegó otra petición mientras tanto: la conexión es suya.
      await Future.any([client.gone, _clients.last.gone]);
      await Future<void>.delayed(Duration.zero); // que salga de la lista
      await _alone(t);
    }
    if (client.isGone) return null;
    var source = _source(t, from, headers);
    unawaited(client.gone.then((_) {
      if (!source.opened) source.cancel();
    }));
    try {
      for (var again = 0;; again++) {
        try {
          await source.open();
          break;
        } on _Refused {
          // La que se acaba de cerrar puede contar todavía en una cuenta de una
          // sola conexión.
          final recent = DateTime.now().difference(_lastClosed);
          if (again == 2 || client.isGone || recent > const Duration(seconds: 6)) {
            rethrow;
          }
          t.sources.remove(source);
          await Future<void>.delayed(Duration(milliseconds: 500 + 1000 * again));
          if (client.isGone || _clients.last != client) return null;
          source = _source(t, from, headers);
        }
      }
    } on _Refused catch (e) {
      t.sources.remove(source);
      if (client.isGone || source.cancelled) return null; // ya hay otra petición
      if (from == 0 && answer) {
        await client.send(_head(e.status));
        return null;
      }
      return _fail(t, client);
    }
    final known = (t.cachedHead ?? t.cachedTail)?.total;
    if (known != null && source.partial && known != source.total) {
      // El archivo ya no es el que se guardó.
      t.cachedHead = t.cachedTail = null;
      if (!t.private) await cache.forget(t.url);
      if (from != 0) {
        t.sources.remove(source..cancel());
        return _fail(t, client);
      }
    }
    if (answer) {
      await client.send(source.partial
          ? _partial(from, source.total, source.type)
          : _head(HttpStatus.ok, type: source.type, length: source.total));
    }
    return source;
  }

  /// Con el título a medio abrir, cerrar la conexión haría creer a mpv que se
  /// acabó. Se avisa a la app, que lo reabre, y mientras se le deja esperando.
  Future<_Source?> _fail(_Title t, _Client client) async {
    main.send(('failed', t.url));
    await Future.any(
        [client.gone, Future<void>.delayed(const Duration(seconds: 15))]);
    return null;
  }

  Future<void> _pump(_Title t, _Source first, _Client client, int from,
      {_Recorder? record}) async {
    var source = first..reader = client;
    var at = from;
    Future<_Source?>? next;
    // Quién hizo esperar a quién: el proveedor (red) o el reproductor.
    final network = Stopwatch(), player = Stopwatch();
    try {
      while (!client.isGone) {
        if (!identical(source.reader, client)) {
          // Otra petición siguió con esta conexión. Si se va, se abre otra.
          await Future.any([client.gone, source.reader!.gone]);
          final more = await _open(t, client, at, source.headers);
          if (more == null) {
            await client.gone;
            break;
          }
          source = more..reader = client;
          continue;
        }
        client.onLeave = source.wake;
        if (source.retired && next == null && at < source.total) {
          // Se cerró para otra petición. Si aquella ya se fue, o esta es la
          // última, se sigue por donde iba; se abre ya, mientras se sirve lo
          // que queda.
          final last = _clients.last;
          if (last == client) {
            next = _open(t, client, source.end, source.headers);
          } else if (at >= source.end) {
            await Future.any([client.gone, last.gone]);
            await Future<void>.delayed(Duration.zero); // que salga de la lista
            continue;
          }
        }
        network.start();
        final chunk = await source.chunkAt(at, () => client.isGone);
        network.stop();
        if (chunk == null) {
          if (client.isGone) break;
          // Mientras esperaba, otra petición se quedó con la conexión.
          if (!identical(source.reader, client)) continue;
          if (source.retired && at < source.total) {
            if (next == null) continue;
            final more = await next;
            next = null;
            if (more == null) {
              if (!client.isGone) await client.gone;
              break;
            }
            t.sources.remove(source);
            source = more..reader = client;
            continue;
          }
          // Servido entero: que sea el reproductor quien cierre.
          if (source.total > 0) {
            at >= source.total ? await client.gone : await _fail(t, client);
          }
          break;
        }
        record?.add(chunk);
        at += chunk.length;
        player.start();
        await client.send(chunk);
        player.stop();
        if (identical(source.reader, client)) source.consumed(at);
      }
    } finally {
      main.send((
        'served',
        from,
        at - from,
        network.elapsedMilliseconds,
        player.elapsedMilliseconds,
        record?.first ?? '',
        record?.needed ?? 0,
      ));
      record?.finish();
      client.onLeave = null;
      if (next != null) {
        unawaited(next.then((s) {
          if (s != null) t.sources.remove(s..cancel());
        }, onError: (Object _) {}));
      }
      // El principio se queda hasta que se vuelva a él (o se salga).
      // Ni se cierra si ya lee de él otra petición: FFmpeg abre antes de cerrar.
      if (t.head != source && identical(source.reader, client)) {
        if (source.live) _lastClosed = DateTime.now();
        t.sources.remove(source..cancel());
      }
    }
  }

  _Recorder _recorder(_Title t, _Source s) => _Recorder(
        start: s.start,
        total: s.total,
        type: s.type,
        save: (piece) {
          final tail = piece.start > 0;
          final old = tail ? t.cachedTail : t.cachedHead;
          if (tail) {
            t.cachedTail = piece;
          } else {
            t.cachedHead = piece;
          }
          // En incógnito sirve mientras se ve, desde la memoria, y nada más.
          if (t.private) return;
          // Lo mismo que ya había en el disco no se vuelve a escribir.
          if ((tail ? t.hadTail : t.hadHead) &&
              old != null &&
              old.total == piece.total &&
              old.bytes.length >= piece.bytes.length) {
            return;
          }
          if (!(tail ? t.hadTail : t.hadHead)) t.created.add(tail);
          _written = _written
              .then((_) => cache.write(t.url, piece, tail: tail))
              .then((_) => main.send(('saved', tail)));
        },
      );

  static List<int> _partial(int from, int total, String type) => _head(
        HttpStatus.partialContent,
        type: type,
        length: total - from,
        range: 'bytes $from-${total - 1}/$total',
      );

  static List<int> _head(int status,
          {String? type, int length = 0, String? range}) =>
      latin1.encode([
        'HTTP/1.1 $status ${status < 300 ? 'OK' : 'Error'}',
        if (type != null) 'Content-Type: $type',
        if (length >= 0) 'Content-Length: $length',
        if (range != null) ...['Content-Range: $range', 'Accept-Ranges: bytes'],
        'Connection: close',
        '\r\n',
      ].join('\r\n'));
}

/// Una petición al proveedor. Lee por delante hasta un tope y, si el proveedor
/// corta antes de tiempo, continúa desde el byte siguiente.
class _Source {
  _Source(this._http, this._uri, this.start, this.headers, this._route,
      this._onAsked);

  final HttpClient _http;
  final Uri _uri;
  final int start;
  final Map<String, String> headers;
  final _Route _route;
  final void Function(int from, int status) _onAsked;

  /// Viajes al proveedor de la última petición: 1, o más si redirige.
  int trips = 0;

  int total = -1; // tamaño del archivo; -1 si no lo dice
  String type = 'application/octet-stream';
  bool partial = false;
  bool opened = false;

  /// No continuar si el proveedor corta; [dropped] dice que cortó.
  bool once = false, dropped = false;

  /// El último que se puso a leer de aquí.
  _Client? reader;

  /// Conservar todo desde el principio (hasta [_keepHead]).
  bool pinned = false;

  final _chunks = Queue<Uint8List>();
  late int _first = start; // posición de `_chunks.first`
  late int _end = start; // siguiente byte por recibir
  int _wanted = 0; // hasta dónde se ha servido
  bool _cancelled = false, _done = false, _retired = false;
  HttpClientRequest? _request;
  StreamIterator<List<int>>? _body;
  Completer<void> _changed = Completer<void>();

  void wake() => _notify();

  void _notify() {
    final c = _changed;
    _changed = Completer<void>();
    c.complete();
  }

  /// ¿Tiene (o está abriendo) una conexión con el proveedor?
  bool get live => !_cancelled && !_done;
  bool get retired => _retired;
  bool get cancelled => _cancelled;
  int get end => _end;
  Iterable<Uint8List> get kept => _chunks;

  /// Espera a tener [bytes] desde el principio, como mucho [time].
  Future<void> gather(int bytes, Duration time) async {
    final limit = Future<void>.delayed(time);
    var late = false;
    unawaited(limit.then((_) => late = true));
    while (live && !late && _end - start < bytes) {
      await Future.any([_changed.future, limit]);
    }
  }

  /// Cierra la conexión y conserva lo recibido. Dice si había algo que cerrar.
  bool retire() {
    if (!live) return false;
    if (!opened) {
      cancel();
      return true;
    }
    _retired = _done = true;
    unawaited(_body?.cancel().catchError((Object _) {}));
    _notify();
    return true;
  }

  bool covers(int at) => !_cancelled && partial && at >= _first && at <= _end;

  Future<HttpClientResponse> _ask(int from) async {
    try {
      final response = await _send(from);
      _onAsked(from, response.statusCode);
      return response;
    } on _Refused catch (e) {
      if (!_cancelled) _onAsked(from, e.status);
      rethrow;
    }
  }

  /// Pide desde [from], siguiendo a mano las redirecciones: así se sabe a dónde
  /// mandan, y la siguiente petición del título va allí directamente.
  Future<HttpClientResponse> _send(int from) async {
    trips = 0;
    final pass = _route.passFor(_uri);
    // Lo que contestó el pase ya usado, si no sirvió (504: no contestó).
    int? failed;
    var failedMs = 0;
    if (pass != null) {
      final clock = Stopwatch()..start();
      HttpClientResponse? again;
      try {
        again = await _get(pass, from, _Route.patience);
      } on _Refused catch (e) {
        if (_cancelled) rethrow;
        failed = e.status;
      }
      failedMs = clock.elapsedMilliseconds;
      if (again != null) {
        if (_isTheFile(again, from)) return again;
        // Contesta, pero no con esto: un error, una página, el archivo desde el
        // principio u otro archivo.
        failed = again.statusCode;
        _drop(again);
        // Que ese cierre salga antes que la petición siguiente.
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (_cancelled) throw const _Refused(HttpStatus.badGateway);
      }
    }
    // Solo es cosa del pase si el recién dado sí vale ([fresh]) y el de antes
    // no: contestó otra cosa o, lo que a la primera pudo ser la red, calló.
    void note(bool fresh) {
      final status = failed;
      if (status == null) return;
      final quiet = status == HttpStatus.gatewayTimeout;
      _route.failed(_uri, status, failedMs,
          refused: fresh && !quiet && status != HttpStatus.badGateway,
          silent: fresh && quiet);
    }

    var uri = _uri;
    for (var hops = 0;; hops++) {
      final HttpClientResponse response;
      try {
        response = await _get(uri, from, const Duration(seconds: 12));
      } on _Refused {
        note(false);
        rethrow;
      }
      if (!response.isRedirect) {
        final ok = response.statusCode < 300;
        note(ok && hops > 0);
        if (ok) _route.learn(hops > 0 ? uri : null);
        return response;
      }
      _drop(response);
      final to = response.headers.value(HttpHeaders.locationHeader);
      // Sin destino o dando vueltas: como lo daba antes quien las seguía.
      if (to == null || hops == _maxHops) {
        note(false);
        throw const _Refused(HttpStatus.badGateway);
      }
      Uri? next;
      try {
        next = uri.resolve(to);
      } catch (_) {}
      if (next == null || !(next.isScheme('http') || next.isScheme('https'))) {
        _route.learn(null); // tampoco vale ya a dónde mandaba antes
        throw const _Refused(HttpStatus.badGateway);
      }
      uri = next;
    }
  }

  static const _maxHops = 5;

  /// Cabeceras que no se llevan a otro servidor al seguir una redirección.
  static const _private = {
    'authorization',
    'proxy-authorization',
    'www-authenticate',
    'cookie',
    'cookie2',
  };

  /// ¿Contesta [response] con el archivo, desde [from]? Un pase gastado puede
  /// dar un error, una página o el archivo entero desde el principio.
  bool _isTheFile(HttpClientResponse response, int from) {
    if (response.statusCode != HttpStatus.partialContent) return false;
    final range = RegExp(r'bytes (\d+)-\d+/(\d+)').firstMatch(
        response.headers.value(HttpHeaders.contentRangeHeader) ?? '');
    final known = total >= 0 ? total : _route.total;
    return range != null &&
        int.parse(range[1]!) == from &&
        (known < 0 || int.parse(range[2]!) == known);
  }

  void _drop(HttpClientResponse response) =>
      unawaited(response.listen(null).cancel().catchError((Object _) {}));

  Future<HttpClientResponse> _get(Uri uri, int from, Duration limit) async {
    try {
      trips++;
      final request = _request = await _http.getUrl(uri);
      if (_cancelled) {
        request.abort();
        throw const _Refused(HttpStatus.badGateway);
      }
      request.followRedirects = false;
      request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
      // A otro servidor no van las credenciales que el reproductor mandó a este.
      final away = uri.host.toLowerCase() != _uri.host.toLowerCase();
      headers.forEach((name, value) {
        if (!away || !_private.contains(name.toLowerCase())) {
          request.headers.set(name, value);
        }
      });
      request.persistentConnection = false; // como mpv: ninguna se queda abierta
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-');
      return await request.close().timeout(limit, onTimeout: () {
        request.abort();
        throw const _Refused(HttpStatus.gatewayTimeout);
      });
    } on _Refused {
      rethrow;
    } catch (_) {
      throw const _Refused(HttpStatus.badGateway);
    }
  }

  Future<void> open() async {
    final response = await _ask(start);
    if (response.statusCode >= 300) {
      unawaited(response.drain<void>().catchError((_) {}));
      throw _Refused(response.statusCode);
    }
    final range = RegExp(r'bytes (\d+)-\d+/(\d+)').firstMatch(
        response.headers.value(HttpHeaders.contentRangeHeader) ?? '');
    partial = response.statusCode == HttpStatus.partialContent &&
        range != null &&
        int.parse(range[1]!) == start;
    if (partial) {
      total = int.parse(range![2]!);
    } else if (start == 0) {
      total = response.contentLength;
    } else {
      // Sin saltos en este servidor: lo que llega no es lo pedido.
      unawaited(response.listen(null).cancel());
      throw const _Refused(HttpStatus.badGateway);
    }
    type = response.headers.value(HttpHeaders.contentTypeHeader) ?? type;
    _route.total = partial ? total : -1;
    opened = true;
    _body = StreamIterator(response);
    unawaited(_fill());
  }

  Future<void> _fill() async {
    var drops = 0;
    while (live) {
      if (_full) {
        await _changed.future;
        continue;
      }
      var more = false;
      try {
        more = await _body!.moveNext().timeout(const Duration(seconds: 8));
      } catch (_) {}
      if (!live) return;
      if (more) {
        final raw = _body!.current;
        final chunk = raw is Uint8List ? raw : Uint8List.fromList(raw);
        if (chunk.isEmpty) continue;
        _chunks.add(chunk);
        _end += chunk.length;
        drops = 0;
        _notify();
        continue;
      }
      if (partial && _end < total && once) {
        dropped = true;
        break;
      }
      if (!partial || _end >= total || ++drops > 4) break;
      unawaited(_body!.cancel().catchError((Object _) {}));
      await Future<void>.delayed(Duration(milliseconds: 250 << drops));
      if (!live) return;
      try {
        final again = await _ask(_end);
        final same = again.statusCode == HttpStatus.partialContent &&
            (again.headers.value(HttpHeaders.contentRangeHeader) ?? '')
                .endsWith('/$total');
        if (!live || !same) {
          unawaited(again.listen(null).cancel());
          if (!live) return;
          throw const _Refused(HttpStatus.badGateway); // otro corte más
        }
        _body = StreamIterator(again);
      } on _Refused {
        _body = StreamIterator(const Stream.empty());
      }
    }
    _done = true;
    _notify();
  }

  bool get _full => pinned
      ? _end - _first >= _keepHead
      : _end - (_wanted > _first ? _wanted : _first) >= _ahead;

  /// El trozo que empieza en [at], cuando llegue; null si ya no llegará.
  Future<Uint8List?> chunkAt(int at, bool Function() gone) async {
    while (!_cancelled && !gone() && at >= _first) {
      var p = _first;
      for (final c in _chunks) {
        if (at < p + c.length) return Uint8List.sublistView(c, at - p);
        p += c.length;
      }
      if (_done) return null;
      await _changed.future;
    }
    return null;
  }

  /// Ya servido hasta [at]: lo de antes sobra, salvo que se esté conservando.
  void consumed(int at) {
    _wanted = at;
    // Quien lee ha llegado al tope de lo conservado: no va a volver.
    if (pinned && at - _first >= _keepHead - _ahead) pinned = false;
    if (!pinned) {
      while (_chunks.isNotEmpty && _first + _chunks.first.length <= at) {
        _first += _chunks.removeFirst().length;
      }
    }
    _notify();
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!opened) _request?.abort();
    unawaited(_body?.cancel().catchError((Object _) {}));
    _chunks.clear();
    _notify();
  }
}

/// Un trozo del archivo que hace falta para abrirlo: la cabecera o el índice.
class IndexPiece {
  IndexPiece(this.start, this.total, this.type, this.bytes);
  final int start;
  final int total;
  final String type;
  final Uint8List bytes;
  int get end => start + bytes.length;

  /// Un índice de MP4 puede haberse quedado a medias: se cortó para reproducir.
  bool get whole =>
      start == 0 ||
      bytes.length < 8 ||
      String.fromCharCodes(bytes, 4, 8) != 'moov' ||
      end >= total ||
      ByteData.sublistView(bytes).getUint32(0) <= bytes.length;
  bool covers(int at) => at >= start && at < end;

  /// Lo que se manda de una vez.
  static const maxSlice = _mega ~/ 4;

  /// El trozo que empieza en [at], de [maxSlice] como mucho.
  Uint8List slice(int at) => Uint8List.sublistView(
      bytes, at - start, at - start + maxSlice < bytes.length ? at - start + maxSlice : null);
}

/// Va juntando lo servido hasta tener la pieza entera; si no lo es, la descarta.
class _Recorder {
  _Recorder(
      {required this.start,
      required this.total,
      required this.type,
      required this.save});
  final int start, total;
  final String type;
  final void Function(IndexPiece) save;
  final _bytes = BytesBuilder(copy: false);
  int? _need;
  bool _over = false;
  bool get over => _over;

  /// Para el registro: la primera caja y lo que pesa la pieza.
  String first = '';
  int needed = 0;

  /// Del principio de un MP4 con el índice al final, lo menos que sirve.
  int _least = 0;

  void add(Uint8List chunk) {
    if (_over) return;
    _bytes.add(chunk);
    if (_need == null && _bytes.length >= 64) {
      final head = _bytes.toBytes();
      _need = neededBytes(head, start, total);
      if (start == 0) _least = leastHead(head);
      final kind = String.fromCharCodes(head, 4, 8);
      first = RegExp(r'^[a-z0-9]{4}$').hasMatch(kind) ? kind : 'otra';
      needed = first == 'moov' ? ByteData.sublistView(head).getUint32(0) : _need!;
      if (_need == 0 || _need! > _maxIndex) return _stop();
    }
    if (_need != null && _bytes.length >= _need!) {
      save(IndexPiece(
          start, total, type, Uint8List.sublistView(_bytes.toBytes(), 0, _need)));
      _stop();
    }
  }

  /// El reproductor se fue. De un MKV sirve lo que haya leído; el índice de un
  /// MP4 lo lee entero. Del principio de un MP4 con el índice al final lee hasta
  /// ver dónde empiezan los datos y se va a por el índice: con una red lenta, con
  /// menos de lo previsto. Eso mismo es lo que volverá a leer al reanudar.
  void finish() {
    if (_over || _need == null) return _stop();
    if (start == 0 && (_least == 0 || _bytes.length < _least)) return _stop();
    save(IndexPiece(start, total, type, Uint8List.fromList(_bytes.toBytes())));
    _stop();
  }

  void _stop() {
    _over = true;
    _bytes.clear();
  }
}

/// Cuántos bytes desde [start] forman la pieza que vuelve a hacer falta al
/// reabrir, según sus primeros bytes; 0 si no es ninguna.
int neededBytes(Uint8List bytes, int start, int total) {
  final data = ByteData.sublistView(bytes);
  bool ebml(int a) => data.getUint32(0) == a;
  if (start > 0) {
    if (String.fromCharCodes(bytes, 4, 8) == 'moov') {
      final size = data.getUint32(0);
      return size > 1 ? size : total - start;
    }
    return ebml(0x1C53BB6B) ? total - start : 0; // Cues de Matroska
  }
  if (ebml(0x1A45DFA3)) return _mega < total ? _mega : total;
  if (String.fromCharCodes(bytes, 4, 8) != 'ftyp') return 0;
  // Las cajas de nivel superior que se ven desde aquí, hasta los datos o el final
  // del índice.
  var at = 0;
  while (at + 16 <= bytes.length) {
    final kind = String.fromCharCodes(bytes, at + 4, at + 8);
    if (kind == 'mdat') return _mega ~/ 4 < total ? _mega ~/ 4 : total;
    var size = data.getUint32(at);
    if (size == 1) size = data.getUint32(at + 8) * 0x100000000 + data.getUint32(at + 12);
    if (size < 8) return 0;
    at += size;
    if (kind == 'moov') return at + 64 * 1024 < total ? at + 64 * 1024 : total;
  }
  return 0;
}

/// Lo menos que hay que tener del principio de un MP4 para abrirlo sin pedirlo:
/// hasta donde empiezan los datos, si el índice va detrás; 0 si no es el caso.
/// Nunca menos de [minHead]: el reproductor lee por bloques.
int leastHead(Uint8List bytes) {
  if (bytes.length < 16 || String.fromCharCodes(bytes, 4, 8) != 'ftyp') return 0;
  final data = ByteData.sublistView(bytes);
  for (var at = 0; at + 16 <= bytes.length;) {
    final kind = String.fromCharCodes(bytes, at + 4, at + 8);
    if (kind == 'mdat') return at + 16 > minHead ? at + 16 : minHead;
    if (kind == 'moov') return 0;
    var size = data.getUint32(at);
    if (size == 1) size = data.getUint32(at + 8) * 0x100000000 + data.getUint32(at + 12);
    if (size < 8) return 0;
    at += size;
  }
  return 0;
}

const minHead = 32 * 1024;

/// Dónde puede estar el índice de un MP4 que lo lleva al final, según los [bytes]
/// que hay en [start]: tras los datos, o tras un relleno.
int? farIndex(Uint8List bytes, int total, int start) {
  final data = ByteData.sublistView(bytes);
  for (var at = 0; at + 16 <= bytes.length;) {
    final kind = String.fromCharCodes(bytes, at + 4, at + 8);
    if (kind == 'moov' || at == 0 && start == 0 && kind != 'ftyp') return null;
    var size = data.getUint32(at);
    if (size == 1) size = data.getUint32(at + 8) * 0x100000000 + data.getUint32(at + 12);
    if (size < 8) return null;
    at += size;
    if (kind == 'mdat' || start > 0) {
      return start + at < total ? start + at : null;
    }
  }
  return null;
}

/// Índices de lo último que se abrió, en la carpeta temporal: el sistema puede
/// borrarla cuando quiera. El nombre es un resumen de la dirección, que lleva la
/// clave de la cuenta.
class IndexCache {
  IndexCache(this.directory, {this.maxBytes = 96 * _mega});
  final Directory directory;
  final int maxBytes;

  /// Lo que no se ha vuelto a abrir en este tiempo se borra. Null = no caduca.
  Duration? maxAge;

  File _file(String url, bool tail) =>
      File('${directory.path}/${sha1.convert(utf8.encode(url))}.${tail ? 'f' : 'p'}');

  /// [touch]: cuenta como usado ahora (lo que no se usa es lo primero que se
  /// borra). En incógnito no: ni la fecha cambia.
  Future<IndexPiece?> read(String url,
      {required bool tail, bool touch = true}) async {
    try {
      final file = _file(url, tail);
      final raw = await file.readAsBytes();
      final cut = raw.indexOf(10);
      final h = jsonDecode(utf8.decode(raw.sublist(0, cut))) as Map;
      final bytes = Uint8List.sublistView(raw, cut + 1);
      if (bytes.length != h['n']) return null; // se quedó a medias
      if (touch) {
        unawaited(file.setLastModified(DateTime.now()).catchError((_) {}));
      }
      return IndexPiece(
          h['start'] as int, h['total'] as int, h['type'] as String, bytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String url, IndexPiece p, {required bool tail}) async {
    try {
      await directory.create(recursive: true);
      final file = _file(url, tail);
      final part = File('${file.path}.parte');
      final out = part.openWrite()
        ..write(jsonEncode({
          'start': p.start,
          'total': p.total,
          'type': p.type,
          'n': p.bytes.length,
        }))
        ..write('\n')
        ..add(p.bytes); // tal cual: son megas
      await out.close();
      await part.rename(file.path);
      await _trim();
    } catch (_) {
      // Sin sitio o sin permiso: la próxima vez se pide otra vez.
    }
  }

  /// Servidores cuyos pases valen una sola vez: un resumen por línea, sin
  /// nombres, direcciones ni claves.
  File get _oneUse => File('${directory.path}/un-uso');

  Future<Set<String>> oneUse() async {
    try {
      return {
        for (final line in await _oneUse.readAsLines())
          if (RegExp(r'^[0-9a-f]{40}$').hasMatch(line)) line,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> addOneUse(String key) async {
    try {
      await directory.create(recursive: true);
      final all = {...await oneUse(), key};
      // Los últimos: la lista no crece sin fin.
      final kept = all.length > 64 ? all.skip(all.length - 64) : all;
      final part = File('${_oneUse.path}.parte');
      await part.writeAsString('${kept.join('\n')}\n', flush: true);
      await part.rename(_oneUse.path);
    } catch (_) {
      // Sin sitio o sin permiso: se volverá a aprender.
    }
  }

  Future<void> remove(String url, {required bool tail}) async {
    try {
      await _file(url, tail).delete();
    } catch (_) {}
  }

  Future<void> forget(String url) async {
    for (final tail in const [true, false]) {
      try {
        await _file(url, tail).delete();
      } catch (_) {}
    }
  }

  Future<void> _trim() async {
    final files = [
      await for (final f in directory.list())
        if (f is File) (f, await f.stat()),
    ]..sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var sum = 0;
    for (final (file, stat) in files) {
      sum += stat.size;
      final age = maxAge;
      if (sum > maxBytes ||
          age != null && DateTime.now().difference(stat.modified) > age) {
        await file.delete();
      }
    }
  }
}
