import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';

void main() {
  final mask = SensitiveMask(salt: 'sal')
    ..learn(
      url: 'http://panel.miproveedor.example:8080',
      username: 'pepe77',
      password: 'Cl4ve!x',
      name: 'Lista del salón',
    );

  test('una dirección de vídeo no deja ver servidor, usuario ni clave', () {
    final s = mask(
      'Failed to open '
      'http://panel.miproveedor.example:8080/movie/pepe77/Cl4ve!x/123.mkv.',
    );
    expect(s, isNot(contains('miproveedor')));
    expect(s, isNot(contains('pepe77')));
    expect(s, isNot(contains('Cl4ve')));
    expect(s, contains('.mkv'));
    expect(s, matches(RegExp(r'servidor-[0-9a-f]{4}:8080')));
  });

  test('el alias de un servidor es estable, distinto y depende de la sal', () {
    expect(mask.alias('uno.example'), mask.alias('UNO.example'));
    expect(mask.alias('uno.example'), isNot(mask.alias('dos.example')));
    expect(
      SensitiveMask(salt: 'otra').alias('uno.example'),
      isNot(mask.alias('uno.example')),
    );
  });

  test('servidores que aparecen fuera de una URL', () {
    final s = mask(
      "SocketException: Failed host lookup: 'otro.example' "
      '(OS Error: x), address = tercero.example, port = 80',
    );
    expect(s, isNot(contains('otro.example')));
    expect(s, isNot(contains('tercero.example')));
    expect(s, contains('port = 80'));
  });

  test('datos de la lista sueltos, sin distinguir mayúsculas', () {
    final s = mask(
      'cuenta PEPE77 en panel.miproveedor.example '
      '(Lista del salón) con Cl4ve!x',
    );
    expect(s, isNot(contains(RegExp('pepe77', caseSensitive: false))));
    expect(s, isNot(contains('miproveedor')));
    expect(s, isNot(contains('salón')));
    expect(s, isNot(contains('Cl4ve')));
  });

  test('un usuario corriente no destroza las palabras que lo contienen', () {
    final m = SensitiveMask()..learn(username: 'live');
    expect(m('liveStream live'), 'liveStream ***');
  });

  test('claves, correos, direcciones IP y MAC', () {
    final s = mask(
      'password=hola1 "token": "abc.def" Authorization: Bearer '
      'eyJhbGciOiJI ana.perez@correo.example 192.168.1.23 '
      '00:1A:2b:3c:4D:5e',
    );
    for (final secret in [
      'hola1', 'abc.def', 'eyJhbGci', 'ana.perez', '192.168', '1A:2b', //
    ]) {
      expect(s, isNot(contains(secret)), reason: secret);
    }
  });

  test('el nombre de un vídeo descargado tampoco sale', () {
    expect(
      mask('open /data/user/0/app/files/Mi Película (2020).mkv failed'),
      'open /data/user/0/app/files/***.mkv failed',
    );
  });

  test('sin esquema, sin la lista aprendida y tokens de cuentas', () {
    final fresh = SensitiveMask(salt: 's');
    const cases = {
      'http://[2001:db8::1]:80/live/uu/pp/1.ts': ['2001', 'uu', 'pp'],
      'connect to 2001:db8:85a3::8a2e:370:7334 failed': ['85a3', '7334'],
      'fe80::1ff:fe23:4567:890a': ['fe23'],
      '{"refresh_token":"1//0gAbCdEf","access_token":"ya29.abc-def"}': [
        '0gAb', 'abc-def', //
      ],
      'refreshToken=1//0gXYZ accessToken: ya29.zzz': ['0gXYZ', 'zzz'],
      'device_code=abcd1234 user_code: 5055CC52 code=4/0Axxx': [
        'abcd1234', '5055CC52', '0Axxx', //
      ],
      'usuario=pepe clave=secreta': ['pepe', 'secreta'],
      'GET /live/pepe/secreta/1.ts HTTP/1.1': ['pepe', 'secreta'],
      'uri = /get.php?username=pepe&password=secreta': ['pepe', 'secreta'],
      'panel.proveedor.com:8080 no responde': ['proveedor'],
      '{"username": "pe pe", "password": "a b c"}': ['pe pe', 'b c'],
      'x-api-key: 0123456789abcdef': ['012345'],
      'trakt eyJ0eXAiOiJKV1Qi.abc.def token ya29.a0AfH': ['eyJ0', 'a0AfH'],
    };
    cases.forEach((text, secrets) {
      for (final secret in secrets) {
        expect(fresh(text), isNot(contains(secret)), reason: text);
      }
    });
    for (final useful in [
      'main.dart:42:7', 'a las 12:30:45', 'status code: 404', 'foo::bar',
      'mode=h264 1920x1080', //
    ]) {
      expect(fresh(useful), useful);
    }
  });

  test('lo que sirve para diagnosticar se conserva', () {
    const useful =
        'FormatException en package:rensi_iptv/main.dart:42:7 '
        'https://api.github.com';
    expect(mask(useful), useful);
    expect(
      mask('Rensi 2.23.0 hwdec=mediacodec 1920x1080'),
      'Rensi 2.23.0 hwdec=mediacodec 1920x1080',
    );
  });

  test('varias líneas y textos largos', () {
    final s = mask('${'x\n' * 5000}http://a.example/live/u/p/1.ts');
    expect(s, endsWith('/live/***/***/***.ts'));
    expect(s, isNot(contains('a.example')));
  });
}
