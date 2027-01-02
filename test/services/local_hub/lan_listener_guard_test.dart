// Nadie más abre puertos hacia la red: solo la base (LanListener y el
// receptor). Los servidores sueltos que ya existían están apuntados aquí hasta
// que se migren; la lista solo puede encoger.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/local_hub/lan_listener.dart';

/// Cuántas veces nombra cada archivo una clase que abre puertos (tipos,
/// llamadas, tear-offs, alias y comentarios: todo cuenta, así no hay atajo).
/// La cifra solo puede BAJAR; un archivo nuevo no entra.
///
/// Pendientes de migrar a la base (escuchan en la red por su cuenta):
/// Vacío: los siete servidores antiguos ya escuchan con LanListener.
const _legacy = <String, int>{};

/// Solo hacia sí mismos (127.0.0.1) o solo el tipo.
const _local = {
  'lib/playback/live_relay/live_relay.dart': 1,
  'lib/playback/open/quick_open_server.dart': 1,
  'lib/security/lan_guard.dart': 1,
  // Lo suyo hacia la red va por LanListener; esto es solo 127.0.0.1.
  'lib/services/drive/drive_stream_proxy.dart': 2,
  'lib/services/drive/drive_consent_server.dart': 1,
  // «Grabar»: sirve la grabación al reproductor del propio aparato.
  'lib/services/dvr/recording_server.dart': 2,
};

/// La base.
const _base = {
  'lib/services/local_hub/lan_listener.dart': 5,
  'lib/services/cast/cast_receiver_server.dart': 5,
};

final _opener = RegExp(
    r'\b(HttpServer|ServerSocket|SecureServerSocket|RawServerSocket|RawSecureServerSocket|RawDatagramSocket|RawSocket)\b');

Map<String, int> _mentions() => {
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        if (_opener.allMatches(f.readAsStringSync()).length case final n
            when n > 0)
          f.path.replaceAll(r'\', '/'): n
    };

void main() {
  test('ningún archivo nuevo nombra una clase que abre puertos, y los que ya '
      'lo hacían no lo hacen más veces', () {
    final allowed = {..._legacy, ..._local, ..._base};
    final found = _mentions();
    expect(found.keys.toSet().difference(allowed.keys.toSet()), isEmpty,
        reason: 'para escuchar en la red local se usa LanListener '
            '(docs/dev/servicio-de-control.md)');
    for (final MapEntry(key: file, value: n) in found.entries) {
      expect(n, lessThanOrEqualTo(allowed[file]!),
          reason: '$file abre algo más que antes');
    }
    expect(_legacy.keys.toSet().difference(found.keys.toSet()), isEmpty,
        reason: 'ya migrado: quítalo de _legacy');
  });

  test('los que solo se escuchan a sí mismos siguen atados a 127.0.0.1', () {
    for (final file in [
      'lib/playback/live_relay/live_relay.dart',
      'lib/playback/open/quick_open_server.dart',
      'lib/services/drive/drive_stream_proxy.dart',
      'lib/services/drive/drive_consent_server.dart',
      'lib/services/dvr/recording_server.dart',
    ]) {
      expect(File(file).readAsStringSync(),
          contains('HttpServer.bind(InternetAddress.loopbackIPv4, 0)'),
          reason: file);
    }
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
