import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/secret_scan.dart';

void main() {
  test(
    'el repositorio no lleva claves, redes de casa ni proveedores',
    () async {
      final found = await scanTree(
        '.',
        private: privateListFromEnvironment(),
      );
      expect(
        found,
        isEmpty,
        reason: 'quítalo antes de subir; si ya se subió, cambia la clave',
      );
    },
  );

  group('lo encuentra', () {
    // Partidas: el escáner también lee este archivo.
    for (final (line, rule) in [
      (
        'const k = "AI'
            'za${'x' * 35}";',
        'clave de API de Google',
      ),
      (
        'secret: GOC'
            'SPX-${'a' * 28}',
        'secreto de cliente de Google',
      ),
      (
        '123456789-${'a' * 32}.apps.google'
            'usercontent.com',
        'cliente OAuth de Google',
      ),
      (
        'Bearer ey'
            'J${'a' * 20}.${'b' * 20}.${'c' * 20}',
        'JWT (TMDb v4 u otro)',
      ),
      (
        'gh'
            'p_${'a' * 36}',
        'token de GitHub',
      ),
      (
        '-----BEGIN PRIVATE '
            'KEY-----',
        'clave privada',
      ),
      ('sin contexto ${'0a' * 16}', 'clave hexadecimal (TMDb v3 / Trakt)'),
      ('en mayúsculas ${'0A' * 16}', 'clave hexadecimal (TMDb v3 / Trakt)'),
      ('TMDB_KEY=${'0a' * 16}', 'clave hexadecimal (TMDb v3 / Trakt)'),
      ('trakt client_id ${'0a' * 32}', 'clave hexadecimal (TMDb v3 / Trakt)'),
      (
        'adb connect 192.168'
            '.77.12:5555',
        'dirección de una red privada',
      ),
      (
        'ssh 10.13'
            '.1.7',
        'dirección de una red privada',
      ),
      (
        'ssh 100.99'
            '.1.7',
        'dirección de una red privada',
      ),
      (
        'http://panel-real'
            '.tv/live/ana/secreta/1.ts',
        'cuenta de un proveedor dentro de una dirección',
      ),
      (
        'http://panel-real'
            '.tv/ana/secreta/1.ts',
        'cuenta de un proveedor dentro de una dirección',
      ),
      (
        'http://panel-real'
            '.tv/get.php?username=ana&password=x',
        'cuenta de un proveedor dentro de una dirección',
      ),
      (
        'http://panel-real'
            '.tv:8080/',
        'servidor de un proveedor',
      ),
      (
        'http://203.0.114'
            '.9:8080/',
        'servidor de un proveedor',
      ),
    ]) {
      test(rule, () => expect(rulesIn(line), contains(rule)));
    }

    test('una clave con la palabra en la línea anterior', () {
      expect(rulesIn("'${'0a' * 32}'", previous: 'traktSecret ='), isNotEmpty);
      expect(rulesIn("'${'0a' * 32}'", previous: 'sha256 ='), isEmpty);
    });

    test('la lista privada: dominios sueltos y comentarios', () {
      final file = File('${Directory.systemTemp.createTempSync().path}/l.txt');
      addTearDown(() => file.parent.deleteSync(recursive: true));
      file.writeAsStringSync('# mis paneles\nMi-Panel.tv\n\nabc\n');
      final list = readPrivateList(file.path);
      expect(list, ['mi-panel.tv']);
      expect(rulesIn('// va por mi-panel.tv', private: list), isNotEmpty);
    });

    test('un texto de la lista privada, sin distinguir mayúsculas', () {
      expect(rulesIn('en Mi-Panel.tv', private: ['mi-panel.tv']), [
        'texto de la lista privada',
      ]);
    });
  });

  test('no molesta con lo que no es de nadie', () {
    for (final line in [
      'http://panel.example:8080/live/ana/clave/1.ts',
      'http://10.0.2.2:8799/list.m3u',
      r'http://$host:8080/live/$user/$pass/1.ts',
      'https://github.com/breisnerlopez/rensi-iptv/issues/1',
      'https://api.themoviedb.org/3/movie/1',
      'sha256: ${'0a' * 32}',
      'version 10.4.1.2',
      'udp://@239.0.0.1:1234',
      'http://panel-real'
          '.tv:8080/ // $ignoreMark: ejemplo',
    ]) {
      expect(rulesIn(line), isEmpty, reason: line);
    }
  });

  test('un hallazgo no enseña el secreto', () {
    expect(
      '${const Finding('a.dart', 3, 'clave privada')}',
      'a.dart:3  clave privada',
    );
  });
}
