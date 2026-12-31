import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_playback.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

import 'drive_test_support.dart';

/// Red de verdad: simulado y proxy en 127.0.0.1, el proxy en su isolate.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late FakeGoogleDrive drive;
  late HttpServer server;
  late DriveAuth auth;
  late DriveStreamProxy proxy;
  late HttpClient player;
  final data = List<int>.generate(300000, (i) => Random(i).nextInt(256));

  setUp(() async {
    resetDriveStorage();
    drive = FakeGoogleDrive();
    drive.add(FakeFile(id: 'v1', name: 'Peli (2020).mkv', bytes: data));
    server = await drive.serve();
    auth = fakeAuth(
      drive,
      client: http.Client(),
      config: const DriveConfig().withQaBases(drive: drive.base, oauth: ''),
    );
    await connect(drive, auth, DriveGrant.library);
    proxy = await DriveStreamProxy.start(
      apiBase: drive.base,
      token: ({rejected}) =>
          auth.accessToken(DriveGrant.library, rejected: rejected),
      retryDelay: const Duration(milliseconds: 5),
    );
    player = HttpClient();
  });

  tearDown(() async {
    player.close(force: true);
    await proxy.stop();
    await server.close(force: true);
  });

  Future<HttpClientResponse> open({String? range, String method = 'GET'}) async {
    final r = await player.openUrl(
        method, Uri.parse(proxy.urlFor('v1', 'Peli (2020).mkv')));
    if (range != null) r.headers.set('range', range);
    return r.close();
  }

  Future<List<int>> bytes(HttpClientResponse r) =>
      r.fold<List<int>>([], (a, b) => a..addAll(b));

  test('entero, con tipo, tamaño y saltos anunciados', () async {
    final r = await open();
    expect(r.statusCode, 200);
    expect(r.contentLength, data.length);
    expect(r.headers.value('accept-ranges'), 'bytes');
    expect(r.headers.contentType!.mimeType, 'video/x-matroska');
    expect(await bytes(r), data);
  });

  test('compartido por enlace: con la clave y sin la cuenta', () async {
    await proxy.stop();
    proxy = await DriveStreamProxy.start(
      apiBase: drive.base,
      apiKey: 'qa',
      token: ({rejected}) async =>
          throw const DriveException(DriveError.notConnected),
      retryDelay: const Duration(milliseconds: 5),
    );
    drive.byLink.add('v1');
    final url = Uri.parse(proxy.urlFor('v1', 'Peli.mkv', byLink: true));
    final r = await (await player.getUrl(url)).close();
    expect(r.statusCode, 200);
    expect(await bytes(r), data);
    // Si deja de estar compartido, el aviso lleva su identificador limpio.
    drive.byLink.clear();
    final failed = proxy.errors.first;
    final again = await (await player.getUrl(url)).close();
    expect(again.statusCode, 404);
    expect((await failed).fileId, 'v1');
  });

  test('Range abierto y cerrado', () async {
    var r = await open(range: 'bytes=299000-');
    expect(r.statusCode, 206);
    expect(r.headers.value('content-range'), 'bytes 299000-299999/300000');
    expect(await bytes(r), data.sublist(299000));
    r = await open(range: 'bytes=10-19');
    expect(await bytes(r), data.sublist(10, 20));
  });

  test('un salto más allá del final responde 416', () async {
    final r = await open(range: 'bytes=999999-');
    expect(r.statusCode, 416);
    await r.drain<void>();
  });

  test('HEAD da el tamaño sin cuerpo', () async {
    final r = await open(method: 'HEAD');
    expect(r.statusCode, 200);
    expect(r.contentLength, data.length);
  });

  test('token caducado: se renueva y el motor no lo nota', () async {
    await bytes(await open(range: 'bytes=0-9'));
    drive.expireAccess();
    final r = await open(range: 'bytes=100-199');
    expect(r.statusCode, 206);
    expect(await bytes(r), data.sublist(100, 200));
    expect(drive.refreshes, 1);
  });

  test('corte a mitad con token caducado: sigue en el byte exacto', () async {
    drive.cutAfter.addAll([120000, 50000]);
    final r = await open(range: 'bytes=1000-');
    final got = <int>[];
    var expired = false;
    await for (final chunk in r) {
      if (!expired) {
        expired = true;
        drive.expireAccess();
      }
      got.addAll(chunk);
    }
    expect(got, data.sublist(1000));
    expect(drive.log.where((l) => l.contains('/files/v1')).length,
        greaterThanOrEqualTo(3));
  });

  test('cuota de descarga: error con nombre y sin reintentos', () async {
    drive.failures.add((
      '/files/v1',
      FakeGoogleDrive.apiError(403, 'downloadQuotaExceeded'),
    ));
    final seen = proxy.errors.first;
    final r = await open();
    expect(r.statusCode, 403);
    await r.drain<void>();
    final e = await seen;
    expect((e.fileId, e.error), ('v1', DriveError.downloadQuota));
  });

  test('archivo marcado como dudoso: se confirma y se reproduce', () async {
    drive.failures.add((
      '/files/v1',
      FakeGoogleDrive.apiError(403, 'cannotDownloadAbusiveFile'),
    ));
    expect((await bytes(await open(range: 'bytes=0-4'))), data.sublist(0, 5));
  });

  test('permiso retirado: 401 y aviso de reconectar', () async {
    drive.revokeAll();
    final seen = proxy.errors.first;
    final r = await open();
    expect(r.statusCode, 401);
    await r.drain<void>();
    expect((await seen).error, DriveError.reconnect);
  });

  test('sin el secreto de la dirección no sirve nada', () async {
    final good = Uri.parse(proxy.urlFor('v1', 'x.mkv'));
    final r = await (await player.getUrl(good.replace(pathSegments: [
      'otro',
      ...good.pathSegments.skip(1),
    ])))
        .close();
    expect(r.statusCode, 404);
    expect(good.host, '127.0.0.1');
    await r.drain<void>();
  });

  test('un fallo definitivo a mitad corta la conexión, no finge el final',
      () async {
    drive.cutAfter.add(50000);
    final r = await open();
    Object? error;
    var n = 0;
    try {
      await for (final c in r) {
        if (n == 0) {
          drive.failures.add((
            '/files/v1',
            FakeGoogleDrive.apiError(404, 'notFound'),
          ));
        }
        n += c.length;
      }
    } catch (e) {
      error = e;
    }
    expect(n, lessThan(data.length));
    expect(error, isNotNull);
  });

  test('cerrar el reproductor a mitad no rompe el servidor', () async {
    final r = await open();
    await r.first;
    player.close(force: true);
    player = HttpClient();
    expect(await bytes(await open(range: 'bytes=0-9')), data.sublist(0, 10));
  });

  group('cambio de red y envío a la TV', () {
    late DriveService service;
    late String? ip;

    setUp(() async {
      await connect(drive, auth, DriveGrant.library);
      service = DriveService(auth: auth);
      ip = '127.0.0.2'; // hace de wifi: todo 127/8 es de este equipo
      DrivePlayback.lanIp = () async => ip;
      addTearDown(() async {
        DrivePlayback.lanIp = DriveConsentServer.lanIp;
        await DrivePlayback.stopProxy();
        service.dispose();
      });
    });

    Future<(int, List<int>)> fetch(String url) async {
      final r = await (await player.getUrl(Uri.parse(url))).close();
      return (r.statusCode, await bytes(r));
    }

    test('la reproducción local no depende de la red', () async {
      final p = await DrivePlayback(service).proxy();
      final url = p.urlFor('v1', 'Peli (2020).mkv');
      expect(Uri.parse(url).host, '127.0.0.1');
      expect((await fetch(url)).$2, data);
      ip = null; // de wifi a datos
      expect((await fetch(url)).$2, data);
      expect(await DrivePlayback(service).proxy(), same(p));
      expect((await fetch(p.urlFor('v1', 'otra.mkv'))).$1, 200);
    });

    test('a la TV se le da la IP del momento, y solo ese archivo', () async {
      drive.add(FakeFile(id: 'v2', name: 'B.mkv', bytes: [1, 2, 3]));
      final p = await DrivePlayback(service).proxy();
      final url = p.urlFor('v1', 'Peli (2020).mkv');
      final cast = (await DrivePlayback.castUrlFor(url))!;
      expect(Uri.parse(cast).host, '127.0.0.2');
      expect((await fetch(cast)).$2, data);
      // Con esa dirección no se llega a nada más del Drive.
      expect((await fetch(cast.replaceFirst('/v1/', '/v2/'))).$1, 404);
      expect(cast, isNot(contains(Uri.parse(url).pathSegments.first)));

      ip = '127.0.0.3'; // otra wifi
      final again = (await DrivePlayback.castUrlFor(url))!;
      expect(Uri.parse(again).host, '127.0.0.3');
      expect((await fetch(again)).$2, data);
      await expectLater(fetch(cast), throwsA(isA<SocketException>()));

      DrivePlayback.endCast();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await expectLater(fetch(again), throwsA(isA<SocketException>()));
      expect((await fetch(url)).$1, 200, reason: 'aquí se sigue viendo');
    });

    test('desde la ficha, sin haber sonado aquí, también se envía', () async {
      DriveService.debugInstance = service;
      addTearDown(() => DriveService.debugInstance = null);
      const link = DriveLink('v1', 'Peli (2020).mkv');
      final cast = (await DrivePlayback.castUrlFor('$link'))!;
      expect(Uri.parse(cast).host, '127.0.0.2');
      expect((await fetch(cast)).$2, data);
      ip = null;
      expect(await DrivePlayback.castUrlFor('$link'), isNull);
    });

    test('un archivo borrado o en la papelera se distingue de un corte',
        () async {
      final p = DrivePlayback(service);
      expect(await p.isGone(const DriveLink('v1', 'a')), isFalse);
      expect(await p.isGone(const DriveLink('nada', 'a')), isTrue);
      drive.failures.add(('/files/v1',
          FakeGoogleDrive.apiError(403, 'downloadQuotaExceeded')));
      expect(await p.isGone(const DriveLink('v1', 'a')), isFalse);
    });

    test('sin red local, o si no es de Drive, no hay dirección', () async {
      final p = await DrivePlayback(service).proxy();
      final url = p.urlFor('v1', 'a.mkv');
      expect(await DrivePlayback.castUrlFor('http://example.org/a'), isNull);
      ip = null;
      expect(await DrivePlayback.castUrlFor(url), isNull);
    });

    test('la dirección de este aparato se reconoce como privada', () async {
      final p = await DrivePlayback(service).proxy();
      expect(DrivePlayback.isPrivate(p.urlFor('v1', 'a.mkv')), isTrue);
      expect(DrivePlayback.isPrivate('gdrive://archivo/v1/a.mkv'), isTrue);
      expect(DrivePlayback.isPrivate('http://example.org/a'), isFalse);
    });

    test('al desvincular se cierra', () async {
      final p = await DrivePlayback(service).proxy();
      final url = p.urlFor('v1', 'a.mkv');
      await service.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await expectLater(fetch(url), throwsA(isA<SocketException>()));
    });
  });

  test('lo publicado se cierra solo cuando nadie lo usa', () async {
    await proxy.stop();
    proxy = await DriveStreamProxy.start(
      apiBase: drive.base,
      token: ({rejected}) =>
          auth.accessToken(DriveGrant.library, rejected: rejected),
      lanIdle: const Duration(milliseconds: 150),
    );
    final url = (await proxy.publish(proxy.urlFor('v1', 'a.mkv'), '127.0.0.2'))!;
    final r = await (await player.getUrl(Uri.parse(url))).close();
    expect(await bytes(r), data);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await expectLater(
        player.getUrl(Uri.parse(url)), throwsA(isA<SocketException>()));
  });
}
