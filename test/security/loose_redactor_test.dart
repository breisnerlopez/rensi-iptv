import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/security/loose_redactor.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

const user = 'usuario-trampa', pass = 'clave-trampa';

void main() {
  group('sin URL completa alrededor', () {
    for (final text in [
      'HttpException: cortada, uri = /live/$user/$pass/1.ts',
      'GET /$user-x/live/$user/$pass/1.ts'.replaceFirst('/$user-x', ''),
      'abriendo //panel.invalid/$user/$pass/1.ts',
      'abriendo panel.example.invalid:8080/$user/$pass/1.ts',
      'intent url=http%3A%2F%2Fpanel.invalid%2Flive%2F$user%2F$pass%2F1.ts',
      '{username: $user, password: $pass, status: Active}',
      '{"username":"$user","password":"$pass"}',
      'player_api.php?username=$user&password=$pass&action=x',
      'conectando a $user:$pass@panel.invalid',
      'Authorization: Basic $user$pass',
      'headers: {authorization: Bearer $user$pass}',
      'refresh_token = "$user" client_secret=$pass',
    ]) {
      test(text.replaceAll(user, 'U').replaceAll(pass, 'P'), () {
        final out = scrubCredentials(text);
        expect(out, isNot(contains(user)));
        expect(out, isNot(contains(pass)));
        expect(out, contains('***'));
      });
    }
  });

  test('claves reconocibles por su forma', () {
    // Partidas: el escáner de secretos también lee este archivo.
    for (final key in [
      'AI'
          'za'
          '${'x' * 35}',
      'GOC'
          'SPX-'
          '${'x' * 24}',
      'ya'
          '29.'
          '${'x' * 20}',
      'ey'
          'J${'x' * 20}.${'y' * 20}.${'z' * 20}',
      'gh'
          'p_${'x' * 36}',
    ]) {
      expect(redactLooseSecrets('falló con $key.'), isNot(contains('xxxx')));
    }
  });

  test('lo que sirve para diagnosticar se queda', () {
    for (final text in [
      'SocketException: Connection refused (OS Error: errno = 111), port = 80',
      'type \'Null\' is not a subtype of type \'String\'',
      '#0 main (package:rensi_iptv/screens/live_stream/live.dart:42:7)',
      'FormatException: Unexpected character (at character 1)',
      'HTTP 404 en player_api.php',
      'Password: required',
      '/data/user/0/app/files/movie/portada.jpg',
      'a las 12:30 quedaban 3/10 capítulos',
      '{username: null, status: Active}',
      'RENSI_DEC crear n=1 vivos=2',
    ]) {
      expect(redactLooseSecrets(text), text);
    }
  });

  test('es idempotente', () {
    final once = scrubCredentials(
      'http://panel.invalid:80/live/$user/$pass/1.ts {password: $pass}',
    );
    expect(scrubCredentials(once), once);
  });

  test('no se atasca con textos patológicos', () {
    final watch = Stopwatch()..start();
    for (final blob in [
      'a' * 8192,
      'a.' * 4096,
      'a:' * 4096,
      '/live/' * 1365,
      '"password":"' * 680,
      '%3A%2F%2F' * 900,
      '{user ' * 1300,
    ]) {
      redactLooseSecrets(blob);
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });
}
