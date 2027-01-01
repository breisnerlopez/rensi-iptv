import 'dart:convert';

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';

// Datos inventados: nada de esto es de nadie.
const _user = 'pepito77';
const _pass = 'S3creta!x';
const _host = 'tele.ejemplo-panel.net';

void _limpio(String out) {
  for (final s in [
    _user,
    _pass,
    'S3creta',
    Uri.encodeComponent(_pass),
    _host,
    'ejemplo-panel',
    '203.0.113.7',
    'tok_9f8e7d6c5b4a',
  ]) {
    expect(out.toLowerCase(), isNot(contains(s.toLowerCase())), reason: s);
  }
}

void main() {
  informe();
  revisor();
  revisor2();
  group('enmascarado', () {
    test('Xtream `/{usuario}/{clave}/{id}`: usuario, clave y servidor fuera, '
        'aunque el cuerpo los repita', () {
      final m = ProviderMask(['http://$_host:8080/$_user/$_pass/4521']);
      final out = m.apply('Usuario $_user bloqueado. Clave: $_pass. '
          'Pida ayuda en http://$_host:8080/soporte?u=$_user o en $_host. '
          'Canal 4521 no disponible (error 4521).');
      _limpio(out);
      expect(out, contains('***'));
      expect(out, contains('servidor A'));
      expect(out, contains('Canal 4521'), reason: 'el número del canal, no');
      expect(out, contains('bloqueado'));
    });

    test('con tipo y extensión (`/live/u/c/1.ts`, `/movie/u/c/9.mkv`)', () {
      for (final url in [
        'http://$_host/live/$_user/$_pass/1.ts',
        'https://$_host/movie/$_user/$_pass/9.mkv',
        'http://$_host/series/$_user/$_pass/77.mp4',
      ]) {
        final out =
            ProviderMask([url]).apply('live $_user/$_pass en $url falla');
        _limpio(out);
        expect(out, startsWith('live '), reason: '«live» es del protocolo');
      }
    });

    test('`?username=&password=` y `token=`', () {
      final m = ProviderMask([
        'http://$_host/get.php?username=$_user&password=${Uri.encodeQueryComponent(_pass)}&type=m3u_plus',
        'http://$_host/play/abc?token=tok_9f8e7d6c5b4a',
      ]);
      final out = m.apply(
          'username=$_user password=$_pass token=tok_9f8e7d6c5b4a type=m3u_plus '
          '{"user":"$_user","auth_token":"tok_9f8e7d6c5b4a"}');
      _limpio(out);
    });

    test('la clave codificada en el texto (%XX, +, entidades HTML, base64)',
        () {
      const clave = 'a b&c/ñ<1>';
      final m = ProviderMask(
          ['http://$_host/$_user/${Uri.encodeComponent(clave)}/5']);
      final out = m.apply([
        clave,
        Uri.encodeComponent(clave),
        Uri.encodeQueryComponent(clave),
        const HtmlEscape().convert(clave),
        base64.encode(utf8.encode(clave)),
        Uri.encodeComponent(clave).toLowerCase(),
      ].join(' | '));
      expect(out.replaceAll(RegExp(r'[*| ]'), ''), isEmpty, reason: out);
    });

    test('una dirección entera codificada, o con credenciales delante', () {
      final m = ProviderMask(['http://$_host/$_user/$_pass/5']);
      final out = m.apply(
          'redirect=http%3A%2F%2F$_host%2F$_user%2F$_pass%2F5 '
          'ftp://$_user:$_pass@otro.servidor.org/x '
          '<a href="HTTP://${_host.toUpperCase()}/${_user.toUpperCase()}/x">');
      _limpio(out);
      expect(out, isNot(contains('otro.servidor.org')));
      expect(out, contains('servidor B'));
    });

    test('sin saber nada: direcciones, IP, correos, MAC, clave=valor y '
        'ristras largas', () {
      final out = ProviderMask().apply(
          'Visite https://otra.cosa.tv/pagar?id=99 o 203.0.113.7:8080; '
          'escriba a ventas@otra.cosa.tv. MAC 00:1A:2B:3C:4D:5E. '
          'password: hunter22, "api_key":"zzz999", Authorization: Bearer abc.def '
          'id AbCdEfGhIjKlMnOpQrStUvWxYz0123456789 fin '
          '[2001:db8::1] panel.privado.example');
      for (final s in [
        'otra.cosa.tv', '203.0.113.7', 'ventas@', '00:1A:2B', 'hunter22',
        'zzz999', 'abc.def', 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789',
        '2001:db8', 'panel.privado', 'pagar', //
      ]) {
        expect(out, isNot(contains(s)), reason: s);
      }
      expect(out, contains('[correo]'));
      expect(out, contains('servidor A'));
    });

    test('lo que sí se lee: el mensaje, los códigos y el nombre del programa '
        'servidor', () {
      final out = ProviderMask(['http://$_host/$_user/$_pass/5']).apply(
          '403 Forbidden — nginx/1.18.0. Su cuenta ha caducado el 12/03 a '
          'las 12:30. Máximo de conexiones: 1. Too many connections (2 of 1).');
      expect(
          out,
          '403 Forbidden — nginx/1.18.0. Su cuenta ha caducado el 12/03 a '
          'las 12:30. Máximo de conexiones: 1. Too many connections (2 of 1).');
    });

    test('una clave de uno o dos caracteres solo se tapa suelta', () {
      final out = ProviderMask(['http://$_host/ab/7/5'])
          .apply('abono 7 de ab: 17 canales, clave 7.');
      expect(out, 'abono *** de ***: 17 canales, clave ***.');
    });
  });

  group('texto de la respuesta', () {
    List<int> b(String s) => utf8.encode(s);

    test('de una página: título y texto visible, sin etiquetas, guiones ni '
        'estilos', () {
      final html = b('<!DOCTYPE html><html><head><title>Cuenta&nbsp;caducada'
          '</title><style>body{color:red}</style><script>var k="x";</script>'
          '</head><body><!-- nota --><h1>Cuenta caducada</h1><p>Renueve su '
          'suscripci&oacute;n &amp; vuelva.<br>C&#243;digo&#x3A; 12</p>'
          '<script>alert(1)</script></body></html>');
      expect(ResponseText.kind('text/html', html), ResponseKind.web);
      final t = ResponseText.of('text/html', html);
      expect(t, startsWith('Cuenta caducada — '));
      expect(t, contains('Renueve su suscripci'));
      expect(t, contains('& vuelva. Código: 12'));
      for (final no in ['<', '>', 'color:red', 'var k', 'alert', 'nota']) {
        expect(t, isNot(contains(no)), reason: no);
      }
    });

    test('una página cortada a media etiqueta o a medio guion', () {
      final t = ResponseText.of(
          '', b('<html><body><p>Mantenimiento</p><script>var clave="zz'));
      expect(t, 'Mantenimiento');
      expect(ResponseText.of('', b('<html><body>Hola <a href="http://x')),
          'Hola');
    });

    test('JSON y texto: en una línea; vacío: nada', () {
      expect(ResponseText.kind('application/json', b('{"a":1}')),
          ResponseKind.json);
      expect(ResponseText.of('', b('{\n "error": "max connections"\n}')),
          '{ "error": "max connections" }');
      expect(ResponseText.kind('text/plain', b('no stream')), ResponseKind.text);
      expect(ResponseText.kind('text/html', const []), ResponseKind.empty);
      expect(ResponseText.of('text/html', const []), '');
    });

    test('binario: solo tamaño y firma; una lista y un TS se reconocen', () {
      final bin = [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 1, 2, 3, 0, 0, 5];
      expect(ResponseText.kind('application/octet-stream', bin),
          ResponseKind.binary);
      expect(ResponseText.of('', bin, total: 734003200),
          'binario, 734003200 bytes, firma 00 00 00 18 66 74 79 70');
      expect(ResponseText.kind('text/html', b('#EXTM3U\n#EXTINF:4,\na.ts')),
          ResponseKind.list);
      final ts = List<int>.filled(188 * 3, 0xff)
        ..[0] = 0x47
        ..[188] = 0x47
        ..[376] = 0x47;
      expect(ResponseText.kind('text/html', ts), ResponseKind.video);
    });

    test('nunca más de ${ResponseText.keep} caracteres', () {
      final t = ResponseText.of('text/plain', b('palabra ' * 400));
      expect(t.length, ResponseText.keep);
      expect(t, endsWith('…'));
    });
  });

  group('captura', () {
    setUp(() {
      ProviderResponses.instance.clear();
      ProviderResponses.instance.saveText = true;
    });

    RawResponse pagina() => RawResponse(
          status: 200,
          type: 'text/html',
          length: 512,
          hops: 2,
          otherServer: true,
          urls: const ['http://cdn9.otro-sitio.com/x/$_user'],
          headers: const {
            'server': 'nginx',
            'x-error': 'user $_user expired at cdn9.otro-sitio.com',
            'set-cookie': 'sid=abc',
            'location': 'http://cdn9.otro-sitio.com/x',
            'x-auth-token': 'zzz',
          },
          body: utf8.encode('<html><title>Expired</title><body>User $_user '
              '($_pass) expired. See http://cdn9.otro-sitio.com/$_user</body>'),
        );

    test('lo guardado, la línea del registro y lo exportado no llevan ni '
        'credenciales ni servidores ni cabeceras prohibidas', () {
      const url = 'http://$_host/$_user/$_pass/4521';
      final r = ProviderResponses.instance
          .capture(pagina(), url: url, live: true)!;
      final todo = [
        r.text,
        '${r.line}',
        jsonEncode(ProviderResponses.instance.export()),
      ].join('\n');
      _limpio(todo);
      for (final no in ['cdn9', 'otro-sitio', 'cookie', 'sid=abc', 'zzz',
          'location']) {
        expect(todo.toLowerCase(), isNot(contains(no)), reason: no);
      }
      expect(r.status, 200);
      expect(r.kind, ResponseKind.web);
      expect(r.bytes, 512);
      expect(r.hops, 2);
      expect(r.line['servidor'], 'otro');
      expect(r.text, startsWith('Expired — User *** (***) expired.'));
      expect(r.headers.keys, ['server', 'x-error']);
      expect(r.headers['x-error'], 'user *** expired at servidor B');
      expect(r.temporary, isTrue);
      expect(ProviderResponses.instance.of(url), same(r));
    });

    test('con el ajuste apagado no se guarda el texto; código, tipo y tamaño, '
        'sí', () {
      ProviderResponses.instance.saveText = false;
      final r = ProviderResponses.instance
          .capture(pagina(), url: 'http://$_host/$_user/$_pass/1', live: false)!;
      expect(r.text, '');
      expect(r.line['texto'], '""');
      expect(r.status, 200);
      expect(r.type, 'text/html');
      expect(r.kind, ResponseKind.web);
    });

    test('si era vídeo o una lista no hay nada que contar', () {
      final ts = List<int>.filled(188 * 4, 0xff)
        ..[0] = 0x47
        ..[188] = 0x47
        ..[376] = 0x47;
      const url = 'http://$_host/$_user/$_pass/1';
      ProviderResponses.instance.capture(pagina(), url: url, live: true);
      expect(
          ProviderResponses.instance.capture(
              RawResponse(status: 200, type: 'video/mp2t', body: ts),
              url: url,
              live: true),
          isNull);
      expect(ProviderResponses.instance.of(url), isNull,
          reason: 'lo de antes ya no vale');
      expect(ProviderResponses.instance.recent, hasLength(1));
    });

    test('un tipo de contenido raro no se copia', () {
      final r = ProviderResponses.instance.capture(
          RawResponse(status: 503, type: 'text/html; u=$_user', body: const []),
          url: 'http://$_host/$_user/$_pass/1',
          live: true)!;
      expect(r.type, '');
      expect(r.kind, ResponseKind.empty);
      expect(r.temporary, isTrue);
    });

    test('401, 403, 404 y 410 no son pasajeros', () {
      for (final s in [401, 403, 404, 410]) {
        final r = ProviderResponses.instance.capture(
            RawResponse(status: s), url: 'http://$_host/a/b/$s', live: true)!;
        expect(r.temporary, isFalse, reason: '$s');
      }
    });
  });
}

// --- «Enviar diagnóstico» -------------------------------------------------
void informe() {
  test('sección propia en el diagnóstico y en el informe que sale del '
      'aparato: lo que contestó el proveedor, sin nada privado', () async {
    await initializeDateFormatting('es');
    final loc = await AppLocalizations.delegate.load(const Locale('es'));
    ProviderResponses.instance
      ..clear()
      ..saveText = true;
    const url = 'http://$_host/$_user/$_pass/4521';
    ProviderResponses.instance.capture(
        RawResponse(
          status: 200,
          type: 'text/html',
          length: 300,
          hops: 1,
          otherServer: true,
          urls: const ['http://cdn9.otro-sitio.com/x'],
          headers: const {'server': 'nginx', 'retry-after': '120'},
          body: utf8.encode('<title>Expired</title>User $_user ($_pass) at '
              'http://cdn9.otro-sitio.com/$_user'),
        ),
        url: url,
        live: true);
    // Otra vez lo mismo: una sola entrada, con su cuenta.
    ProviderResponses.instance.capture(
        RawResponse(
          status: 200,
          type: 'text/html',
          length: 300,
          hops: 1,
          otherServer: true,
          urls: const ['http://cdn9.otro-sitio.com/x'],
          body: utf8.encode('<title>Expired</title>User $_user ($_pass) at '
              'http://cdn9.otro-sitio.com/$_user'),
        ),
        url: url,
        live: true);
    expect(ProviderResponses.instance.recent.single.times, 2);
    final vacio = DiagnosticReport(const DiagnosticData(), loc);
    expect(vacio.rows(DiagSection.provider).single.value,
        'Ninguna respuesta anómala en esta sesión');
    final r = DiagnosticReport(
        DiagnosticData(responses: ProviderResponses.instance.recent), loc);
    expect(r.title(DiagSection.provider), 'Respuestas del proveedor');
    final fila = r.rows(DiagSection.provider).single;
    expect(fila.label, endsWith('· 200 text/html'));
    expect(fila.value, contains('web · ×2'));
    expect(fila.value, contains('3xx×1 ≠'));
    expect(fila.value, contains('retry-after: 120'));
    expect(fila.value, contains('«Expired — User *** (***) at '));
    final texto = r.toText(SensitiveMask());
    expect(texto, contains('## Respuestas del proveedor'));
    expect(texto, contains('Expired — User *** (***)'));
    _limpio(texto);
    expect(texto, isNot(contains('otro-sitio')));
  });
}


// --- Casos del revisor ------------------------------------------------------
void revisor() {
  group('revisor', () {
    String tapa(String texto, [List<String> urls = const []]) =>
        ProviderMask(urls).apply(texto);
    void sin(String out, List<String> nada) {
      for (final n in nada) {
        expect(out.toLowerCase(), isNot(contains(n.toLowerCase())),
            reason: '«$n» en «$out»');
      }
    }

    test('IPv6 con `::` en medio, entre corchetes, con puerto o con IPv4', () {
      final out = tapa('Your IP 2a02:9130:85a3::8a2e:370:7334 is blocked. '
          'Also [2001:db8::1]:8080, ::1, fe80::1%eth0 and ::ffff:203.0.113.9.');
      sin(out, ['2a02', '9130', '7334', '2001', 'db8', '8080', 'fe80', 'eth0',
          '203.0', '::']);
      expect(out, startsWith('Your IP servidor A is blocked.'));
    });

    test('un token en la ruta del destino de una redirección', () {
      final m = ProviderMask([
        'http://$_host/$_user/$_pass/4412',
        'http://cdn.otro.example/live/play/TOK9f3aBc12/4412',
      ]);
      final out = m.apply('Not found: /live/play/TOK9f3aBc12/4412 '
          '(TOK9f3aBc12, tok9f3abc12)');
      sin(out, ['TOK9f3aBc12', '/live/play', 'cdn.otro']);
      expect(out, startsWith('Not found: '));
    });

    test('y en sus parámetros, en una captura entera', () {
      ProviderResponses.instance
        ..clear()
        ..saveText = true;
      final r = ProviderResponses.instance.capture(
          RawResponse(
            status: 404,
            type: 'text/plain',
            hops: 2,
            otherServer: true,
            urls: const [
              'http://nodo3.cdn-x.example:2095/go?st=Zx81kQpLm&e=1700000000',
              'http://nodo4.cdn-x.example:2095/hls/Zx81kQpLm/idx',
            ],
            body: utf8.encode('No such stream Zx81kQpLm at nodo4.cdn-x.example '
                '(st=Zx81kQpLm e=1700000000) /hls/Zx81kQpLm/idx'),
          ),
          url: 'http://$_host/$_user/$_pass/5',
          live: true)!;
      sin('${r.text} ${r.line}', ['Zx81kQpLm', 'nodo3', 'nodo4', 'cdn-x',
          '2095', '1700000000', '/hls/']);
    });

    test('servidor desconocido sin esquema o con barras escapadas', () {
      final out = tapa(r'ir a //panel.otro.net:2095/x o a '
          r'http:\/\/cdn77.otracosa.net:25461\/live\/a, luego panel.otro.net');
      sin(out, ['panel.otro', 'otro.net', '2095', 'cdn77', 'otracosa',
          '25461', '/live']);
    });

    test('un puerto suelto', () {
      final out = tapa('connect to port 8080 failed; puerto: 25461; '
          'upstream :8443 down; nodo7:8080; a las 12:30 y 08:05:09');
      sin(out, ['8080', '25461', '8443', 'nodo7']);
      expect(out, contains('a las 12:30 y 08:05:09'), reason: 'una hora, no');
    });

    test('cabeceras: lista blanca corta, y su valor enmascarado', () {
      expect(RawResponse.wanted('Server'), isTrue);
      expect(RawResponse.wanted('Retry-After'), isTrue);
      expect(RawResponse.wanted('X-Error-Message'), isTrue);
      expect(RawResponse.wanted('X-Reason'), isTrue);
      for (final no in [
        'via', 'x-backend', 'x-served-by', 'x-cache', 'x-forwarded-for',
        'x-real-ip', 'set-cookie', 'authorization', 'location', 'x-auth-token',
        'x-session-status', 'x-frame-options', 'x-powered-by', 'x-request-id',
      ]) {
        expect(RawResponse.wanted(no), no == 'x-session-status', reason: no);
      }
      ProviderResponses.instance
        ..clear()
        ..saveText = true;
      final r = ProviderResponses.instance.capture(
          const RawResponse(status: 502, headers: {
            'via': '1.1 nodo7 (squid)',
            'x-backend': 'nodo7:8080',
            'x-error': 'upstream nodo7:8080 (198.51.100.3) failed for $_user',
            'server': 'nginx/1.18.0 (nodo7.interno.lan)',
          }),
          url: 'http://$_host/$_user/$_pass/5',
          live: false)!;
      expect(r.headers.keys, unorderedEquals(['x-error', 'server']));
      sin('${r.headers} ${r.line}', ['nodo7', '8080', '198.51.100.3', _user,
          'interno', 'squid', 'via']);
      expect(r.headers['server'], startsWith('nginx/1.18.0'));
    });

    test('una lista sin su primera línea, un DASH o un Smooth son listas, no '
        'un error', () {
      List<int> b(String s) => utf8.encode(s);
      expect(
          ResponseText.kind(
              'text/plain', b('#EXT-X-VERSION:3\n#EXTINF:4,\nseg1.ts\n')),
          ResponseKind.list);
      expect(ResponseText.kind('text/html', b('\n#EXTINF:-1,Canal\nhttp://x/1')),
          ResponseKind.list);
      expect(
          ResponseText.kind('application/dash+xml',
              b('<?xml version="1.0"?><MPD xmlns="urn:mpeg:dash"><Period>')),
          ResponseKind.list);
      expect(
          ResponseText.kind(
              'text/xml', b('<?xml version="1.0"?>\n<MPD type="dynamic">')),
          ResponseKind.list);
      expect(ResponseText.kind('', b('<SmoothStreamingMedia Major="2">')),
          ResponseKind.list);
      expect(ResponseText.kind('text/xml', b('<?xml version="1.0"?><error/>')),
          ResponseKind.text, reason: 'un XML cualquiera no es una página');
    });

    test('el usuario se llama como un tipo (`live`, `stream`, `play`, `vod`)',
        () {
      for (final u in ['live', 'stream', 'play', 'vod']) {
        final out = tapa('cuenta $u con clave Secreta99x',
            ['http://$_host/$u/Secreta99x/7']);
        sin(out, ['Secreta99x', ' $u ']);
      }
      // En su sitio (tipo/usuario/clave/id) el tipo se respeta.
      expect(tapa('live ok', ['http://$_host/live/$_user/$_pass/7.ts']),
          'live ok');
    });

    test('clave numérica en una dirección acabada en `/`', () {
      final out = tapa('pin 482915 de pepe', ['http://$_host/pepe/482915/']);
      sin(out, ['482915', 'pepe']);
      sin(tapa('a 77', ['http://$_host/pepe/77']), ['77']);
    });

    test('`usuario:clave` junto y en base64', () {
      final b64 = base64.encode(utf8.encode('$_user:$_pass'));
      final out = tapa('Basic $b64 / $_user:$_pass / '
          '${base64.encode(utf8.encode(_pass))}',
          ['http://$_host/$_user/$_pass/7']);
      sin(out, [b64, _user, _pass, base64.encode(utf8.encode(_pass))]);
    });

    test('por defecto: palabra.palabra, rutas e identificadores, fuera; la '
        'prosa, dentro', () {
      final out = tapa('Servicio suspendido por impago. Contacte con su '
          'distribuidor en soporte.mitele-x.app o escriba a ayuda@mitele-x, '
          'ref AB12CD34EF, panel /cliente/area, archivo backup_2024.sql.');
      sin(out, ['mitele', 'AB12CD34EF', '/cliente', 'backup_2024', 'ayuda@']);
      expect(out, startsWith('Servicio suspendido por impago. Contacte con su '
          'distribuidor en servidor A o escriba a [correo], ref ***, panel '
          '[ruta], archivo '));
    });

    test('`forget`: lo que contestó antes no se reutiliza', () {
      ProviderResponses.instance.clear();
      const url = 'http://$_host/$_user/$_pass/5';
      ProviderResponses.instance
          .capture(const RawResponse(status: 503), url: url, live: true);
      expect(ProviderResponses.instance.of(url), isNotNull);
      ProviderResponses.instance.forget(url);
      expect(ProviderResponses.instance.of(url), isNull);
    });

    test('lo mismo repetido (un canal en espera) no llena la lista: una '
        'entrada con su cuenta', () {
      ProviderResponses.instance.clear();
      const url = 'http://$_host/$_user/$_pass/5';
      for (var i = 0; i < 30; i++) {
        ProviderResponses.instance.capture(
            RawResponse(status: 200, type: 'text/html', body: utf8.encode('x')),
            url: url,
            live: true);
      }
      ProviderResponses.instance
          .capture(const RawResponse(status: 503), url: url, live: true);
      final r = ProviderResponses.instance.recent;
      expect(r, hasLength(2));
      expect(r.first.times, 30);
      expect(r.last.times, 1);
    });

    test('apagar el ajuste borra el texto y las cabeceras ya guardados, y no '
        'guarda más', () {
      ProviderResponses.instance
        ..clear()
        ..saveText = true;
      const url = 'http://$_host/$_user/$_pass/5';
      RawResponse r() => RawResponse(
          status: 200,
          type: 'text/html',
          headers: const {'server': 'nginx', 'x-error': 'mal'},
          body: utf8.encode('<p>Mantenimiento</p>'));
      ProviderResponses.instance.capture(r(), url: url, live: true);
      expect(ProviderResponses.instance.of(url)!.text, 'Mantenimiento');
      ProviderResponses.instance.saveText = false;
      expect(ProviderResponses.instance.of(url)!.text, '');
      expect(ProviderResponses.instance.of(url)!.headers, isEmpty);
      expect(ProviderResponses.instance.recent.single.text, '');
      expect(ProviderResponses.instance.recent.single.headers, isEmpty);
      final after = ProviderResponses.instance
          .capture(r(), url: '${url}6', live: true)!;
      expect(after.text, '');
      expect(after.headers, isEmpty);
      expect(after.status, 200);
      expect(after.kind, ResponseKind.web);
      ProviderResponses.instance.saveText = true;
    });
  });
}

// --- Segunda revisión -------------------------------------------------------
void revisor2() {
  group('revisor, segunda vuelta', () {
    const url = 'http://$_host:8080/$_user/$_pass/4412';
    setUp(() => ProviderResponses.instance
      ..clear()
      ..saveText = true);
    ProviderResponse captura(String cuerpo,
            {String tipo = 'text/html',
            Map<String, String> cabeceras = const {},
            String de = url}) =>
        ProviderResponses.instance.capture(
            RawResponse(
                status: 200,
                type: tipo,
                headers: cabeceras,
                body: utf8.encode(cuerpo)),
            url: de,
            live: true)!;
    void sin(Object donde, List<String> nada) {
      for (final n in nada) {
        expect('$donde'.toLowerCase(), isNot(contains(n.toLowerCase())),
            reason: '«$n» en «$donde»');
      }
    }

    test('el puerto entre comillas del JSON de Xtream, y como número suelto',
        () {
      final r = captura(
          '{"user_info":{"auth":0},"server_info":{"url":"$_host",'
          '"port":"8080","https_port":"8443","rtmp_port":"25462",'
          '"server_protocol":"http"}} puerto 8080, el 8080.',
          tipo: 'application/json');
      sin('${r.text} ${r.line}', ['8080', '8443', '25462', _host]);
      expect(r.text, contains('"port":"***"'));
    });

    test('una credencial partida por una etiqueta, una entidad, un guion '
        'blando o un nulo', () {
      final u1 = _user.substring(0, 4), u2 = _user.substring(4);
      final p1 = _pass.substring(0, 3), p2 = _pass.substring(3);
      final r = captura('<html><body>Usuario <b>$u1</b>$u2 y <i>$u1</i><i>$u2'
          '</i>, clave $p1&shy;$p2, $p1\u00ad$p2, $p1\u200b$p2, $p1\u0000$p2, '
          '$p1<!-- x -->$p2. <a href="/x?u=$_user">enlace</a> '
          '<script>var u="$_user"</script><img alt="$_pass"></body></html>');
      sin('${r.text} ${r.line}', [
        _user, _pass, '$u1 $u2', '$p1 $p2', u2, p2, //
      ]);
      expect(r.text, 'Usuario *** y *** , clave ***, ***, ***, ***, ***. enlace');
    });

    test('el tipo de contenido no lleva nada de la cuenta', () {
      expect(captura('x', tipo: 'text/$_user').type, '');
      expect(captura('y', tipo: 'application/vnd.api.problem+json').type,
          'application/vnd.api.problem+json');
    });

    test('«порт 2095», IP en decimal, `@cuenta` y credencial corta con otra '
        'caja', () {
      final r = captura(
          'Сервер недоступен, порт 2095. Puerto: 25461. IP 3405803785 / '
          '0313001021. Telegram @proveedortv. Clave AB de ab y Ab.',
          tipo: 'text/plain',
          de: 'http://$_host/ab/Zx9/4412');
      sin(r.text, ['2095', '25461', '3405803785', '0313001021', 'proveedortv']);
      expect(r.text, contains('порт ***'));
      expect(r.text, contains('[cuenta]'));
      expect(r.text, endsWith('Clave *** de *** y ***.'));
    });

    test('de `server` solo el programa conocido y su versión', () {
      String? s(String v) => captura('x$v', cabeceras: {'server': v})
          .headers['server'];
      expect(s('nginx/1.18.0 (nodo-7)'), 'nginx/1.18.0');
      expect(s('Apache'), 'Apache');
      expect(s('nodo-7'), 'otro');
      expect(s('edge-mad-03.cdn'), 'otro');
      expect(s('nginx-nodo7/1.2'), 'otro');
    });
  });
}
