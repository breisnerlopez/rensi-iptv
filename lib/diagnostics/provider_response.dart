import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';

/// Lo que contesta el proveedor cuando NO contesta vídeo: una página, un JSON,
/// un rechazo, nada. Se captura para poder decir qué pasa («el proveedor no
/// está sirviendo este contenido») en vez de «vídeo dañado», y para que quien
/// lea el diagnóstico vea lo mismo que vio el aparato.
///
/// Nada de lo que aquí se guarda, se enseña o viaja identifica la cuenta ni
/// al proveedor: todo texto pasa antes por [ProviderMask].

/// Tapa en un texto todo lo que identifica la cuenta o al proveedor.
///
/// Sabe qué buscar porque conoce las direcciones del contenido ([urls]): el
/// usuario y la clave de Xtream van en la ruta (`/{usuario}/{clave}/{id}`) o
/// en la consulta (`?username=&password=`, `token=`), y una página de error
/// del proveedor puede repetirlos. Además, sin saber nada: direcciones
/// enteras, servidores, IP, correos y todo lo que parezca `clave=valor`.
///
/// Los servidores quedan como «servidor A», «servidor B»: se ve si dos son el
/// mismo sin saber cuál es.
class ProviderMask {
  ProviderMask([Iterable<String> urls = const []]) {
    for (final url in urls) {
      _learn(url);
    }
  }

  static const hidden = '***';

  /// Palabras de ruta que son del protocolo, no de la cuenta.
  static const _pathWords = {
    'live', 'movie', 'movies', 'series', 'timeshift', 'hls', 'hlsr', 'play',
    'stream', 'streaming', 'vod', 'get.php', 'player_api.php', //
  };

  /// Valores de consulta que no son secretos (los de estas claves).
  static const _plainQueryKeys = {'type', 'output', 'action', 'extension'};

  final _secrets = <String>{};
  final _hosts = <String>[];

  void _learn(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return;
    if (uri.host.isNotEmpty) _alias(uri.host);
    if (uri.userInfo.isNotEmpty) {
      uri.userInfo.split(':').forEach(_secret);
    }
    final segments = [
      for (final s in uri.pathSegments)
        if (s.isNotEmpty) s
    ];
    for (final (i, segment) in segments.indexed) {
      if (_pathWords.contains(segment.toLowerCase())) continue;
      // El último suele ser el número del canal o del título (`123.ts`):
      // taparlo por todo el texto se llevaría cualquier cifra igual.
      if (i == segments.length - 1 &&
          RegExp(r'^\d{1,9}(\.\w{1,5})?$').hasMatch(segment)) {
        continue;
      }
      _secret(segment);
      // `clave.ts`: también sin la extensión.
      final dot = segment.lastIndexOf('.');
      if (i == segments.length - 1 && dot > 0) {
        _secret(segment.substring(0, dot));
      }
    }
    uri.queryParametersAll.forEach((key, values) {
      if (_plainQueryKeys.contains(key.toLowerCase())) return;
      values.forEach(_secret);
    });
  }

  void _secret(String raw) {
    if (raw.isEmpty) return;
    String? decoded;
    try {
      decoded = Uri.decodeComponent(raw);
    } catch (_) {}
    for (final value in {raw, if (decoded != null) decoded}) {
      _secrets
        ..add(value)
        ..add(Uri.encodeComponent(value))
        ..add(Uri.encodeQueryComponent(value))
        ..add(const HtmlEscape().convert(value))
        ..add(base64.encode(utf8.encode(value)));
    }
  }

  String _alias(String host) {
    final h = host.toLowerCase();
    var at = _hosts.indexOf(h);
    if (at < 0) {
      _hosts.add(h);
      at = _hosts.length - 1;
    }
    return 'servidor ${_letter(at)}';
  }

  static String _letter(int n) =>
      n < 26 ? String.fromCharCode(0x41 + n) : 'Z${n - 25}';

  static final _address = RegExp(
    r'''[a-zA-Z][a-zA-Z0-9+.\-]*:(?://|%2[fF]%2[fF])[^\s"'<>\\)\]}]+''',
  );
  static final _encodedAddress = RegExp(
    r'''[a-zA-Z][a-zA-Z0-9+.\-]*%3[aA]%2[fF]%2[fF][^\s"'<>\\)\]}&]+''',
  );
  static final _mail = RegExp(r'[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+');
  static final _ipv4 =
      RegExp(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?![\d.])');
  static final _ipv6 = RegExp(
    r'(?<![\w:.])(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{0,4}(?![\w:])|'
    r'(?<![\w:.])(?:[0-9a-fA-F]{0,4}:){1,6}:[0-9a-fA-F]{1,4}(?![\w:])',
  );
  static final _mac =
      RegExp(r'(?<![\w:])(?:[0-9a-fA-F]{2}[:\-]){5}[0-9a-fA-F]{2}(?![\w:])');

  /// Nombres de servidor sueltos (`panel.ejemplo.tv`, con o sin puerto).
  static final _domain = RegExp(
    r'(?<![\w.\-@/])(?:[a-zA-Z0-9](?:[a-zA-Z0-9\-]*[a-zA-Z0-9])?\.)+'
    r'([a-zA-Z]{2,24})(?::\d{1,5})?(?![\w\-])',
  );

  /// Terminaciones que son de archivo, no de servidor.
  static const _fileEndings = {
    'html', 'htm', 'php', 'js', 'css', 'json', 'xml', 'txt', 'ts', 'm3u',
    'mp4', 'mkv', 'avi', 'png', 'jpg', 'gif', 'ico', 'svg', 'asp', 'aspx',
    'jsp', 'cgi', 'log', 'conf', 'ini', 'md', //
  };

  static final _assignment = RegExp(
    r'''((?:["']?)\b(?:user(?:[_\-]?name)?|usuario|login|account|cuenta|'''
    r'''pass(?:word|wd|phrase)?|contrase(?:ñ|n)a|clave|pwd|pin|mac|sid|'''
    r'''session(?:[_\-]?id)?|secret|auth(?:orization)?|cookie|'''
    r'''(?:[\w\-]*[_\-])?(?:token|key|secret|hash|signature|sig))'''
    r'''(?:["']?)\s*(?:[:=]|%3[dD])\s*)'''
    r'''("(?:[^"\\]|\\.)*"|'[^']*'|(?:(?:bearer|basic)\s+)?[^\s"'<>,;&}\]]+)''',
    caseSensitive: false,
  );

  /// Ristras largas sin sentido: casi siempre una clave o un identificador.
  static final _blob = RegExp(r'(?<![\w\-])[A-Za-z0-9_\-+/=]{28,}(?![\w\-])');

  /// [text] sin nada que identifique la cuenta ni al proveedor.
  String apply(String text) {
    var out = text;
    // Lo aprendido de las direcciones, en todas sus formas, de más largo a más
    // corto (que una clave no deje a medias otra que la contiene).
    final secrets = _secrets.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final secret in secrets) {
      if (secret.length >= 3) {
        out = out.replaceAll(
            RegExp(RegExp.escape(secret), caseSensitive: false), hidden);
      } else {
        // Uno o dos caracteres: solo sueltos, o se lleva medio texto.
        out = out.replaceAll(
            RegExp('(?<![A-Za-z0-9])${RegExp.escape(secret)}(?![A-Za-z0-9])'),
            hidden);
      }
    }
    out = out.replaceAllMapped(_encodedAddress, (_) => '[dirección]');
    out = out.replaceAllMapped(_address, _maskAddress);
    out = out.replaceAll(_mail, '[correo]');
    out = out.replaceAll(_mac, '[mac]');
    out = out.replaceAllMapped(_assignment, (m) => '${m[1]}$hidden');
    // Los servidores conocidos, también sueltos y aunque no parezcan un
    // nombre de dominio (`mipanel`, `localhost`).
    for (final (i, host) in _hosts.indexed.toList()) {
      if (host.length < 3) continue;
      out = out.replaceAll(
          RegExp(
              '(?<![\\w.\\-])${RegExp.escape(host)}(?::\\d{1,5})?(?![\\w\\-])',
              caseSensitive: false),
          'servidor ${_letter(i)}');
    }
    out = out.replaceAllMapped(_ipv4, (m) => _alias(m[0]!.split(':').first));
    out = out.replaceAllMapped(_ipv6, (m) => _alias(m[0]!));
    out = out.replaceAllMapped(_domain, (m) {
      if (_fileEndings.contains(m[1]!.toLowerCase())) return m[0]!;
      return _alias(m[0]!.split(':').first);
    });
    out = out.replaceAll(_blob, hidden);
    return out;
  }

  String _maskAddress(Match m) {
    final uri = Uri.tryParse(m[0]!.replaceAll(RegExp('%2[fF]'), '/'));
    final host = uri?.host ?? '';
    return host.isEmpty ? '[dirección]' : '[dirección en ${_alias(host)}]';
  }

  /// ¿Es [host] el servidor al que se pidió primero?
  bool isFirst(String host) =>
      _hosts.isNotEmpty && _hosts.first == host.toLowerCase();
}

/// Qué clase de cosa ha contestado el proveedor.
enum ResponseKind { video, list, web, json, text, binary, empty }

/// Las primeras líneas de un cuerpo, como texto legible: de una página, el
/// título y lo que se ve; de algo binario, solo su tamaño y su firma. SIN
/// enmascarar: pásalo por [ProviderMask.apply].
abstract final class ResponseText {
  /// Lo más que se lee de un cuerpo.
  static const capture = 2048;

  /// Lo más que se guarda y se enseña de su texto.
  static const keep = 400;

  static ResponseKind kind(String type, List<int> body) {
    if (body.isEmpty) return ResponseKind.empty;
    final t = type.toLowerCase();
    final head = _decode(body.take(256).toList()).trimLeft().toLowerCase();
    if (t.contains('mpegurl') || head.startsWith('#extm3u')) {
      return ResponseKind.list;
    }
    if (_isTs(body) || t.startsWith('video/') || t.startsWith('audio/')) {
      return ResponseKind.video;
    }
    if (_binary(body)) return ResponseKind.binary;
    if (t.contains('html') ||
        head.startsWith('<!doctype') ||
        head.startsWith('<html') ||
        RegExp(r'<(head|body|title|div|p|h1|center)\b').hasMatch(head)) {
      return ResponseKind.web;
    }
    if (t.contains('json') || head.startsWith('{') || head.startsWith('[')) {
      return ResponseKind.json;
    }
    return ResponseKind.text;
  }

  static bool _isTs(List<int> b) =>
      b.length > 376 && b[0] == 0x47 && b[188] == 0x47 && b[376] == 0x47;

  static bool _binary(List<int> b) {
    var odd = 0;
    final n = b.length < 512 ? b.length : 512;
    for (var i = 0; i < n; i++) {
      final c = b[i];
      if (c == 0 || (c < 9) || (c > 13 && c < 32 && c != 27)) odd++;
    }
    return odd * 20 > n; // más de un 5 % de bytes que no son de texto
  }

  static String _decode(List<int> body) {
    var bytes = body;
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      bytes = bytes.sublist(3);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static final _blocks = RegExp(
    r'<(script|style|noscript|svg|head)\b[^>]*>.*?</\1\s*>|<!--.*?-->',
    caseSensitive: false,
    dotAll: true,
  );
  static final _openBlock = RegExp(
    r'<(script|style|noscript|svg)\b[^>]*>.*$',
    caseSensitive: false,
    dotAll: true,
  );
  static final _title =
      RegExp(r'<title\b[^>]*>(.*?)</title\s*>', caseSensitive: false, dotAll: true);
  static final _tag = RegExp(r'<[^>]*>|<[^>]*$');
  static final _entity = RegExp(r'&(#x?[0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});');
  static const _entities = {
    'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ',
    'copy': '©', 'hellip': '…', 'mdash': '—', 'ndash': '–', 'laquo': '«',
    'raquo': '»', //
  };

  static String _plain(String html) => html
      .replaceAll(_tag, ' ')
      .replaceAllMapped(_entity, (m) {
        final e = m[1]!;
        if (e.startsWith('#')) {
          final code = e[1] == 'x' || e[1] == 'X'
              ? int.tryParse(e.substring(2), radix: 16)
              : int.tryParse(e.substring(1));
          return code == null || code < 32 || code > 0x10ffff
              ? ' '
              : String.fromCharCode(code);
        }
        return _entities[e.toLowerCase()] ?? ' ';
      })
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f\u200b-\u200f\ufeff]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// [total]: lo que dice pesar el cuerpo entero, si se sabe.
  static String of(String type, List<int> body, {int? total}) {
    final k = kind(type, body);
    switch (k) {
      case ResponseKind.empty:
        return '';
      case ResponseKind.binary || ResponseKind.video:
        final sign = [
          for (final b in body.take(8)) b.toRadixString(16).padLeft(2, '0')
        ].join(' ');
        return 'binario, ${total ?? body.length} bytes, firma $sign';
      case ResponseKind.web:
        final html = _decode(body);
        final title = _plain(_title.firstMatch(html)?[1] ?? '');
        var text = _plain(
            html.replaceAll(_blocks, ' ').replaceAll(_openBlock, ' '));
        if (title.isNotEmpty && text.startsWith(title)) {
          text = text.substring(title.length).trim();
        }
        return _short([title, text].where((s) => s.isNotEmpty).join(' — '));
      case ResponseKind.list || ResponseKind.json || ResponseKind.text:
        return _short(_plain(_decode(body).replaceAll('<', ' <')));
    }
  }

  static String _short(String text) =>
      text.length <= keep ? text : '${text.substring(0, keep - 1)}…';
}

/// Una respuesta del proveedor que no era vídeo, ya sin nada privado.
@immutable
class ProviderResponse {
  const ProviderResponse({
    required this.status,
    required this.type,
    required this.bytes,
    required this.hops,
    required this.otherServer,
    required this.kind,
    required this.text,
    required this.headers,
    required this.at,
    required this.live,
  });

  /// 0: no contestó (calló o no se llegó).
  final int status;

  /// Tipo de contenido declarado, sin parámetros. Vacío si no lo dijo.
  final String type;

  /// `Content-Length`, o lo leído si no lo dijo.
  final int bytes;

  /// Redirecciones seguidas hasta llegar aquí.
  final int hops;

  /// La respuesta final vino de un servidor distinto del pedido.
  final bool otherServer;
  final ResponseKind kind;

  /// Primeras líneas del cuerpo, enmascaradas. Vacío si el ajuste de guardar
  /// el texto está apagado o no había cuerpo.
  final String text;

  /// Cabeceras que ayudan a entender (enmascaradas): `server`, `retry-after`…
  final Map<String, String> headers;
  final DateTime at;
  final bool live;

  /// No es un rechazo ni un «no existe»: puede pasarse solo.
  bool get temporary => !const {401, 403, 404, 410}.contains(status);

  /// ¿Ha contestado vídeo (o una lista)? Entonces no hay nada que contar.
  bool get isVideo =>
      status >= 200 &&
      status < 300 &&
      (kind == ResponseKind.video || kind == ResponseKind.list);

  /// Para el registro: `respuesta estado= tipo= bytes= saltos= servidor=
  /// texto="…"`.
  Map<String, Object> get line => {
        'estado': status,
        'tipo': type.isEmpty ? '-' : type,
        'clase': kind.name,
        'bytes': bytes,
        'saltos': hops,
        'servidor': otherServer ? 'otro' : 'mismo',
        for (final e in headers.entries) 'c_${e.key}': '"${e.value}"',
        'texto': '"${_oneLine(text, 240)}"',
      };

  static String _oneLine(String s, int max) {
    final one = s.replaceAll(RegExp(r'[\r\n"]+'), ' ');
    return one.length <= max ? one : '${one.substring(0, max - 1)}…';
  }

  Map<String, Object> toJson() => {
        'at': at.toUtc().toIso8601String(),
        'live': live,
        'status': status,
        'type': type,
        'kind': kind.name,
        'bytes': bytes,
        'hops': hops,
        'server': otherServer ? 'otro' : 'mismo',
        'headers': headers,
        'text': text,
      };
}

/// Lo que se ha visto de una respuesta, tal cual llegó (con datos privados):
/// no se guarda ni sale de aquí sin pasar por [ProviderResponses.capture].
class RawResponse {
  const RawResponse({
    required this.status,
    this.type = '',
    this.length,
    this.hops = 0,
    this.otherServer = false,
    this.headers = const {},
    this.body = const [],
    this.hosts = const [],
  });

  final int status;
  final String type;

  /// `Content-Length`, si lo dijo.
  final int? length;
  final int hops;
  final bool otherServer;
  final Map<String, String> headers;
  final List<int> body;

  /// Servidores por los que pasó (solo para enmascararlos en el texto).
  final List<String> hosts;

  /// Cabeceras que se miran. Nunca `set-cookie`, `authorization` ni
  /// `location`.
  static bool wanted(String name) {
    final n = name.toLowerCase();
    if (const {'server', 'retry-after', 'connection', 'via'}.contains(n)) {
      return true;
    }
    if (!n.startsWith('x-')) return false;
    // Las de seguridad del navegador las pone cualquier servidor: no dicen nada.
    if (const {
      'x-frame-options', 'x-xss-protection', 'x-content-type-options',
      'x-ua-compatible', 'x-dns-prefetch-control', 'x-download-options',
      'x-permitted-cross-domain-policies', 'x-robots-tag', //
    }.contains(n)) {
      return false;
    }
    return !RegExp(r'cookie|auth|token|key|session|sid|user|pass|secret|sign')
        .hasMatch(n);
  }

  /// De una respuesta de `dart:io`: lee como mucho [ResponseText.capture]
  /// bytes del cuerpo, con plazo, y no más.
  static Future<RawResponse> read(
    HttpClientResponse response, {
    required String asked,
    Duration within = const Duration(seconds: 3),
    List<int> already = const [],
  }) async {
    final body = BytesBuilder()..add(already);
    try {
      if (body.length < ResponseText.capture) {
        await for (final chunk in response.timeout(within)) {
          body.add(chunk);
          if (body.length >= ResponseText.capture) break;
        }
      }
    } catch (_) {
      // Lo leído hasta aquí vale.
    }
    return of(response, asked: asked, body: body.takeBytes());
  }

  /// Con el cuerpo (o su principio) ya leído.
  static RawResponse of(HttpClientResponse response,
      {required String asked, required List<int> body}) {
    final first = Uri.tryParse(asked)?.host.toLowerCase() ?? '';
    final hosts = <String>[if (first.isNotEmpty) first];
    var last = first;
    for (final r in response.redirects) {
      final h = r.location.host.toLowerCase();
      if (h.isEmpty) continue; // relativa: mismo servidor
      hosts.add(h);
      last = h;
    }
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      if (wanted(name) && headers.length < 8) {
        headers[name.toLowerCase()] = values.join(', ');
      }
    });
    final length = response.contentLength;
    return RawResponse(
      status: response.statusCode,
      type: response.headers.contentType?.mimeType.toLowerCase() ??
          (response.headers.value(HttpHeaders.contentTypeHeader) ?? '')
              .split(';')
              .first
              .trim()
              .toLowerCase(),
      length: length >= 0 ? length : null,
      hops: response.redirects.length,
      otherServer: last != first,
      headers: headers,
      body: body.length > ResponseText.capture
          ? body.sublist(0, ResponseText.capture)
          : body,
      hosts: hosts,
    );
  }

  /// Para cruzar de un aislado a otro.
  Map<String, Object> toMessage() => {
        'estado': status,
        'tipo': type,
        'largo': length ?? -1,
        'saltos': hops,
        'otro': otherServer,
        'cabeceras': headers,
        'cuerpo': Uint8List.fromList(body),
        'servidores': hosts,
      };

  static RawResponse? fromMessage(Map<String, Object> m) {
    final status = m['estado'];
    if (status is! int) return null;
    final headers = m['cabeceras'];
    final body = m['cuerpo'];
    final hosts = m['servidores'];
    final length = m['largo'];
    return RawResponse(
      status: status,
      type: '${m['tipo'] ?? ''}',
      length: length is int && length >= 0 ? length : null,
      hops: m['saltos'] is int ? m['saltos']! as int : 0,
      otherServer: m['otro'] == true,
      headers: headers is Map
          ? {for (final e in headers.entries) '${e.key}': '${e.value}'}
          : const {},
      body: body is List<int> ? body : const [],
      hosts: hosts is List ? [for (final h in hosts) '$h'] : const [],
    );
  }
}

/// Las últimas respuestas que no eran vídeo. En memoria: lo que dura la
/// sesión; al registro y al diagnóstico van ya enmascaradas.
class ProviderResponses extends ChangeNotifier {
  ProviderResponses._();
  static final ProviderResponses instance = ProviderResponses._();

  static const limit = 20;

  /// El ajuste «Guardar el texto de la respuesta del proveedor». Lo pone al
  /// día quien lo lee (el reproductor, al abrir).
  bool saveText = true;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  final _recent = <ProviderResponse>[];
  final _byContent = <String, ProviderResponse>{};

  /// De la más antigua a la más reciente.
  List<ProviderResponse> get recent => List.unmodifiable(_recent);

  /// La última de [url] (la dirección de verdad del contenido), si la hay.
  ProviderResponse? of(String url) => _byContent[url];

  /// Se va a abrir [url] otra vez: lo que contestó antes ya no vale.
  void forget(String url) => _byContent.remove(url);

  @visibleForTesting
  void clear() {
    _recent.clear();
    _byContent.clear();
  }

  /// Enmascara, guarda y apunta. Devuelve null si era vídeo (nada que contar).
  ProviderResponse? capture(RawResponse raw,
      {required String url, required bool live}) {
    final mask = ProviderMask([url, for (final h in raw.hosts) 'http://$h/']);
    final kind = raw.status == 0
        ? ResponseKind.empty
        : ResponseText.kind(raw.type, raw.body);
    final text = saveText
        ? mask.apply(ResponseText.of(raw.type, raw.body, total: raw.length))
        : '';
    final response = ProviderResponse(
      status: raw.status,
      // Un tipo raro podría llevar cualquier cosa: solo `a/b`.
      type: RegExp(r'^[\w.+\-]{1,40}/[\w.+\-]{1,60}$').hasMatch(raw.type)
          ? raw.type
          : '',
      bytes: raw.length ?? raw.body.length,
      hops: raw.hops,
      otherServer: raw.otherServer,
      kind: kind,
      text: text,
      headers: {
        for (final e in raw.headers.entries)
          if (RawResponse.wanted(e.key))
            e.key.toLowerCase(): _cut(mask.apply(e.value), 80),
      },
      at: clock(),
      live: live,
    );
    if (response.isVideo) {
      _byContent.remove(url);
      return null;
    }
    _byContent[url] = response;
    _recent.add(response);
    if (_recent.length > limit) _recent.removeAt(0);
    if (_byContent.length > limit * 2) {
      _byContent.remove(_byContent.keys.first);
    }
    // Directo: al registro del directo. Todo: al general.
    LiveEvents.instance.note('respuesta', response.line);
    DiagnosticLog.instance.warning(
        'respuesta',
        response.line.entries.map((e) => '${e.key}=${e.value}').join(' '));
    notifyListeners();
    return response;
  }

  static String _cut(String s, int max) {
    final one = s.replaceAll(RegExp(r'[\r\n"]+'), ' ').trim();
    return one.length <= max ? one : '${one.substring(0, max - 1)}…';
  }

  /// Para «Enviar diagnóstico».
  List<Map<String, Object>> export() => [for (final r in _recent) r.toJson()];
}

/// La petición de diagnóstico: UNA, corta y cerrada. Pregunta al proveedor qué
/// contesta ahora a [url] y lo deja en [ProviderResponses].
abstract final class ProviderProbe {
  static void Function()? _stop;

  /// Corta la pregunta en marcha, si la hay.
  static void stop() => _stop?.call();

  /// El código que contesta, o null si calla o no se llega. Quien llama
  /// garantiza que no hay otra conexión abierta a ese contenido.
  static Future<int?> ask(
    String url,
    String userAgent,
    Duration within, {
    required bool live,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.isScheme('http') && !uri.isScheme('https')) {
      return null;
    }
    final client = HttpClient()
      ..userAgent = userAgent
      ..autoUncompress = true
      ..connectionTimeout = within
      // Como el reproductor, que no comprueba el certificado.
      ..badCertificateCallback = (_, __, ___) => true;
    final stopped = Completer<RawResponse?>();
    void stop() {
      if (!stopped.isCompleted) stopped.complete(null);
      client.close(force: true);
    }

    _stop = stop;
    final clock = Stopwatch()..start();
    try {
      final raw = await Future.any<RawResponse?>([
        () async {
          final request = await client.getUrl(uri);
          // Aún no ha salido nada hacia el servidor.
          if (stopped.isCompleted) {
            request.abort();
            return null;
          }
          request.headers
            ..set(HttpHeaders.rangeHeader, 'bytes=0-${ResponseText.capture - 1}')
            ..set(HttpHeaders.acceptHeader, '*/*')
            ..set(HttpHeaders.connectionHeader, 'close');
          final response = await request.close();
          var left = within - clock.elapsed;
          if (left < const Duration(milliseconds: 200)) {
            left = const Duration(milliseconds: 200);
          }
          return RawResponse.read(response, asked: url, within: left);
        }(),
        stopped.future,
      ]).timeout(within);
      if (raw == null) return null;
      ProviderResponses.instance.capture(raw, url: url, live: live);
      return raw.status;
    } catch (_) {
      return null;
    } finally {
      stop();
      if (_stop == stop) _stop = null;
    }
  }
}
