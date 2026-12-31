import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/security/lan_guard.dart';

void main() {
  test('quién es de casa', () {
    bool lan(String ip) => isLanPeer(InternetAddress(ip));
    for (final ip in [
      '127.0.0.1', '10.0.0.2', '172.20.1.9', '192.168.1.9', '169.254.3.3',
      '::1', 'fe80::1', 'fd00::1', '::ffff:192.168.1.9', //
    ]) {
      expect(lan(ip), isTrue, reason: ip);
    }
    for (final ip in [
      '203.0.113.7', '172.15.0.1', '172.32.0.1', '192.169.0.1', '11.0.0.1',
      '2001:db8::1', '::ffff:203.0.113.7', '::', //
    ]) {
      expect(lan(ip), isFalse, reason: ip);
    }
  });

  test('la cabecera Host: direcciones sí, nombres de fuera no', () {
    for (final ok in [null, '', 'localhost', '192.168.1.9', '[::1]', '::1']) {
      expect(isLocalHostHeader(ok), isTrue, reason: '$ok');
    }
    for (final bad in ['atacante.example', '192.168.1.9.atacante.example']) {
      expect(isLocalHostHeader(bad), isFalse, reason: bad);
    }
  });

  test(
    'una web que se hace pasar por la TV recibe 403 y nadie se entera',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var seen = 0;
      server.lanOnly.listen((r) {
        seen++;
        r.response.close();
      });
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> get(String? host) async {
        final r = await client.get('127.0.0.1', server.port, '/');
        if (host != null) r.headers.host = host;
        final res = await r.close();
        await res.drain<void>();
        return res.statusCode;
      }

      expect(await get('atacante.example'), HttpStatus.forbidden);
      expect(seen, 0);
      expect(await get(null), HttpStatus.ok);
      expect(seen, 1);
    },
  );
}
