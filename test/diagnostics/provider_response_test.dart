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
      expect(out, contains('type=m3u_plus'));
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
          '403 Forbidden — nginx/1.18.0. Su cuenta ha caducado el 12/03. '
          'Máximo de conexiones: 1. Ver index.html');
      expect(
          out,
          '403 Forbidden — nginx/1.18.0. Su cuenta ha caducado el 12/03. '
          'Máximo de conexiones: 1. Ver index.html');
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
          hosts: const [_host, 'cdn9.otro-sitio.com'],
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
          hosts: const [_host, 'cdn9.otro-sitio.com'],
          headers: const {'server': 'nginx', 'retry-after': '120'},
          body: utf8.encode('<title>Expired</title>User $_user ($_pass) at '
              'http://cdn9.otro-sitio.com/$_user'),
        ),
        url: url,
        live: true);
    final vacio = DiagnosticReport(const DiagnosticData(), loc);
    expect(vacio.rows(DiagSection.provider).single.value,
        'Ninguna respuesta anómala en esta sesión');
    final r = DiagnosticReport(
        DiagnosticData(responses: ProviderResponses.instance.recent), loc);
    expect(r.title(DiagSection.provider), 'Respuestas del proveedor');
    final fila = r.rows(DiagSection.provider).single;
    expect(fila.label, endsWith('· 200 text/html'));
    expect(fila.value, contains('web'));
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
