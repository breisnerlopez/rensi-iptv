import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';

import 'drive_test_support.dart';

Matcher driveError(DriveError e) =>
    isA<DriveException>().having((x) => x.error, 'error', e);

void _ownClientTest() {
  test('cliente propio: retira el permiso anterior y sobrevive al reinicio',
      () async {
    resetDriveStorage();
    final drive = FakeGoogleDrive();
    final auth = fakeAuth(drive);
    await connect(drive, auth, DriveGrant.library);
    await connect(drive, auth, DriveGrant.backup);
    const own = DriveOAuthClient(id: 'mio', secret: 'x');
    await auth.useDesktopClient(own);
    await auth.store.writeOwnClient(own);
    expect(await auth.tokens(DriveGrant.library), isNull);
    expect(await auth.tokens(DriveGrant.backup), isNotNull);
    expect(auth.config.desktopClient.id, 'mio');
    final next = fakeAuth(drive);
    await next.loadDesktopClient();
    expect(next.config.desktopClient.id, 'mio');
    await next.useDesktopClient(null);
    expect(next.config.desktopClient.id, 'desk');
  });
}

void main() {
  _ownClientTest();
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DateTime clock;

  setUp(() {
    resetDriveStorage();
    clock = DateTime.utc(2026, 5, 1);
    drive = FakeGoogleDrive()..now = () => clock;
    auth = fakeAuth(drive);
  });

  group('configuración', () {
    test('sin identificadores la función no existe', () {
      expect(const DriveConfig().isConfigured, isFalse);
      expect(DriveConfig.fromEnvironment.isConfigured, isFalse);
    });

    test('QA: las bases simuladas activan la función con clave ficticia',
        () async {
      resetDriveStorage({'qa_base_drive': 'http://10.0.2.2:8791/'});
      final qa = await DriveConfig.load(isQa: true);
      expect(qa.isConfigured, isTrue);
      expect(qa.tvClient.id, 'qa');
      expect('${qa.api('/drive/v3/about')}',
          startsWith('http://10.0.2.2:8791/drive/v3/about'));
      expect('${qa.tokenUri}', 'http://10.0.2.2:8791/token');
    });

    test('fuera de QA esas claves se ignoran', () async {
      resetDriveStorage({'qa_base_drive': 'http://10.0.2.2:8791'});
      expect((await DriveConfig.load(isQa: false)).isConfigured, isFalse);
    });
  });

  group('código de dispositivo', () {
    test('sondea hasta la aceptación y guarda el permiso', () {
      fakeAsync((async) {
        // El simulado usa el reloj virtual.
        drive.now = () => clock.add(async.elapsed);
        DriveTokens? result;
        late DriveDeviceCode code;
        auth.requestDeviceCode().then((c) {
          code = c;
          auth.waitForDevice(c).then((t) => result = t);
        });
        async.elapse(const Duration(seconds: 10));
        expect(code.userCode, isNotEmpty);
        expect(result, isNull);
        drive.approveDevices();
        async.elapse(const Duration(seconds: 2));
        expect(result!.canWriteBackups, isTrue);
        expect(result!.canReadLibrary, isFalse);
      });
    });

    test('denegado, caducado y cancelado terminan con su motivo', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        final errors = <DriveError>[];
        void run({DriveCancelToken? cancel}) {
          auth.requestDeviceCode().then((c) => auth
              .waitForDevice(c, cancel: cancel)
              .then((_) {}, onError: (Object e) {
            errors.add((e as DriveException).error);
          }));
          async.flushMicrotasks();
        }

        run();
        drive.denyDevices();
        async.elapse(const Duration(seconds: 2));
        final cancel = DriveCancelToken();
        run(cancel: cancel);
        cancel.cancel();
        async.flushMicrotasks();
        run();
        async.elapse(const Duration(minutes: 31));
        expect(errors, [
          DriveError.denied,
          DriveError.cancelled,
          DriveError.codeExpired,
        ]);
      });
    });

    test('un corte de red no aborta la espera; slow_down la espacia', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        final real = fakeHttp(drive);
        final polls = <Duration>[];
        auth = fakeAuth(drive, client: MockClient((r) async {
          if (r.url.path == '/token') {
            polls.add(async.elapsed);
            if (polls.length == 1) throw const SocketException('x');
            if (polls.length == 2) {
              return http.Response('{"error":"slow_down"}', 403);
            }
          }
          return http.Response.fromStream(await real.send(
            http.Request(r.method, r.url)
              ..headers.addAll(r.headers)
              ..bodyBytes = r.bodyBytes,
          ));
        }));
        DriveTokens? result;
        auth.requestDeviceCode().then((c) {
          drive.approveDevices();
          auth.waitForDevice(c).then((t) => result = t);
        });
        async.elapse(const Duration(seconds: 10));
        expect(polls.map((d) => d.inSeconds), [1, 2, 8]);
        expect(result, isNotNull);
      });
    });
  });

  group('consentimiento con PKCE', () {
    test('pegar la dirección completa canjea el código', () async {
      final request = auth.startConsent('http://127.0.0.1:8976/');
      expect(request.url.queryParameters['access_type'], 'offline');
      expect(request.url.queryParameters['code_challenge_method'], 'S256');
      expect(request.url.queryParameters['code_challenge'], hasLength(43));
      final landed = drive.consent(request.url);
      final t = await auth.finishConsent(request, request.readCode('$landed'));
      expect(t.canReadLibrary, isTrue);
      // Es de otro cliente: no sirve para las copias.
      expect(await auth.backupGrant(), isNull);
    });

    test('acepta el código suelto o solo los parámetros', () {
      final r = auth.startConsent('http://127.0.0.1:8976/');
      expect(r.readCode(' 4%2Fabc '), '4/abc');
      expect(r.readCode('state=${r.state}&code=4%2Fabc'), '4/abc');
    });

    test('rechaza lo que no es una respuesta de esta petición', () {
      final r = auth.startConsent('http://127.0.0.1:8976/');
      for (final bad in [
        '',
        'hola que tal',
        'https://example.org/',
        'http://127.0.0.1:8976/?state=otro&code=4/abc',
        'http://127.0.0.1:8976/?state=${r.state}',
      ]) {
        expect(() => r.readCode(bad),
            throwsA(driveError(DriveError.invalidResponse)),
            reason: bad);
      }
      expect(
        () => r.readCode(
            'http://127.0.0.1:8976/?state=${r.state}&error=access_denied'),
        throwsA(driveError(DriveError.denied)),
      );
    });

    test('sin la casilla de lectura avisa y no guarda nada', () async {
      final r = auth.startConsent('http://127.0.0.1:8976/');
      final landed = drive.consent(r.url, grantRead: false);
      await expectLater(auth.finishConsent(r, r.readCode('$landed')),
          throwsA(driveError(DriveError.missingScope)));
      expect(await auth.tokens(DriveGrant.library), isNull);
    });
  });

  group('renovación del token', () {
    test('se renueva al caducar y el token viejo no se usa', () async {
      await connect(drive, auth, DriveGrant.library);
      final first = await auth.accessToken(DriveGrant.library);
      expect(await auth.accessToken(DriveGrant.library), first);
      expect(drive.refreshes, 0);
      clock = clock.add(const Duration(minutes: 59));
      final second = await auth.accessToken(DriveGrant.library);
      expect(second, isNot(first));
      expect(drive.refreshes, 1);
      // Se guardó: otra sesión de la app no vuelve a pedirlo.
      expect(await fakeAuth(drive).accessToken(DriveGrant.library), second);
    });

    test('muchas peticiones a la vez hacen UNA renovación', () async {
      await connect(drive, auth, DriveGrant.library);
      clock = clock.add(const Duration(hours: 2));
      final all = await Future.wait(
          [for (var i = 0; i < 8; i++) auth.accessToken(DriveGrant.library)]);
      expect(all.toSet(), hasLength(1));
      expect(drive.refreshes, 1);
    });

    test('un 401 inesperado renueva y repite sin que se note', () async {
      await connect(drive, auth, DriveGrant.library);
      final old = await auth.accessToken(DriveGrant.library);
      drive.expireAccess();
      final client = DriveClient(
          auth: auth, grant: DriveGrant.library, retryDelay: Duration.zero);
      expect((await client.about()).account, drive.account);
      expect(drive.refreshes, 1);
      // Quien llegue tarde con el viejo recibe el nuevo, sin otra renovación.
      final now = await auth.accessToken(DriveGrant.library, rejected: old);
      expect(now, isNot(old));
      expect(drive.refreshes, 1);
    });

    test('permiso retirado → «reconectar» y se olvida', () async {
      await connect(drive, auth, DriveGrant.backup);
      drive.revokeAll();
      final client = DriveClient(
          auth: auth, grant: DriveGrant.backup, retryDelay: Duration.zero);
      await expectLater(
          client.about(), throwsA(driveError(DriveError.reconnect)));
      expect(await auth.tokens(DriveGrant.backup), isNull);
    });

    test('sin red no se pierde el permiso', () async {
      await connect(drive, auth, DriveGrant.backup);
      clock = clock.add(const Duration(hours: 2));
      final offline = fakeAuth(drive,
          client: MockClient((_) async => throw const SocketException('x')));
      await expectLater(offline.accessToken(DriveGrant.backup),
          throwsA(driveError(DriveError.offline)));
      expect(await offline.tokens(DriveGrant.backup), isNotNull);
    });

    test('desvincular solo olvida aquí: los demás aparatos siguen', () async {
      await connect(drive, auth, DriveGrant.backup);
      final tv = await auth.tokens(DriveGrant.backup);
      await auth.disconnect(DriveGrant.backup);
      expect(drive.log, isNot(contains('POST /revoke')));
      expect(await fakeAuth(drive).tokens(DriveGrant.backup), isNull);
      // «La TV», con el permiso que ya tenía.
      await auth.save(DriveGrant.backup, tv!);
      clock = clock.add(const Duration(hours: 2));
      expect(await auth.accessToken(DriveGrant.backup), isNotEmpty);
    });

    test('cambiar de cliente de vídeos no toca el permiso de copia', () async {
      await connect(drive, auth, DriveGrant.backup);
      await connect(drive, auth, DriveGrant.library);
      await auth.useDesktopClient(const DriveOAuthClient(id: 'yo', secret: 's'));
      expect(await auth.tokens(DriveGrant.library), isNull);
      clock = clock.add(const Duration(hours: 2));
      expect(await auth.accessToken(DriveGrant.backup), isNotEmpty);
    });

    test('retirar en todos: Google anula todo y aquí se olvida', () async {
      await connect(drive, auth, DriveGrant.backup);
      await connect(drive, auth, DriveGrant.library);
      final tv = (await auth.tokens(DriveGrant.backup))!;
      await auth.revokeEverywhere();
      expect(await auth.tokens(DriveGrant.backup), isNull);
      expect(await auth.tokens(DriveGrant.library), isNull);
      await auth.save(DriveGrant.backup, tv);
      clock = clock.add(const Duration(hours: 2));
      await expectLater(auth.accessToken(DriveGrant.backup),
          throwsA(driveError(DriveError.reconnect)));
    });

    test('retirar en todos sin red falla y no olvida nada', () async {
      await connect(drive, auth, DriveGrant.backup);
      final offline = fakeAuth(drive,
          client: MockClient((_) async => throw const SocketException('x')));
      await expectLater(offline.revokeEverywhere(),
          throwsA(driveError(DriveError.offline)));
      expect(await offline.tokens(DriveGrant.backup), isNotNull);
    });

    test('desvincular durante una renovación no resucita la cuenta', () async {
      await connect(drive, auth, DriveGrant.backup);
      clock = clock.add(const Duration(hours: 2));
      final pending = auth.accessToken(DriveGrant.backup);
      pending.ignore();
      await auth.disconnect(DriveGrant.backup);
      await pending.then((_) {}, onError: (_) {});
      expect(await auth.tokens(DriveGrant.backup), isNull);
    });
  });

  test('límite de códigos: Google lo manda en `error_code`', () async {
    final limited = fakeAuth(drive,
        client: MockClient((_) async =>
            http.Response('{"error_code":"rate_limit_exceeded"}', 403)));
    await expectLater(limited.requestDeviceCode(),
        throwsA(driveError(DriveError.rateLimited)));
  });

  group('subida reanudable', () {
    final data = Uint8List.fromList(List.generate(1000, (i) => i % 251));
    late DriveClient client;
    setUp(() async {
      await connect(drive, auth, DriveGrant.backup);
      client = DriveClient(
          auth: auth, grant: DriveGrant.backup, retryDelay: Duration.zero);
    });
    Future<void> uploads() async {
      final f = await client.upload(
          name: 'x', bytes: data, mimeType: 'application/json');
      expect(drive.files[f.id]!.bytes, data);
      expect(drive.files, hasLength(1), reason: 'sin duplicados');
    }

    test('tras un corte sigue donde se quedó', () async {
      drive.uploadCuts.addAll([300, 0, 500]);
      await uploads();
    });

    test('llegó todo pero se perdió la respuesta', () async {
      drive.uploadCuts.add(1000);
      await uploads();
    });

    test('la sesión caduca a mitad: se abre otra', () async {
      drive.uploadCuts.add(300);
      drive.onUploadCut = drive.expireUploads;
      await uploads();
      expect(drive.log.where((l) => l == 'POST /upload/drive/v3/files'),
          hasLength(2));
    });

    test('sin espacio no se insiste', () async {
      drive.failures.add((
        '/upload-session/',
        FakeGoogleDrive.apiError(403, 'storageQuotaExceeded'),
      ));
      await expectLater(uploads(), throwsA(driveError(DriveError.storageFull)));
    });

    test('si la red no vuelve, se rinde', () async {
      drive.uploadCuts.addAll(List.filled(50, 0));
      drive.failures.addAll([
        for (var i = 0; i < 50; i++) ('/upload-session/', FakeResponse(0, const [])),
      ]);
      await expectLater(uploads(), throwsA(driveError(DriveError.offline)));
    });
  });

  group('errores de la API', () {
    Future<DriveError> errorOf(int status, String reason) async {
      await connect(drive, auth, DriveGrant.library);
      drive.failures.addAll([
        for (var i = 0; i < 4; i++)
          ('/drive/v3/about', FakeGoogleDrive.apiError(status, reason)),
      ]);
      try {
        await DriveClient(
          auth: auth,
          grant: DriveGrant.library,
          retryDelay: Duration.zero,
        ).about();
      } on DriveException catch (e) {
        return e.error;
      }
      throw StateError('no falló');
    }

    test('cada motivo tiene su nombre', () async {
      expect(await errorOf(403, 'storageQuotaExceeded'),
          DriveError.storageFull);
      drive.failures.clear();
      expect(await errorOf(403, 'downloadQuotaExceeded'),
          DriveError.downloadQuota);
      drive.failures.clear();
      expect(await errorOf(403, 'accessNotConfigured'),
          DriveError.apiDisabled);
      drive.failures.clear();
      expect(await errorOf(404, 'notFound'), DriveError.notFound);
      drive.failures.clear();
      expect(await errorOf(403, 'userRateLimitExceeded'),
          DriveError.rateLimited);
    });

    test('un límite pasajero se reintenta solo', () async {
      await connect(drive, auth, DriveGrant.library);
      drive.failures.add((
        '/drive/v3/about',
        FakeGoogleDrive.apiError(429, 'rateLimitExceeded'),
      ));
      final about = await DriveClient(
        auth: auth,
        grant: DriveGrant.library,
        retryDelay: Duration.zero,
      ).about();
      expect(about.account, drive.account);
    });
  });
}
