import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/security/network_policy.dart';

void main() {
  final sources = {
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart') && !f.path.contains('/l10n/'))
        f.path: f.readAsStringSync(),
  };

  test('la lista de Android y la de Dart son la misma', () {
    final xml = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    final block = RegExp(
      r'<domain-config cleartextTrafficPermitted="false">([\s\S]*?)</domain-config>',
    ).allMatches(xml).single[1]!;
    final domains = RegExp(
      r'<domain includeSubdomains="true">([^<]+)</domain>',
    ).allMatches(block).map((m) => m[1]!).toSet();
    expect(domains, secureServiceDomains);
    expect(xml, isNot(contains('certificates src="user"')));
  });

  test('solo se prohíbe http hacia los servicios', () {
    bool ok(String url) => isAllowedByPolicy(Uri.parse(url));
    expect(ok('http://api.trakt.tv/sync'), isFalse);
    expect(ok('HTTP://IMAGE.TMDB.ORG/t/p/w342/a.jpg'), isFalse);
    expect(ok('https://api.trakt.tv/sync'), isTrue);
    expect(ok('http://panel.example:8080/live/a/b/1.ts'), isTrue);
    expect(ok('http://nottrakt.tv/'), isTrue, reason: 'otro dominio');
  });

  test(
    'una carátula de TMDb en claro se pide cifrada; la del panel, igual',
    () {
      expect(
        upgradeSecureService('http://image.tmdb.org/t/p/w342/a.jpg'),
        'https://image.tmdb.org/t/p/w342/a.jpg',
      );
      expect(
        upgradeSecureService('http://image.tmdb.org:80/a.jpg?x=1'),
        'https://image.tmdb.org/a.jpg?x=1',
      );
      for (final same in [
        'http://panel.example:8080/a.jpg',
        'https://image.tmdb.org/a.jpg',
        'no es una dirección',
        '',
      ]) {
        expect(upgradeSecureService(same), same);
      }
    },
  );

  test('ningún servicio de internet escrito en el código va en claro', () {
    // Lo que queda: el bucle local, la red de casa ($…) y textos de ejemplo.
    final cleartext = RegExp(r'''['"]http://([^/'":\s]+)''');
    final bad = [
      for (final MapEntry(key: path, value: source) in sources.entries)
        for (final (i, line) in source.split('\n').indexed)
          if (!line.trimLeft().startsWith('//'))
            for (final m in cleartext.allMatches(line))
              if (!m[1]!.startsWith(r'$') &&
                  m[1] != '127.0.0.1' &&
                  !m[1]!.startsWith('example.'))
                '$path:${i + 1} ${m[1]}',
    ];
    expect(bad, isEmpty);
  });

  test('todo servidor local atiende solo a la red de casa', () {
    final bind = RegExp(r'HttpServer\.bind(?:Secure)?\(\s*([^,)]+)');
    final served = <String>{};
    for (final MapEntry(key: path, value: source) in sources.entries) {
      final addresses = bind
          .allMatches(source)
          .map((m) => m[1]!.trim())
          .toList();
      final exposed = addresses
          .where((a) => a != 'InternetAddress.loopbackIPv4')
          .length;
      if (exposed == 0) continue;
      served.add(path.split('/').last);
      expect(source, contains('.lanOnly.listen('), reason: path);
      // `server.listen(` sin filtro, fuera de los que son solo de este aparato.
      final loopback = addresses.length - exposed;
      final raw = RegExp(r'\b_?server!?\.listen\(').allMatches(source).length;
      expect(raw, lessThanOrEqualTo(loopback), reason: '$path escucha a todos');
    }
    expect(
      served,
      {
        'local_setup_server.dart', 'report_link.dart', 'backup_lan_link.dart',
        'cast_receiver_server.dart',
        'lan_listener.dart', // la base: servicio de control
        'trakt_relay.dart',
        'assistant_key_relay.dart',
        'drive_stream_proxy.dart',
        'drive_consent_server.dart', 'local_file_server.dart', //
      },
      reason: 'un servidor nuevo: usa `lanOnly` y añádelo a docs/SEGURIDAD.md',
    );
  });
}
