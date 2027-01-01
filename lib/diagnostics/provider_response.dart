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
/// Dos capas. La primera sabe qué buscar porque conoce las direcciones del
/// contenido y de cada salto ([urls]): el usuario y la clave de Xtream van en
/// la ruta (`/{usuario}/{clave}/{id}`) o en la consulta (`?username=&password=`,
/// `token=`), y una página de error del proveedor puede repetirlos, tal cual o
/// codificados. La segunda no sabe nada y tapa POR DEFECTO todo lo que parezca
/// una dirección o un identificador: cualquier `palabra.palabra`, IP en
/// cualquier forma, `:puerto`, rutas de más de un tramo, ristras con cifras,
/// correos, `clave=valor`. Lo que queda es prosa. Mejor tapar de más.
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

  /// Tipos de Xtream. Solo se respetan en su sitio: delante de usuario, clave
  /// e id (cuatro tramos o más). En cualquier otro, ese tramo puede ser el
  /// usuario.
  static const _typeWords = {
    'live', 'movie', 'movies', 'series', 'timeshift', 'hls', 'hlsr', 'play',
    'stream', 'streaming', 'vod', //
  };

  /// Nombres de archivo del protocolo.
  static const _fileWords = {'get.php', 'player_api.php', 'xmltv.php'};

  /// Valores de consulta que no son secretos (los de estas claves).
  static const _plainQueryKeys = {'type', 'output', 'action', 'extension'};

  final _secrets = <String>{};
  final _hosts = <String>[];

  void _learn(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return;
    if (uri.host.isNotEmpty) _alias(uri.host);
    if (uri.hasPort) _secret(':${uri.port}', forms: false);
    final pairs = <String>[];
    if (uri.userInfo.isNotEmpty) {
      final parts = uri.userInfo.split(':');
      parts.forEach(_secret);
      pairs.addAll(parts);
    }
    final segments = [
      for (final s in uri.pathSegments)
        if (s.isNotEmpty) s
    ];
    final closed = uri.path.endsWith('/');
    for (final (i, segment) in segments.indexed) {
      final low = segment.toLowerCase();
      if (_fileWords.contains(low)) continue;
      if (i == 0 && segments.length >= 4 && _typeWords.contains(low)) continue;
      // El último suele ser el número del canal o del título (`123.ts`):
      // taparlo por todo el texto se llevaría cualquier cifra igual. Solo si
      // de verdad está en el sitio del id: tras usuario y clave, y sin `/`
      // detrás.
      if (i == segments.length - 1 &&
          !closed &&
          segments.length >= 3 &&
          RegExp(r'^\d{1,9}(\.\w{1,5})?$').hasMatch(segment)) {
        continue;
      }
      _secret(segment);
      pairs.add(segment);
      // `clave.ts`: también sin la extensión.
      final dot = segment.lastIndexOf('.');
      if (i == segments.length - 1 && dot > 0) {
        _secret(segment.substring(0, dot));
      }
    }
    uri.queryParametersAll.forEach((key, values) {
      if (_plainQueryKeys.contains(key.toLowerCase())) return;
      for (final v in values) {
        _secret(v);
        pairs.add(v);
      }
    });
    // `usuario:clave` junto y en base64 (la cabecera de siempre).
    for (var i = 0; i + 1 < pairs.length; i++) {
      final both = '${pairs[i]}:${pairs[i + 1]}';
      _secrets
        ..add(both)
        ..add(base64.encode(utf8.encode(both)));
    }
  }

  void _secret(String raw, {bool forms = true}) {
    if (raw.isEmpty) return;
    if (!forms) {
      _secrets.add(raw);
      return;
    }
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
    var h = host.toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
    var at = _hosts.indexOf(h);
    if (at < 0) {
      _hosts.add(h);
      at = _hosts.length - 1;
    }
    return 'servidor ${_letter(at)}';
  }

  static String _letter(int n) =>
      n < 26 ? String.fromCharCode(0x41 + n) : 'Z${n - 25}';

  /// Donde acaba una dirección dentro de un texto.
  static const _stop = r'''\s"'<>\\)\]}''';

  /// Con esquema (`http://…`, también con `%2F%2F`).
  static final _address =
      RegExp('[a-zA-Z][a-zA-Z0-9+.\\-]*:(?://|%2[fF]%2[fF])[^$_stop]+');
  static final _encodedAddress =
      RegExp('[a-zA-Z][a-zA-Z0-9+.\\-]*%3[aA]%2[fF]%2[fF][^$_stop&]+');

  /// Sin esquema: `//servidor:puerto/ruta`.
  static final _bareAddress = RegExp('(?<![:\\w/])//[^$_stop/]+[^$_stop]*');
  static final _mail = RegExp(r'[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)*');
  static final _mac =
      RegExp(r'(?<![\w:])(?:[0-9a-fA-F]{2}[:\-]){5}[0-9a-fA-F]{2}(?![\w:])');

  /// IPv6 en cualquier forma (con `::` donde sea, entre corchetes, con puerto,
  /// con una IPv4 al final).
  static final _ipv6 = RegExp(
    r'(?<![\w:.])\[?(?:[0-9a-fA-F]{0,4}:){2,7}'
    r'(?:(?:\d{1,3}\.){3}\d{1,3}|[0-9a-fA-F]{0,4})(?:%\w+)?\]?(?::\d{1,5})?'
    r'(?![\w:])',
  );
  static final _clock = RegExp(r'^\d{1,2}:\d{2}:\d{2}$');
  static final _ipv4 =
      RegExp(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5})?(?![\d.])');

  /// Un nombre con su puerto (`nodo7:8080`).
  static final _named = RegExp(
    r'(?<![\w.\-@/])((?:[A-Za-z0-9\-]+\.)*[A-Za-z0-9\-]*[A-Za-z][A-Za-z0-9\-]*)'
    r':\d{1,5}(?![\w])',
  );

  /// Cualquier `palabra.palabra(.palabra)` con alguna letra: un servidor, un
  /// archivo, lo que sea.
  static final _dotted = RegExp(
    r'(?<![\w.\-@/])[A-Za-z0-9\-_]+(?:\.[A-Za-z0-9\-_]+)+(?![\w\-])',
  );
  static final _anyLetter = RegExp('[A-Za-z]');

  /// Un puerto suelto: `:8080` (no una hora, `12:30`) o «port 8080».
  static final _port = RegExp(r'(?<![\d\w]):\d{2,5}(?!\d)|(?<=\]):\d{1,5}');
  /// Cualquier clave que lleve «port» (o «puerto», «порт») y su número, con
  /// comillas, dos puntos o lo que haya en medio.
  static final _portWord = RegExp(
    r'''((?:port|puerto|porta|порт)[\p{L}_]*)(["'\s:=#]{0,8})\d{1,5}(?!\d)''',
    caseSensitive: false,
    unicode: true,
  );

  /// Un número de ocho cifras o más: una IP en decimal, un identificador.
  static final _longNumber = RegExp(r'(?<![\w.])\d{8,}(?!\w)');

  /// `@nombre`: una cuenta o un canal de mensajería.
  static final _handle = RegExp(r'(?<![\w.])@[\w.\-]{2,}');

  /// Rutas de más de un tramo (`/live/play/…`, `a/b/c`). Una fecha (`12/03/24`)
  /// no.
  static final _path =
      RegExp('(?<![\\w/.])[^$_stop/,;]*(?:/[^$_stop/,;]+){2,}/?');
  static final _date = RegExp(r'^[\d/]+$');

  /// Una ruta desde la raíz, aunque tenga un solo tramo (`/soporte`).
  static final _rooted =
      RegExp('(?<![\\w/.<])/[A-Za-z0-9_\\-.~%]+(?:/[^$_stop,;]*)?');

  static final _assignment = RegExp(
    r"""((?:["']?)\b(?:user(?:[_\-]?name)?|usuario|login|account|cuenta|"""
    r"""pass(?:word|wd|phrase)?|contrase(?:ñ|n)a|clave|pwd|pin|mac|sid|"""
    r"""session(?:[_\-]?id)?|secret|auth(?:orization)?|cookie|"""
    r"""(?:[\w\-]*[_\-])?(?:token|key|secret|hash|signature|sig))"""
    r"""(?:["']?)\s*(?:[:=]|%3[dD])\s*)"""
    r"""("(?:[^"\\]|\\.)*"|'[^']*'|(?:(?:bearer|basic)\s+)?[^\s"'<>,;&}\]]+)""",
    caseSensitive: false,
  );

  /// Ristras de letras y cifras: casi siempre una clave o un identificador.
  static final _id = RegExp(
    r'(?<![\w\-])(?=[A-Za-z0-9_\-+=]*\d)(?=[A-Za-z0-9_\-+=]*[A-Za-z])'
    r'[A-Za-z0-9_\-+=]{8,}(?![\w\-])',
  );
  static final _blob = RegExp(r'(?<![\w\-])[A-Za-z0-9_\-+/=]{24,}(?![\w\-])');

  /// Lo que puede partir una palabra sin que se note al leerla: espacios (en
  /// los que acaba una etiqueta al quitarla), guiones blandos, caracteres de
  /// ancho cero, nulos.
  static const _gap = r'[\s\u00ad\u200b-\u200f\u2060\ufeff\u0000]*';

  /// Solo lo aprendido de las direcciones (usuario, clave, token…), en todas
  /// sus formas y aunque venga partido. Sirve sobre el texto en bruto, antes
  /// de quitarle las etiquetas, y otra vez después.
  String known(String text) {
    var out = text;
    // De más largo a más corto (que una clave no deje a medias otra que la
    // contiene).
    final secrets = _secrets.where((s) => !s.startsWith(':')).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final secret in secrets) {
      if (secret.length >= 3) {
        final pattern = secret.length <= 48
            ? secret.split('').map(RegExp.escape).join(_gap)
            : RegExp.escape(secret);
        out = out.replaceAll(
            RegExp(pattern, caseSensitive: false, unicode: true), hidden);
      } else {
        // Uno o dos caracteres: solo sueltos, o se lleva medio texto.
        out = out.replaceAll(
            RegExp('(?<![A-Za-z0-9])${RegExp.escape(secret)}(?![A-Za-z0-9])',
                caseSensitive: false),
            hidden);
      }
    }
    return out;
  }

  /// [text] sin nada que identifique la cuenta ni al proveedor.
  String apply(String text) {
    // `http:\/\/…` (JSON) es lo mismo que `http://…`.
    // 1. Lo aprendido de las direcciones.
    var out = known(text.replaceAll(r'\/', '/'));
    final secrets = _secrets.toList();
    // 2. Sin saber nada: fuera todo lo que parezca dirección o identificador.
    out = out.replaceAllMapped(_encodedAddress, (_) => '[dirección]');
    out = out.replaceAllMapped(_address, _maskAddress);
    out = out.replaceAllMapped(_bareAddress, (m) => _maskAddress(m, 'x:'));
    for (final port in secrets.where((s) => s.startsWith(':'))) {
      out = out.replaceAll(
          RegExp('${RegExp.escape(port)}(?!\\d)'), ':$hidden');
      // Y el número suelto, lo presenten como lo presenten (`"port":"8080"`).
      out = out.replaceAll(
          RegExp('(?<![\\d.])${port.substring(1)}(?![\\d])'), hidden);
    }
    out = out.replaceAll(_mail, '[correo]');
    out = out.replaceAll(_mac, '[mac]');
    out = out.replaceAllMapped(_assignment, (m) => '${m[1]}$hidden');
    out = out.replaceAllMapped(_ipv6, (m) {
      final t = m[0]!;
      if (_clock.hasMatch(t)) return t;
      final end = t.lastIndexOf(']');
      return _alias(end > 0 ? t.substring(0, end + 1) : t);
    });
    out = out.replaceAllMapped(_ipv4, (m) => _alias(m[0]!.split(':').first));
    for (final (i, host) in _hosts.indexed.toList()) {
      if (host.length < 3) continue;
      out = out.replaceAll(
          RegExp(
              '(?<![\\w.\\-])${RegExp.escape(host)}(?::\\d{1,5})?(?![\\w\\-])',
              caseSensitive: false),
          'servidor ${_letter(i)}');
    }
    out = out.replaceAllMapped(_named, (m) {
      final name = m[1]!;
      // `panel.tv:8080` es un servidor; `nodo7:8080` o `code:404`, a saber:
      // fuera las dos mitades.
      return name.contains('.') ? _alias(name) : '$hidden:$hidden';
    });
    out = out.replaceAllMapped(_dotted, (m) {
      final t = m[0]!;
      // `1.18.0`, `12.5`: una versión o un número, no un nombre.
      return _anyLetter.hasMatch(t) ? _alias(t) : t;
    });
    out = out.replaceAllMapped(_portWord, (m) => '${m[1]}${m[2]}$hidden');
    out = out.replaceAll(_port, ':$hidden');
    out = out.replaceAllMapped(_path, (m) {
      final t = m[0]!;
      return _date.hasMatch(t) ? t : '[ruta]';
    });
    out = out.replaceAllMapped(_rooted, (m) => '[ruta]');
    out = out.replaceAll(_handle, '[cuenta]');
    out = out.replaceAll(_longNumber, hidden);
    out = out.replaceAll(_id, hidden);
    out = out.replaceAll(_blob, hidden);
    return out;
  }

  String _maskAddress(Match m, [String scheme = '']) {
    final uri =
        Uri.tryParse('$scheme${m[0]!.replaceAll(RegExp('%2[fF]'), '/')}');
    final host = uri?.host ?? '';
    return host.isEmpty ? '[dirección]' : '[dirección en ${_alias(host)}]';
  }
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
    // Una lista de reproducción, lleve o no su primera línea: HLS, DASH,
    // Smooth. No es un error: la abre el reproductor.
    if (t.contains('mpegurl') ||
        t.contains('dash+xml') ||
        t.contains('vnd.ms-sstr') ||
        head.startsWith('#extm3u') ||
        RegExp(r'(^|\n)\s*#ext(inf|-x-)').hasMatch(head) ||
        head.contains('<mpd') ||
        head.contains('<smoothstreamingmedia')) {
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
    this.times = 1,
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

  /// Veces seguidas que ha contestado lo mismo ([at] es la última).
  final int times;

  bool sameAs(ProviderResponse o) =>
      status == o.status &&
      type == o.type &&
      kind == o.kind &&
      bytes == o.bytes &&
      hops == o.hops &&
      otherServer == o.otherServer &&
      text == o.text &&
      live == o.live;

  ProviderResponse _with({DateTime? at, int? times, bool bare = false}) =>
      ProviderResponse(
        status: status,
        type: type,
        bytes: bytes,
        hops: hops,
        otherServer: otherServer,
        kind: kind,
        text: bare ? '' : text,
        headers: bare ? const {} : headers,
        at: at ?? this.at,
        live: live,
        times: times ?? this.times,
      );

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
        'times': times,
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
    this.urls = const [],
  });

  final int status;
  final String type;

  /// `Content-Length`, si lo dijo.
  final int? length;
  final int hops;
  final bool otherServer;
  final Map<String, String> headers;
  final List<int> body;

  /// Direcciones de cada salto, enteras: solo para que el enmascarado
  /// aprenda de ellas (servidor, ruta, parámetros). Nunca se guardan.
  final List<String> urls;

  /// Cabeceras que se miran: lista blanca corta. Nunca `set-cookie`,
  /// `authorization`, `location` ni las que nombran nodos (`via`, `x-backend`…).
  static bool wanted(String name) {
    final n = name.toLowerCase();
    if (const {'server', 'retry-after', 'connection'}.contains(n)) return true;
    // Las `x-…` que son un mensaje para quien lee.
    return RegExp(r'^x-(?:[a-z]+-)*(?:error|reason|message|msg|status|detail|'
            r'cause|info)(?:-[a-z]+)*$')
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
    // Plazo TOTAL, no por tramo: un servidor que gotea no lo alarga.
    final done = Completer<void>();
    StreamSubscription<List<int>>? listening;
    final timer = Timer(within, () {
      if (!done.isCompleted) done.complete();
    });
    if (body.length < ResponseText.capture) {
      listening = response.listen(
        (chunk) {
          body.add(chunk);
          if (body.length >= ResponseText.capture && !done.isCompleted) {
            done.complete();
          }
        },
        onError: (Object _) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      await done.future;
    }
    timer.cancel();
    unawaited(listening?.cancel().catchError((_) {}));
    return of(response, asked: asked, body: body.takeBytes());
  }

  /// Con el cuerpo (o su principio) ya leído.
  static RawResponse of(HttpClientResponse response,
      {required String asked, required List<int> body}) {
    var at = Uri.tryParse(asked) ?? Uri();
    final first = at.host.toLowerCase();
    final urls = <String>[];
    for (final r in response.redirects) {
      try {
        at = at.resolveUri(r.location); // puede ser relativa
      } catch (_) {
        at = r.location;
      }
      urls.add('$at');
    }
    final last = at.host.toLowerCase();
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
      urls: urls,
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
        'saltos_url': urls,
      };

  static RawResponse? fromMessage(Map<String, Object> m) {
    final status = m['estado'];
    if (status is! int) return null;
    final headers = m['cabeceras'];
    final body = m['cuerpo'];
    final urls = m['saltos_url'];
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
      urls: urls is List ? [for (final u in urls) '$u'] : const [],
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
  bool get saveText => _saveText;
  bool _saveText = true;
  set saveText(bool save) {
    _saveText = save;
    if (save) return;
    // Apagado: tampoco se conserva el texto (ni las cabeceras) ya guardado.
    for (var i = 0; i < _recent.length; i++) {
      _recent[i] = _recent[i]._with(bare: true);
    }
    _byContent.updateAll((_, r) => r._with(bare: true));
  }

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
    final mask = ProviderMask([url, ...raw.urls]);
    final kind = raw.status == 0
        ? ResponseKind.empty
        : ResponseText.kind(raw.type, raw.body);
    final String text;
    if (!saveText) {
      text = '';
    } else if (kind == ResponseKind.binary || kind == ResponseKind.video) {
      // Tamaño y firma: lo escribimos nosotros, no hay nada que tapar.
      text = ResponseText.of(raw.type, raw.body, total: raw.length);
    } else {
      // Se tapa lo conocido ANTES de quitar las etiquetas (una credencial
      // puede ir dentro de un atributo o de un guion) y todo, otra vez,
      // después (puede ir partida por una etiqueta: `<b>ju</b>an`).
      final before = utf8.encode(
          mask.known(utf8.decode(raw.body, allowMalformed: true)));
      text = mask.apply(ResponseText.of(raw.type, before, total: raw.length));
    }
    final response = ProviderResponse(
      status: raw.status,
      // Un tipo raro podría llevar cualquier cosa: solo `a/b`.
      type: RegExp(r'^[\w.+\-]{1,40}/[\w.+\-]{1,60}$').hasMatch(raw.type) &&
              mask.known(raw.type) == raw.type
          ? raw.type
          : '',
      bytes: raw.length ?? raw.body.length,
      hops: raw.hops,
      otherServer: raw.otherServer,
      kind: kind,
      text: text,
      headers: {
        if (saveText)
          for (final e in raw.headers.entries)
            if (RawResponse.wanted(e.key))
              e.key.toLowerCase(): e.key.toLowerCase() == 'server'
                  ? _product(e.value)
                  : _cut(mask.apply(e.value), 80),
      },
      at: clock(),
      live: live,
    );
    if (response.isVideo) {
      _byContent.remove(url);
      return null;
    }
    // Lo mismo otra vez (un canal en espera pregunta cada poco): una sola
    // entrada, con su cuenta.
    final last = _recent.lastOrNull;
    if (last != null && last.sameAs(response)) {
      final again = last._with(at: response.at, times: last.times + 1);
      _recent[_recent.length - 1] = again;
      _byContent[url] = again;
      // Una línea por cada intento llenaría el registro: la primera, y luego
      // a la 2.ª, 4.ª, 8.ª… con su cuenta.
      if (again.times & (again.times - 1) == 0) {
        LiveEvents.instance
            .note('respuesta', {...again.line, 'veces': again.times});
      }
      notifyListeners();
      return again;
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

  /// Programas servidores conocidos: de `server` solo se guarda esto y su
  /// versión. Lo demás puede ser el nombre de un nodo.
  static const _products = {
    'nginx', 'apache', 'openresty', 'cloudflare', 'litespeed', 'caddy',
    'lighttpd', 'microsoft-iis', 'gunicorn', 'envoy', 'varnish', 'tengine',
    'akamaighost', 'gws', 'cowboy', 'kestrel', 'jetty', 'cloudfront',
    'amazons3', 'uvicorn', 'werkzeug', 'nimble', 'flussonic', 'wowza', //
  };

  static String _product(String server) {
    final m = RegExp(r'^\s*([A-Za-z][A-Za-z\-]{1,20})(/[\d.]{1,12})?')
        .firstMatch(server);
    if (m == null || !_products.contains(m[1]!.toLowerCase())) return 'otro';
    return '${m[1]}${m[2] ?? ''}';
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
