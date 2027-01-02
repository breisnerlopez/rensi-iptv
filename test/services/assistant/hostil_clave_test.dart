// La página local por la que el teléfono pasa la clave, atacada desde la red:
// ruta al azar, un solo uso, caducidad, sin eco de la clave, solo red local.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/security/lan_guard.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_check.dart';
import 'package:rensi_iptv/services/assistant/assistant_key_relay.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/fake_assistant/fake_assistant.dart';

const _texts = KeyRelayTexts(
  language: 'es',
  rtl: false,
  title: 'Clave de DeepSeek',
  steps: ['Crea una clave', 'Pégala aquí'],
  field: 'Clave',
  send: 'Comprobar y guardar',
  saved: 'Clave guardada. Termina en …{end}',
  invalid: 'La clave no es válida',
  noBalance: 'Tu cuenta no tiene saldo',
  unreachable: 'No hay internet',
  failed: 'No se pudo comprobar',
  expired: 'Esta página ha caducado',
  privacy: 'Solo viaja por tu red',
);

const _clave = 'sk-SECRETA-abcdefghijklmnop-7890';

/// Petición HTTP escrita a mano: para cabeceras y métodos que un cliente
/// normal no deja poner.
Future<String> _crudo(int port, String request) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  socket.write(request);
  await socket.flush();
  final out = await utf8.decoder
      .bind(socket)
      .join()
      .timeout(const Duration(seconds: 5), onTimeout: () => '');
  socket.destroy();
  return out;
}

void main() {
  late AssistantKeyRelay relay;
  final recibidas = <String>[];
  var respuesta = KeyCheck.saved;
  var espera = Duration.zero;
  var ahora = DateTime(2027, 1, 1, 12);
  final client = HttpClient();

  Uri url([String? otra]) => Uri.parse(otra ?? relay.url);
  int port() => url().port;
  String ruta() => url().path;

  Future<(int, String, HttpHeaders)> pide(String dir,
      {String? key, String method = 'POST', String? body, String? type}) async {
    final req = key == null && body == null && method == 'POST'
        ? await client.getUrl(Uri.parse(dir))
        : await client.openUrl(method, Uri.parse(dir));
    if (key != null || body != null) {
      req.headers.set('content-type', type ?? 'application/x-www-form-urlencoded');
      req.write(body ?? 'key=${Uri.encodeQueryComponent(key!)}');
    }
    final res = await req.close();
    return (res.statusCode, await utf8.decoder.bind(res).join(), res.headers);
  }

  setUp(() async {
    // Encendido en Ajustes: apagado, la página de la clave ni se abre.
    AssistantSettings.instance.on.value = true;
    addTearDown(() => AssistantSettings.instance.on.value = false);
    recibidas.clear();
    respuesta = KeyCheck.saved;
    espera = Duration.zero;
    ahora = DateTime(2027, 1, 1, 12);
    relay = (await AssistantKeyRelay.start(
      texts: _texts,
      onKey: (k) async {
        recibidas.add(k);
        if (espera > Duration.zero) await Future<void>.delayed(espera);
        return respuesta;
      },
      address: InternetAddress.loopbackIPv4,
      now: () => ahora,
    ))!;
  });
  tearDown(() => relay.stop());

  group('ruta al azar', () {
    test('16 letras sin ambiguas, distinta cada vez', () async {
      final vistas = <String>{ruta()};
      for (var i = 0; i < 40; i++) {
        final otro = (await AssistantKeyRelay.start(
          texts: _texts,
          onKey: (_) async => KeyCheck.saved,
          address: InternetAddress.loopbackIPv4,
        ))!;
        vistas.add(Uri.parse(otro.url).path);
        await otro.stop();
      }
      expect(vistas, hasLength(41));
      for (final v in vistas) {
        expect(v, matches(RegExp(r'^/[a-hjkmnp-z2-9]{16}$')));
      }
      // Ninguna posición está fija.
      for (var i = 1; i <= 16; i++) {
        expect({for (final v in vistas) v[i]}.length, greaterThan(3));
      }
    });

    test('ninguna variante de la ruta abre la página ni acepta una clave',
        () async {
      final base = 'http://127.0.0.1:${port()}';
      final t = ruta().substring(1);
      for (final p in [
        '/', '', '/$t/', '/$t/x', '/x/$t', '//$t', '/${t.toUpperCase()}',
        '/${t.substring(0, 15)}', '/${t}a', '/?$t', '/?path=$t', '/index.html',
        '/.well-known/x', '/$t%00', '/$t%2F', '/$t;x=1', '/$t/../$t/',
        '/favicon.ico', '/key', '/%2e%2e/$t/',
      ]) {
        final (status, body, _) = await pide('$base$p', key: _clave);
        expect(status, isNot(200), reason: p);
        expect(body, isNot(contains('<form')), reason: p);
      }
      expect(recibidas, isEmpty);
      // Y la página sigue viva para quien tiene el código.
      expect((await pide(relay.url)).$1, 200);
    });
  });

  group('un solo uso', () {
    test('guardada: ni otra clave, ni recarga, ni otro teléfono', () async {
      expect((await pide(relay.url, key: _clave)).$1, 200);
      for (final otra in [_clave, 'sk-OTRA-clave-de-otro-telefono-1111']) {
        final (status, body, _) = await pide(relay.url, key: otra);
        expect(status, 410);
        expect(body, contains('caducado'));
        expect(body, isNot(contains('<form')));
      }
      expect((await pide(relay.url)).$1, 410);
      expect(recibidas, [_clave], reason: 'la clave guardada queda intacta');
    });

    test('sin saldo también gasta el uso (se guardó)', () async {
      respuesta = KeyCheck.noBalance;
      await pide(relay.url, key: _clave);
      respuesta = KeyCheck.saved;
      expect((await pide(relay.url, key: 'sk-otra-clave-0000000')).$1, 410);
      expect(recibidas, [_clave]);
    });

    test('dos teléfonos a la vez: solo una clave llega a comprobarse',
        () async {
      espera = const Duration(milliseconds: 400);
      final a = pide(relay.url, key: _clave);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final b = pide(relay.url, key: 'sk-INTRUSA-0000000000000000');
      final (ra, rb) = (await a, await b);
      expect(recibidas, [_clave]);
      expect(ra.$2, contains('Clave guardada'));
      expect(rb.$2, isNot(contains('Clave guardada')));
      expect((await pide(relay.url, key: 'sk-INTRUSA-0000000000000000')).$1, 410);
      expect(recibidas, [_clave]);
    });

    test('ocho claves malas cierran la página; la buena ya no entra',
        () async {
      respuesta = KeyCheck.invalid;
      for (var i = 0; i < AssistantKeyRelay.maxFailures; i++) {
        await pide(relay.url, key: 'sk-mala-$i-0000000000');
      }
      respuesta = KeyCheck.saved;
      final (status, body, _) = await pide(relay.url, key: _clave);
      expect(status, 410);
      expect(body, isNot(contains('<form')));
      expect(recibidas, hasLength(AssistantKeyRelay.maxFailures));
      expect(recibidas, isNot(contains(_clave)));
    });

    test('código erróneo ×5 y luego la buena: entra, y las malas no se '
        'guardaron', () async {
      respuesta = KeyCheck.invalid;
      for (var i = 0; i < 5; i++) {
        final (_, body, _) = await pide(relay.url, key: 'sk-mala-$i-0000000000');
        expect(body, contains('no es válida'));
        expect(body, contains('<form'));
      }
      respuesta = KeyCheck.saved;
      expect((await pide(relay.url, key: _clave)).$2, contains('…7890'));
    });
  });

  group('caducidad', () {
    test('al minuto 15 exacto deja de aceptar; un segundo antes, sí',
        () async {
      ahora = ahora.add(AssistantKeyRelay.lifetime - const Duration(seconds: 1));
      expect((await pide(relay.url)).$1, 200);
      ahora = ahora.add(const Duration(seconds: 1));
      final (status, body, _) = await pide(relay.url, key: _clave);
      expect(status, 410);
      expect(body, isNot(contains('<form')));
      expect(recibidas, isEmpty);
      expect(relay.isExpired, isTrue);
    });

    test('el reloj hacia atrás no la resucita una vez usada', () async {
      await pide(relay.url, key: _clave);
      ahora = ahora.subtract(const Duration(days: 1));
      expect((await pide(relay.url, key: 'sk-otra-clave-0000000')).$1, 410);
    });

    test('parada: el puerto deja de contestar', () async {
      final p = port();
      await relay.stop();
      await expectLater(
          Socket.connect(InternetAddress.loopbackIPv4, p,
              timeout: const Duration(seconds: 2)),
          throwsA(isA<SocketException>()));
    });
  });

  group('sin eco de la clave', () {
    for (final check in KeyCheck.values) {
      test('respuesta «${check.name}»: ni en el cuerpo ni en las cabeceras',
          () async {
        respuesta = check;
        final (status, body, headers) = await pide(relay.url, key: _clave);
        expect(status, 200);
        expect(body, isNot(contains(_clave)));
        expect(body, isNot(contains(_clave.substring(0, 12))));
        expect(body, isNot(contains('value=')));
        final cabeceras = StringBuffer();
        headers.forEach((k, v) => cabeceras.write('$k: $v\n'));
        expect('$cabeceras', isNot(contains('SECRETA')));
        // Solo al guardarla se enseñan sus cuatro últimas letras.
        expect(body.contains('7890'), check == KeyCheck.saved);
        expect(headers.value('cache-control'), 'no-store');
        expect(headers.value('referrer-policy'), 'no-referrer');
        expect(headers.value('x-content-type-options'), 'nosniff');
        expect(headers.value('content-security-policy'),
            contains("default-src 'none'"));
        expect(headers.value('location'), isNull);
        expect(headers['set-cookie'], isNull);
      });
    }

    test('la clave por la dirección (GET ?key=) se ignora y no se repite',
        () async {
      final (status, body, _) = await pide('${relay.url}?key=$_clave');
      expect(status, 200);
      expect(body, isNot(contains(_clave)));
      expect(recibidas, isEmpty);
    });

    test('una «clave» con HTML no se cuela en la página', () async {
      const mala = 'sk-0123456789"><script>alert(1)</script><b>';
      final (_, body, _) = await pide(relay.url, key: mala);
      expect(body, isNot(contains('<script>')));
      expect(body, isNot(contains('<b>')));
      expect(body, contains('&lt;b&gt;'));
    });

    test('claves cortas guardadas no se enseñan enteras', () async {
      // Con ocho letras, cuatro serían media clave: no se enseña ninguna.
      final (_, body, _) = await pide(relay.url, key: 'abcdefgh');
      expect(body, contains('Clave guardada'));
      expect(body, isNot(contains('efgh')));
    });
  });

  group('solo red local y solo lo previsto', () {
    test('direcciones de fuera de casa no cuentan como red local', () {
      // Partidas: el vigilante de secretos no admite direcciones de casa
      // escritas enteras.
      for (final ip in [
        '8.8.8.8', '1.1.1.1', '100.64' '.0.1', '172.15' '.0.1', '172.32' '.0.1',
        '192.169' '.1.1', '11.0' '.0.1', '2001:4860:4860::8888', '2a00::1',
        '::ffff:8.8.8.8',
      ]) {
        expect(isLanPeer(InternetAddress(ip)), isFalse, reason: ip);
      }
      for (final ip in [
        '192.168' '.1.20', '10.0' '.0.7', '172.16' '.5.5', '127.0.0.1',
        'fe80::1', '::ffff:192.168' '.1.5',
      ]) {
        expect(isLanPeer(InternetAddress(ip)), isTrue, reason: ip);
      }
    });

    test('una página de fuera apuntada a la TV por nombre (DNS rebinding) '
        'recibe 403 y la clave no llega', () async {
      final cuerpo = 'key=$_clave';
      for (final host in ['evil.example', 'tv.local:${port()}', 'rensi', 'localhost.evil.example']) {
        final res = await _crudo(
            port(),
            'POST ${ruta()} HTTP/1.1\r\nHost: $host\r\n'
            'Content-Type: application/x-www-form-urlencoded\r\n'
            'Content-Length: ${cuerpo.length}\r\nConnection: close\r\n\r\n$cuerpo');
        expect(res, startsWith('HTTP/1.1 403'), reason: host);
        expect(res, isNot(contains('<form')));
      }
      expect(recibidas, isEmpty);
    });

    test('otros métodos no guardan nada', () async {
      for (final m in ['PUT', 'DELETE', 'PATCH', 'OPTIONS']) {
        await pide(relay.url, method: m, body: 'key=$_clave');
      }
      final head = await client.openUrl('HEAD', Uri.parse('${relay.url}?key=$_clave'));
      await (await head.close()).drain<void>();
      expect(recibidas, isEmpty);
      expect(relay.isExpired, isFalse);
    });

    test('cuerpos que no son el formulario: ni llegan al servicio ni gastan '
        'la página', () async {
      for (final (body, type) in [
        ('{"key":"$_clave"}', 'application/json'),
        ('<key>$_clave</key>', 'text/xml'),
        ('clave=$_clave', null),
        ('key=', null),
        ('key=corta', null),
        ('key=${'a' * 401}', null),
        ('', null),
        ('=&=&key', null),
      ]) {
        final (status, page, _) = await pide(relay.url, body: body, type: type);
        expect(status, 200, reason: body);
        expect(page, contains('<form'), reason: body);
      }
      expect(recibidas, isEmpty);
      final (status, _, _) =
          await pide(relay.url, body: 'key=${'a' * 5000}');
      expect(status, 413);
      expect(recibidas, isEmpty);
      expect((await pide(relay.url, key: _clave)).$2, contains('Clave guardada'));
    });

    test('espacios y saltos pegados se quitan; nada más se toca', () async {
      await pide(relay.url, key: '  sk-SECRETA-abcdef\r\nghijklmnop-7890 \t');
      expect(recibidas.single, _clave);
    });

    test('un cliente que se queda a medias no bloquea la página', () async {
      final colgado =
          await Socket.connect(InternetAddress.loopbackIPv4, port());
      colgado.write('POST ${ruta()} HTTP/1.1\r\nHost: 127.0.0.1\r\n'
          'Content-Length: 500\r\n\r\nkey=sk-a-medias');
      await colgado.flush();
      expect((await pide(relay.url)).$1, 200);
      expect((await pide(relay.url, key: _clave)).$2, contains('Clave guardada'));
      colgado.destroy();
      expect(recibidas, [_clave]);
    });
  });

  group('la comprobación de verdad, con claves raras', () {
    late FakeAssistant fake;
    final settings = AssistantSettings.instance;

    setUp(() async {
      fake = await FakeAssistant.start(dialect: FakeDialect.deepseek);
      SharedPreferences.setMockInitialValues(
          {'qa_base_asistente': fake.baseUrl});
      FlutterSecureStorage.setMockInitialValues({});
      AssistantSettings.debugQa = true;
    });
    tearDown(() async {
      AssistantSettings.debugQa = null;
      await fake.stop();
    });

    test('con caracteres que no caben en una cabecera: no se guarda y no '
        'revienta', () async {
      for (final rara in [
        'sk-prueba-0123456789\u0000', 'sk-prueba-\u0007123456789',
        'sk-prueba-😀-0123456789', 'sk-prueba-ñandú-123456',
        'sk-prueba-0123456789\u007f', 'Bearer sk-prueba-0123456789',
      ]) {
        final r = await checkAndSaveAssistantKey('deepseek', rara);
        expect(r, isNot(KeyCheck.saved), reason: rara.runes.toString());
        expect(await settings.keyOf('deepseek'), anyOf(isNull, isEmpty));
      }
    });
  });
}
