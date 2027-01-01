import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rensi_iptv/playback/live_relay/hls_playlist.dart';

/// A dónde puede conectarse un canal del relevo. Solo vale con HLS
/// encendido: es la fábrica de conexiones de su cliente HTTP, así que TODA
/// conexión del canal pasa por aquí y lo que se comprueba es exactamente la
/// dirección a la que se conecta (se resuelve una vez y se conecta a esa).
///
/// La primera conexión del canal (la de su propia dirección) fija de qué
/// clase de red es el origen, con la dirección a la que de verdad se conectó
/// y para siempre: no se vuelve a preguntar al DNS por ello. Después, a este
/// aparato, al enlace local o a una red privada solo se va si el origen es de
/// esa misma clase (hay quien tiene el servidor en casa; una lista de fuera
/// no manda al relevo a husmear dentro).
class HlsNet {
  HlsNet({
    Future<List<InternetAddress>> Function(String host)? resolve,
    Future<Socket> Function(InternetAddress address, int port)? dial,
  }) : _resolve = resolve ?? lookup,
       _dial = dial ?? _open;

  final Future<List<InternetAddress>> Function(String host) _resolve;
  final Future<Socket> Function(InternetAddress address, int port) _dial;

  static const _patience = Duration(seconds: 5);

  /// Lo que se espera a cada dirección de un servidor que tiene varias.
  static const perAddress = Duration(milliseconds: 1500);

  /// La clase de red del origen (`null`: aún no se ha conectado).
  int? origin;

  /// Se ha negado alguna conexión (el canal quería ir adonde no puede).
  bool blocked = false;

  static Future<Socket> _open(InternetAddress address, int port) =>
      Socket.connect(address, port, timeout: _patience);

  /// Las direcciones del servidor [host].
  static Future<List<InternetAddress>> lookup(String host) async {
    var name = host;
    if (name.startsWith('[') && name.endsWith(']')) {
      name = name.substring(1, name.length - 1);
    }
    final literal = InternetAddress.tryParse(name);
    if (literal != null) return [literal];
    return InternetAddress.lookup(name).timeout(_patience);
  }

  /// De qué red es una dirección: 0 pública, 1 este aparato, 2 enlace local,
  /// 3 red privada.
  static int netOf(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 4) {
      if (b[0] == 127 || b[0] == 0) return 1;
      if (b[0] == 169 && b[1] == 254) return 2;
      if (b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 100 && b[1] >= 64 && b[1] < 128)) {
        return 3;
      }
      return 0;
    }
    if (b.length == 16) {
      final zeros = b.take(10).every((x) => x == 0);
      int inner(int at) => netOf(
        InternetAddress.fromRawAddress(
          Uint8List.fromList(b.sublist(at, at + 4)),
        ),
      );
      // Una IPv4 metida en una IPv6: `::ffff:a.b.c.d`, la compatible
      // `::a.b.c.d`, NAT64 (`64:ff9b::/96`) y 6to4 (`2002:AABB:CCDD::/16`).
      // Es de dentro si lo es la IPv4 que lleva.
      if (zeros && b[10] == 0xff && b[11] == 0xff) return inner(12);
      if (zeros &&
          b[10] == 0 &&
          b[11] == 0 &&
          (b[12] != 0 || b[13] != 0 || b[14] != 0 || b[15] > 1)) {
        return inner(12);
      }
      if (b[0] == 0 &&
          b[1] == 0x64 &&
          b[2] == 0xff &&
          b[3] == 0x9b &&
          b.skip(4).take(8).every((x) => x == 0)) {
        return inner(12);
      }
      if (b[0] == 0x20 && b[1] == 0x02) return inner(2);
      if (zeros && b.skip(10).take(5).every((x) => x == 0) && b[15] <= 1) {
        return 1;
      }
      if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return 2;
      if ((b[0] & 0xfe) == 0xfc) return 3;
    }
    return 0;
  }

  /// ¿Se puede ir a [address]?
  bool allows(InternetAddress address) {
    final net = netOf(address);
    return origin == null || net == 0 || net == origin;
  }

  /// La fábrica de conexiones del cliente HTTP del canal.
  Future<ConnectionTask<Socket>> connect(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (!(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const SocketException('esquema no permitido');
    }
    final all = await _resolve(uri.host);
    final allowed = all.where(allows).toList();
    if (allowed.isEmpty) {
      if (all.isNotEmpty) blocked = true;
      throw const SocketException('destino no permitido');
    }
    // IPv4 primero (en muchas casas el IPv6 está a medias), y poco rato por
    // dirección: una que no contesta no se come el plazo de las demás.
    final order = [
      ...allowed.where((a) => a.type == InternetAddressType.IPv4),
      ...allowed.where((a) => a.type != InternetAddressType.IPv4),
    ];
    Future<Socket> dial() async {
      Object? last;
      final whole = Stopwatch()..start();
      for (final address in order) {
        final left = _patience - whole.elapsed;
        if (left <= Duration.zero) break;
        // La última (o la única) tiene todo lo que quede.
        final wait = identical(address, order.last) || left < perAddress
            ? left
            : perAddress;
        Socket? socket;
        try {
          final pending = _dial(address, uri.port);
          socket = await pending.timeout(
            wait,
            onTimeout: () {
              // Si acaba conectando tarde, se cierra.
              unawaited(pending.then((s) => s.destroy(), onError: (_) {}));
              throw const SocketException('sin respuesta');
            },
          );
          // El origen es adonde se ha conectado de verdad la primera vez.
          origin ??= netOf(address);
          if (!uri.isScheme('https')) return socket;
          return await SecureSocket.secure(
            socket,
            host: uri.host,
            onBadCertificate: (_) => true,
          );
        } catch (e) {
          // Sin TLS no se deja abierto el enchufe en claro.
          socket?.destroy();
          last = e;
        }
      }
      throw last ?? const SocketException('sin dirección');
    }

    return ConnectionTask.fromSocket(dial(), () {});
  }
}

/// El relevo no puede con esta lista: la abre el reproductor, como siempre.
class HlsUnsupported {
  const HlsUnsupported(this.why);
  final String why;
}

/// Un canal HLS (lista + trozos MPEG-TS) visto como lo que el relevo sabe
/// llevar: UN flujo MPEG-TS seguido.
///
/// Es el único que habla con el proveedor por ese canal, y siempre de una en
/// una: pide la lista, baja los trozos nuevos uno detrás de otro, y vuelve a
/// pedir la lista. Nunca hay dos peticiones a la vez.
///
/// Ritmo: la lista no se pide más que cada `TARGETDURATION` (mínimo
/// [minReloadMs]), también al reponerse de un fallo; cada trozo se pide una
/// vez (dos si falla; a la segunda se salta). Los reintentos y sus esperas son
/// los del canal, los mismos que con un flujo continuo: cada «conexión» que el
/// canal abre ([reopen]) es una sesión de estas.
///
/// Nada de lo que apunta ([note]) lleva direcciones: solo números.
class HlsSource {
  HlsSource({
    required this.url,
    required this.client,
    required this.net,
    required this.note,
    required this.limits,
    required this.isTs,
  });

  /// La dirección del canal (la lista que se pidió).
  final Uri url;

  /// El cliente con el que se pide ahora (lo pone y lo cierra el canal).
  final HttpClient Function() client;

  /// A dónde puede ir (lo comprueba al conectar; ver [HlsNet]).
  final HlsNet net;
  final void Function(String event, Map<String, Object> data) note;
  final HlsLimits limits;

  /// ¿Empieza como MPEG-TS?
  final bool Function(Uint8List start) isTs;

  static const patience = Duration(seconds: 5);

  /// Un trozo que deja de llegar a media bajada se da por cortado.
  static const stall = Duration(seconds: 8);

  /// Lo menos que se espera entre dos peticiones de la lista.
  static const minReloadMs = 2000;

  /// Por cuántos trozos del final se empieza (como FFmpeg).
  static const startBack = 3;

  /// Señales que van por el flujo, entre los datos, para el empalmador: lo
  /// siguiente no sigue a lo anterior (lo dice la lista, o se perdieron
  /// trozos), o sigue justo donde se dejó.
  static final jumpTag = Uint8List(0);
  static final jumpGap = Uint8List(0);
  static final mend = Uint8List(0);

  static bool isMark(List<int> data) =>
      identical(data, jumpTag) ||
      identical(data, jumpGap) ||
      identical(data, mend);

  /// La lista de medios que se sigue (la elegida, si había varias calidades).
  Uri? _variant;

  /// El siguiente trozo que toca entregar.
  int? _next;

  /// `TARGETDURATION` de la lista que se sigue.
  int targetMs = 6000;

  /// Cada cuánto, como mucho, se pide la lista: su `TARGETDURATION`, que va
  /// de 2 a 30 s (fuera de eso la lista no se sirve).
  int get reloadMs =>
      targetMs.clamp(HlsPlaylist.minTargetMs, HlsPlaylist.maxTargetMs);

  /// Lo más que puede pesar un trozo: por encima se deja de bajar y se salta
  /// (un «trozo» sin fin no es un trozo).
  @visibleForTesting
  static int maxSegmentBytes = 64 << 20;

  /// Si faltan por entregar más trozos que estos (la lista ha corrido mucho:
  /// una espera larga, una lista hostil), no se bajan todos: se salta al
  /// final.
  static const maxBehind = 6;

  /// Redirecciones que se siguen en una petición.
  static const maxRedirects = 5;

  /// Lo más que se espera una lista entera (una servida a goteo).
  static const listPatience = Duration(seconds: 15);

  /// Lo que es normal estar sin datos entre un trozo y el siguiente.
  int get quietMs => 2 * reloadMs + 2000;

  final _sinceList = Stopwatch();

  /// Galletas: de qué servidor o dominio, si valen para sus subdominios, y
  /// nombre y valor.
  final _jar = <(String, bool, String, String)>[];

  /// El dominio registrable de [host] (`ejemplo.com`, `ejemplo.co.uk`), a ojo:
  /// sin lista de sufijos públicos, los de dos letras con un segundo nivel
  /// corto cuentan como sufijo. `null` si no tiene (una IP, un nombre suelto).
  static String? registrable(String host) {
    if (InternetAddress.tryParse(host) != null || host.contains(':')) {
      return null;
    }
    final labels = host.toLowerCase().split('.');
    if (labels.length < 2 || labels.any((l) => l.isEmpty)) return null;
    var take = 2;
    if (labels.length >= 3 &&
        labels.last.length == 2 &&
        labels[labels.length - 2].length <= 3) {
      take = 3;
    }
    return labels.sublist(labels.length - take).join('.');
  }

  /// Guarda una galleta que puso [host]. Con `Domain`, vale para ese dominio
  /// y sus subdominios solo si [host] es de él y no es más ancho que su
  /// dominio registrable; si es más ancho, solo para [host]; si es de otro
  /// dominio, no se guarda.
  void keepCookie(String host, String name, String value, [String? domain]) {
    final from = host.toLowerCase();
    var scope = (domain ?? '').toLowerCase();
    if (scope.startsWith('.')) scope = scope.substring(1);
    var wide = false;
    if (scope.isNotEmpty) {
      final own = registrable(from);
      if (!(from == scope || from.endsWith('.$scope'))) {
        return; // de otro dominio: no se guarda
      }
      if (own != null && (scope == own || scope.endsWith('.$own'))) {
        wide = true;
      } else {
        // Más ancho que su dominio registrable (o no se sabe cuál es): vale
        // solo para quien la puso.
        scope = from;
      }
    } else {
      scope = from;
    }
    _jar
      ..removeWhere((c) => c.$1 == scope && c.$3 == name)
      ..add((scope, wide, name, value));
    if (_jar.length > 50) _jar.removeAt(0);
  }

  /// Lo que se manda en `Cookie` a [host] (vacío: nada).
  String cookiesFor(String host) {
    final to = host.toLowerCase();
    return [
      for (final c in _jar)
        if (c.$1 == to || (c.$2 && to.endsWith('.${c.$1}'))) '${c.$3}=${c.$4}',
    ].join('; ');
  }

  int _run = 0;
  int _failedSeq = -1;
  bool _partial = false, _gap = false, _delivered = false;

  /// Por qué ya no se puede seguir (la lista ha cambiado a algo no cubierto).
  String? unsupported;

  /// Peticiones hechas al proveedor (listas y trozos), y cuántas a la vez
  /// como mucho (siempre 1).
  int requests = 0;

  void keepCookies(Uri from, HttpClientResponse response) {
    try {
      for (final c in response.cookies) {
        keepCookie(from.host, c.name, c.value, c.domain);
      }
    } catch (_) {}
  }

  /// Empieza con la primera lista, que ya pidió el canal: [text], leída de
  /// [from] (adonde llevaron las redirecciones). Devuelve el flujo, un
  /// [HlsUnsupported], o `null`/el código si el proveedor falla.
  Future<Object?> start(String text, Uri from) async {
    final run = ++_run;
    requests++;
    _sinceList
      ..reset()
      ..start();
    var list = HlsPlaylist.parse(text);
    if (list.unsupported case final why?) return HlsUnsupported(why);
    var base = from;
    if (list.isMaster) {
      final picked = list.pick(limits);
      final variant = picked.variant;
      if (variant == null) return HlsUnsupported(picked.why!);
      final target = from.resolve(variant.uri);
      if (!_web(target)) return const HlsUnsupported('ilegible');
      _variant = target;
      note('hls', {
        'variantes': list.variants.length,
        'alto': variant.height,
        'kbps': variant.bandwidth ~/ 1000,
      });
      final loaded = await _load(run);
      if (loaded is! _Media) return loaded;
      list = loaded.list;
      base = loaded.base;
    } else {
      _variant = url;
      targetMs = list.targetMs;
    }
    // Antes de decir que sí: el primer trozo tiene que ser MPEG-TS.
    final pending = _pending(list);
    if (pending.isEmpty) return const HlsUnsupported('ilegible');
    final target = base.resolve(pending.first.uri);
    if (!_web(target)) return const HlsUnsupported('ilegible');
    final first = await _get(target, run);
    if (unsupported case final why?) return HlsUnsupported(why);
    if (first is! _Got) return null;
    final input = StreamIterator<List<int>>(first.response);
    final head = BytesBuilder(copy: false);
    try {
      while (head.length < 188 * 4 &&
          await input.moveNext().timeout(patience)) {
        head.add(input.current);
      }
    } catch (_) {
      await input.cancel().catchError((_) {});
      return null;
    }
    final startBytes = head.takeBytes();
    if (!isTs(startBytes)) {
      await input.cancel().catchError((_) {});
      return const HlsUnsupported('no_ts');
    }
    return _session(run, list, base, opened: (input, startBytes));
  }

  /// Otra sesión tras cortarse la anterior: sigue por donde iba.
  Future<Object?> reopen() async {
    final run = ++_run;
    if (unsupported case final why?) return HlsUnsupported(why);
    if (!await _breathe(run)) return null;
    final loaded = await _load(run);
    if (loaded is! _Media) return loaded;
    return _session(run, loaded.list, loaded.base);
  }

  /// Se acabó: nada más se pide.
  void close() => _run++;

  static bool _web(Uri uri) => uri.isScheme('http') || uri.isScheme('https');

  /// Espera a que toque volver a pedir la lista. Falso si ya no hace falta.
  Future<bool> _breathe(int run) async {
    if (_sinceList.isRunning) {
      final wait = reloadMs - _sinceList.elapsedMilliseconds;
      if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    }
    return run == _run;
  }

  /// Una petición, siguiendo las redirecciones a mano (con sus galletas).
  /// Devuelve la respuesta 200, el código si es otro, o `null`.
  Future<Object?> _get(Uri uri, int run) async {
    var at = uri;
    try {
      for (var hop = 0; hop <= maxRedirects; hop++) {
        if (run != _run || !_web(at)) return null;
        requests++;
        final call = await client().getUrl(at).timeout(patience);
        call.followRedirects = false;
        call.headers
          ..removeAll(HttpHeaders.acceptEncodingHeader)
          ..set(HttpHeaders.acceptHeader, '*/*');
        final cookies = cookiesFor(at.host);
        if (cookies.isNotEmpty) {
          call.headers.set(HttpHeaders.cookieHeader, cookies);
        }
        final response = await call.close().timeout(patience);
        if (run != _run) {
          unawaited(response.drain<void>().catchError((_) {}));
          return null;
        }
        keepCookies(at, response);
        final code = response.statusCode;
        if (code == HttpStatus.ok) return _Got(response, at);
        // Lo que diga no se mira ni se apunta: se suelta.
        await response
            .drain<void>()
            .timeout(const Duration(seconds: 2))
            .catchError((_) {});
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (response.isRedirect && location != null) {
          at = at.resolve(location);
          continue;
        }
        return code;
      }
    } catch (_) {}
    // Quería ir adonde no puede: ni se ha pedido ni se sigue.
    if (net.blocked) unsupported ??= 'destino';
    return null;
  }

  /// Pide la lista de medios. Un [_Media], un [HlsUnsupported], el código con
  /// el que la niega, o `null`.
  Future<Object?> _load(int run) async {
    final variant = _variant;
    if (variant == null) return null;
    _sinceList
      ..reset()
      ..start();
    final got = await _get(variant, run);
    if (unsupported case final why?) return HlsUnsupported(why);
    if (got is! _Got) {
      note('hls_fallo', {'que': 'lista', 'estado': got is int ? got : 'fallo'});
      return got;
    }
    final body = BytesBuilder(copy: false);
    final whole = Stopwatch()..start();
    try {
      await for (final chunk in got.response.timeout(patience)) {
        body.add(chunk);
        if (body.length > HlsPlaylist.maxBytes) break;
        if (whole.elapsed > listPatience) throw TimeoutException('lista');
      }
    } catch (_) {
      note('hls_fallo', const {'que': 'lista', 'estado': 'fallo'});
      return null;
    }
    if (run != _run) return null;
    if (body.length > HlsPlaylist.maxBytes) {
      return HlsUnsupported(unsupported = 'ilegible');
    }
    final list = HlsPlaylist.parse(
      utf8.decode(body.takeBytes(), allowMalformed: true),
    );
    if (list.unsupported != null || list.isMaster) {
      return HlsUnsupported(unsupported = list.unsupported ?? 'ilegible');
    }
    targetMs = list.targetMs;
    return _Media(list, got.at);
  }

  /// Los trozos de [list] que faltan por entregar, en orden.
  List<HlsSegment> _pending(HlsPlaylist list) {
    final all = list.segments;
    if (all.isEmpty) return const [];
    final back = all.length > startBack ? all.length - startBack : 0;
    final next = _next;
    if (next == null) {
      _next = all[back].seq;
    } else if (next < all.first.seq) {
      // Lo que tocaba ya no está: se perdió. Se sigue por el final.
      _next = all[back].seq;
      _gap = true;
    } else if (next > all.last.seq + 1 + (all.length > 10 ? all.length : 10)) {
      // La numeración ha vuelto a empezar.
      _next = all[back].seq;
      _gap = true;
    } else if (all.last.seq - next + 1 > maxBehind) {
      // Se ha quedado muy atrás: no se baja todo lo que falta.
      _next = all[back].seq;
      _gap = true;
    }
    final from = _next!;
    return [
      for (final s in all)
        if (s.seq >= from) s,
    ];
  }

  Stream<List<int>> _session(
    int run,
    HlsPlaylist first,
    Uri firstBase, {
    (StreamIterator<List<int>>, Uint8List)? opened,
  }) {
    late final StreamController<List<int>> out;
    Completer<void>? resumed;
    bool live() => run == _run && !out.isClosed;

    Future<void> deliver(List<int> data) async {
      if (!live()) return;
      out.add(data);
      while (out.isPaused && live()) {
        await (resumed ??= Completer<void>()).future;
      }
    }

    /// Verdadero si el trozo ha salido entero.
    Future<bool> segment(HlsSegment s, Uri base) async {
      StreamIterator<List<int>> input;
      Uint8List? head;
      if (opened case (final it, final start)) {
        opened = null;
        input = it;
        head = start;
      } else {
        final target = base.resolve(s.uri);
        final got = await _get(target, run);
        if (unsupported != null) return false;
        if (got is! _Got) {
          note('hls_fallo', {
            'que': 'trozo',
            'estado': got is int ? got : 'fallo',
          });
          // Un trozo que el proveedor niega dos veces no va a llegar: fuera.
          if (got is int && live()) {
            if (_failedSeq == s.seq) {
              _next = s.seq + 1;
              _gap = true;
              _partial = false;
            } else {
              _failedSeq = s.seq;
            }
          }
          return false;
        }
        input = StreamIterator<List<int>>(got.response);
      }
      var sent = 0;
      try {
        if (_gap) {
          // Se han perdido trozos: lo que viene no sigue a lo anterior.
          await deliver(jumpGap);
        } else if (_partial) {
          // Se repite un trozo que salió a medias: el empalmador (que busca
          // desde el corte) descarta lo ya entregado.
        } else if (s.discontinuity && _delivered) {
          await deliver(jumpTag);
        } else if (_resumed) {
          await deliver(mend);
        }
        _resumed = false;
        _gap = false;
        if (head != null && head.isNotEmpty) {
          sent += head.length;
          await deliver(head);
        }
        while (live() && await input.moveNext().timeout(stall)) {
          final chunk = input.current;
          sent += chunk.length;
          if (sent > maxSegmentBytes) {
            note('hls_fallo', const {'que': 'trozo', 'estado': 'grande'});
            _next = s.seq + 1;
            _gap = true;
            _partial = false;
            _delivered = true;
            return false;
          }
          await deliver(chunk);
        }
        if (!live()) return false;
        _partial = false;
        _delivered = true;
        _next = s.seq + 1;
        return true;
      } catch (_) {
        note('hls_fallo', const {'que': 'trozo', 'estado': 'cortado'});
        if (sent > 0) {
          _partial = true;
          _delivered = true;
        }
        return false;
      } finally {
        await input.cancel().catchError((_) {});
      }
    }

    Future<void> work() async {
      try {
        var list = first;
        var base = firstBase;
        _resumed = opened == null;
        while (live()) {
          for (final s in _pending(list)) {
            if (!live()) return;
            if (!await segment(s, base)) return;
          }
          if (!await _breathe(run) || !live()) return;
          final loaded = await _load(run);
          if (loaded is! _Media) return;
          list = loaded.list;
          base = loaded.base;
        }
      } catch (_) {
      } finally {
        if (!out.isClosed) unawaited(out.close());
      }
    }

    // Síncrono: la pausa de quien lee se ve al momento, y no se acumula
    // más de un tramo sin entregar.
    out = StreamController<List<int>>(
      sync: true,
      onListen: work,
      onResume: () {
        resumed?.complete();
        resumed = null;
      },
      onCancel: () {
        if (run == _run) _run++;
        resumed?.complete();
        resumed = null;
      },
    );
    return out.stream;
  }

  /// La sesión empieza tras un corte (el empalmador está buscando).
  bool _resumed = false;
}

class _Got {
  _Got(this.response, this.at);
  final HttpClientResponse response;

  /// De dónde ha venido al final (tras las redirecciones).
  final Uri at;
}

class _Media {
  _Media(this.list, this.base);
  final HlsPlaylist list;
  final Uri base;
}
