import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_consent_server.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

import 'drive_test_support.dart';

const texts = DriveConsentTexts(
  title: 'T', intro: 'I', codeLabel: 'C', stepOne: '1', openGoogle: 'G',
  warning: 'W', pickNote: 'PN', openGoogleAll: 'GA', allNote: 'AN', stepTwo: '2', pasteHint: 'P', send: 'S', success: 'LISTO',
  wrongCode: 'PIN MAL', wrongAddress: 'DIR MAL', failed: 'FALLO', //
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late HttpClient phone;

  setUp(() {
    resetDriveStorage();
    drive = FakeGoogleDrive();
    auth = fakeAuth(drive);
    phone = HttpClient();
  });
  tearDown(() => phone.close(force: true));

  Future<(int, String)> get(String url) async {
    final r = await (await phone.getUrl(Uri.parse(url))).close();
    return (r.statusCode, await utf8.decodeStream(r));
  }

  test('modo enlace: no pide permiso a Google, solo la carpeta', () async {
    final got = <String>[];
    final server = DriveConsentServer(
      auth: auth,
      texts: texts,
      bindAddress: InternetAddress.loopbackIPv4,
      host: '127.0.0.1',
      onLink: (l) async {
        if (l != 'bueno') {
          throw const DriveException(DriveError.invalidResponse, 'link');
        }
        got.add(l);
      },
    );
    await server.start();
    addTearDown(server.stop);
    Future<String> post(String text) async {
      final r = await phone.postUrl(Uri.parse(server.address));
      r.headers.contentType =
          ContentType('application', 'x-www-form-urlencoded');
      r.write('k=${server.pin}&url=$text');
      return utf8.decodeStream(await r.close());
    }

    expect((await get(server.qrData)).$2, isNot(contains('href=')));
    expect(await post('malo'), contains('DIR MAL'));
    expect(await post('bueno'), contains('LISTO'));
    expect(await server.result, isNull);
    expect(got, ['bueno']);
  });

  group('camino A: el teléfono abre la página de la TV', () {
    late DriveConsentServer server;
    setUp(() async {
      server = DriveConsentServer(
        auth: auth,
        texts: texts,
        bindAddress: InternetAddress.loopbackIPv4,
        host: '127.0.0.1',
        lockTime: const Duration(milliseconds: 200),
      );
      await server.start();
      addTearDown(server.stop);
    });

    Future<(int, String)> post(String pasted, {String? pin}) async {
      final r = await phone.postUrl(Uri.parse(server.address));
      r.headers.contentType =
          ContentType('application', 'x-www-form-urlencoded');
      r.write('k=${pin ?? server.pin}&url=${Uri.encodeQueryComponent(pasted)}');
      final out = await r.close();
      return (out.statusCode, await utf8.decodeStream(out));
    }

    Uri googleLink(String html) => Uri.parse(
          const {'&amp;': '&', '&#47;': '/'}.entries.fold(
              RegExp('href="([^"]+)"').firstMatch(html)!.group(1)!,
              (s, e) => s.replaceAll(e.key, e.value)),
        );

    test('QR → Google → pegar la dirección → conectado', () async {
      final (status, html) = await get(server.qrData);
      expect(status, 200);
      final link = googleLink(html);
      expect(link.queryParameters['redirect_uri'],
          startsWith('http://127.0.0.1:'));
      expect(link.queryParameters['trigger_onepick'], 'true');
      expect(link.queryParameters['scope'], endsWith('/drive.file'));
      final landed = drive.consent(link, picks: ['peli']);
      final (ok, page) = await post('$landed');
      expect(ok, 200);
      expect(page, contains('LISTO'));
      expect((await server.result)!.canReadLibrary, isTrue);
      expect(await auth.tokens(DriveGrant.library), isNotNull);
    });

    test('la otra opción da lectura de todo, con su propia petición', () async {
      final (_, html) = await get(server.qrData);
      final all = RegExp('href="([^"]+)"').allMatches(html).last.group(1)!;
      final link =
          Uri.parse(all.replaceAll('&amp;', '&').replaceAll('&#47;', '/'));
      expect(link.queryParameters['scope'], endsWith('/drive.readonly'));
      expect(link.queryParameters, isNot(contains('trigger_onepick')));
      expect((await post('${drive.consent(link)}')).$1, 200);
      expect((await server.result)!.canReadAll, isTrue);
    });

    test('pegar otra cosa explica el error y deja reintentar', () async {
      final (status, html) = await post('https://example.org');
      expect(status, 400);
      expect(html, contains('DIR MAL'));
      final landed = drive.consent(googleLink(html));
      expect((await post('$landed')).$1, 200);
    });

    test('tras un canje fallido ofrece una petición NUEVA', () async {
      final (_, html) = await get(server.qrData);
      final first = googleLink(html);
      final landed = drive.consent(first, grantRead: false);
      final (status, retry) = await post('$landed');
      expect(status, 400);
      expect(retry, contains('FALLO'));
      final second = googleLink(retry);
      expect(second.queryParameters['state'],
          isNot(first.queryParameters['state']));
      expect((await post('${drive.consent(second)}')).$1, 200);
    });

    test('sin el código no se ve nada; tras diez fallos cambia y se pausa',
        () async {
      expect((await get(server.address)).$2, isNot(contains('href')));
      final first = server.pin;
      var changes = 0;
      server.pinChanges.addListener(() => changes++);
      for (var i = 0; i < 10; i++) {
        expect((await get('${server.address}?k=0000')).$1, 403);
      }
      expect(changes, 1);
      expect((await get(server.qrData)).$1, 403);
      expect((await post('x')).$1, 403);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect((await get(server.qrData)).$1, 200, reason: 'nadie la bloquea');
      expect((await get('${server.address}?k=$first')).$1, 403);
    });

    test('un envío enorme por trozos se corta', () async {
      final r = await phone.postUrl(Uri.parse(server.address));
      r.headers.chunkedTransferEncoding = true;
      Object? error;
      int? status;
      try {
        for (var i = 0; i < 40; i++) {
          r.add(List.filled(1024, 65));
          await r.flush();
        }
        status = (await r.close()).statusCode;
      } catch (e) {
        error = e;
      }
      expect(error != null || status == 413, isTrue);
      expect((await get(server.qrData)).$1, 200);
    });

    test('la IP que se enseña es la de casa, no la de los datos', () {
      expect(
        DriveConsentServer.pickLanIp([
          ('rmnet_data0', '10.55.1.2'),
          ('tun0', '10.8.0.2'),
          ('wlan0', '192.168.1.20'),
        ]),
        '192.168.1.20',
      );
      expect(DriveConsentServer.pickLanIp([('rmnet0', '100.70.1.2')]), isNull);
    });
  });

  test('un paso: la página solo ofrece leer todo el Drive, y dice por qué',
      () async {
    final server = DriveConsentServer(
      auth: auth,
      texts: const DriveConsentTexts(
        title: 'T', intro: 'I', codeLabel: 'C', stepOne: '1', openGoogle: 'G',
        warning: 'W', pickNote: 'PN', openGoogleAll: 'GA', allNote: 'AN',
        needAll: 'CARPETAS ENTERAS', stepTwo: '2', pasteHint: 'P', send: 'S',
        success: 'LISTO', wrongCode: 'PIN MAL', wrongAddress: 'DIR MAL',
        failed: 'FALLO', //
      ),
      fullOnly: true,
      bindAddress: InternetAddress.loopbackIPv4,
      host: '127.0.0.1',
    );
    await server.start();
    addTearDown(server.stop);
    final (status, html) = await get(server.qrData);
    expect(status, 200);
    expect(html, contains('CARPETAS ENTERAS'));
    expect(html, isNot(contains('>PN<')));
    final links = RegExp('href="([^"]+)"').allMatches(html).toList();
    expect(links, hasLength(1));
    final link = Uri.parse(links.single
        .group(1)!
        .replaceAll('&amp;', '&')
        .replaceAll('&#47;', '/'));
    expect(link.queryParameters['scope'], endsWith('/drive.readonly'));
    expect(link.queryParameters, isNot(contains('trigger_onepick')));
  });

  test('camino A′: el navegador del teléfono vuelve solo', () async {
    final consent = DriveLoopbackConsent(
      auth: auth,
      texts: texts,
      openBrowser: (url) async {
        final back = drive.consent(url);
        // Lo que hace un navegador, incluido el favicon.
        Future(() async {
          await get('${back.replace(path: '/favicon.ico', query: '')}');
          expect((await get('$back')).$2, contains('LISTO'));
        });
        return true;
      },
    );
    expect((await consent.run()).canReadLibrary, isTrue);
  });

  test('camino A′: cancelar y negar', () async {
    final cancel = DriveCancelToken();
    final waiting = DriveLoopbackConsent(
      auth: auth,
      texts: texts,
      openBrowser: (_) async => true,
    ).run(cancel: cancel);
    Future.delayed(const Duration(milliseconds: 20), cancel.cancel);
    await expectLater(waiting, throwsA(isA<DriveException>()
        .having((e) => e.error, 'error', DriveError.cancelled)));

    final denied = DriveLoopbackConsent(
      auth: auth,
      texts: texts,
      openBrowser: (url) async {
        final q = url.queryParameters;
        get('${q['redirect_uri']}?state=${q['state']}&error=access_denied')
            .ignore();
        return true;
      },
    ).run();
    await expectLater(denied, throwsA(isA<DriveException>()
        .having((e) => e.error, 'error', DriveError.denied)));
  });
}
