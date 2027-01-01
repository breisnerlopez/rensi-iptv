// Nadie más abre puertos hacia la red: solo la base (LanListener y el
// receptor). Los servidores sueltos que ya existían están apuntados aquí hasta
// que se migren; la lista solo puede encoger.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';

/// Pendientes de migrar a la base. Quitar de aquí al migrar; NO añadir.
const _legacy = {
  'lib/screens/onboarding/local_setup_server.dart',
  'lib/services/drive/drive_stream_proxy.dart',
  'lib/services/trakt/trakt_relay.dart',
  'lib/services/drive/drive_consent_server.dart',
  'lib/services/backup/backup_lan_link.dart',
  'lib/services/cast/local_file_server.dart',
  'lib/diagnostics/report_link.dart',
};

/// La base.
const _base = {
  'lib/services/local_hub/lan_listener.dart',
  'lib/services/cast/cast_receiver_server.dart',
};

final _bind = RegExp(
    r'(HttpServer|ServerSocket|SecureServerSocket|RawServerSocket)\s*\.\s*bind\w*\(\s*([^,)]*)');

void main() {
  test('ningún archivo nuevo abre un puerto hacia la red', () {
    final toNetwork = <String>{};
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      for (final m in _bind.allMatches(f.readAsStringSync())) {
        // A sí mismo (127.0.0.1) no es abrirse a la red.
        if (m.group(2)!.trim() == 'InternetAddress.loopbackIPv4') continue;
        toNetwork.add(f.path.replaceAll(r'\', '/'));
      }
    }
    expect(toNetwork.difference({..._legacy, ..._base}), isEmpty,
        reason: 'para escuchar en la red local se usa LanListener '
            '(docs/dev/servicio-de-control.md)');
    expect(_legacy.difference(toNetwork), isEmpty,
        reason: 'ya migrado: quítalo de _legacy');
  });

  test('tampoco con shelf ni otros atajos', () {
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      expect(f.readAsStringSync(), isNot(contains('shelf_io')),
          reason: f.path);
    }
  });

  group('LanListener', () {
    test('no se ata a «todas las interfaces» ni a una dirección pública',
        () async {
      expect(await LanListener.open(addresses: [InternetAddress.anyIPv4]),
          isNull);
      expect(
          await LanListener.open(addresses: [InternetAddress('8.8.8.8')]),
          isNull);
    });

    test('sirve a quien pide por una dirección local y rechaza un Host ajeno',
        () async {
      final lan =
          (await LanListener.open(addresses: [InternetAddress.loopbackIPv4]))!;
      addTearDown(lan.close);
      lan.requests.listen((r) {
        r.response.write('hola');
        r.response.close();
      });
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final ok = await (await client.getUrl(lan.bases().single)).close();
      expect(ok.statusCode, 200);
      await ok.drain<void>();
      // Un navegador engañado (DNS rebinding) pide con el nombre del atacante.
      final req = await client.getUrl(lan.bases().single);
      req.headers.host = 'malo.example';
      final bad = await req.close();
      expect(bad.statusCode, HttpStatus.forbidden);
      await bad.drain<void>();
    });

    test('puerto ocupado: no abre', () async {
      final a =
          (await LanListener.open(addresses: [InternetAddress.loopbackIPv4]))!;
      addTearDown(a.close);
      expect(
          await LanListener.open(
              port: a.port, addresses: [InternetAddress.loopbackIPv4]),
          isNull);
    });
  });
}
