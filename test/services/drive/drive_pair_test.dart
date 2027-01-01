import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/screens/drive/drive_pair_screen.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

import '../../screens/drive/memory_stores.dart';
import 'drive_test_support.dart';

/// Vincular los vídeos con código y QR (`docs/dev/drive-sin-pegar.md`), contra
/// el Google simulado: el flujo de dispositivo y el selector de la página.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DateTime clock;

  setUp(() {
    resetDriveStorage();
    clock = DateTime.utc(2027, 1, 1);
    drive = FakeGoogleDrive()..now = () => clock;
    auth = fakeAuth(drive, config: pairConfig);
  });

  group('configuración', () {
    DriveConfig page(String url, {String tv = 'tv'}) => DriveConfig(
        tvClient: DriveOAuthClient(id: tv, secret: 's'), linkPage: url);

    test('sin página o sin cliente de TV la opción no existe', () {
      expect(fakeConfig.pairAvailable, isFalse);
      expect(fakeConfig.pairUrl(userCode: 'ABCD-EFGH'), isNull);
      expect(page(pairPage, tv: '').pairAvailable, isFalse);
      expect(DriveConfig.fromEnvironment.pairAvailable, isFalse);
      expect(pairConfig.pairAvailable, isTrue);
    });

    test('la página tiene que ser HTTPS y sin parámetros', () {
      for (final bad in [
        'http://rensi.example/vincular/',
        'rensi.example/vincular/',
        'https://rensi.example/vincular/?c=1',
        'https://rensi.example/vincular/#c=1',
        'https://u:p@rensi.example/vincular/',
        'https:///vincular/',
        ' ',
      ]) {
        expect(page(bad).pairAvailable, isFalse, reason: bad);
      }
      expect(page(' $pairPage ').pairAvailable, isTrue);
    });

    test('con la página basta el cliente de TV para ofrecer los vídeos', () {
      expect(page(pairPage).libraryAvailable, isTrue);
      expect(page('').libraryAvailable, isFalse);
    });

    test('el QR lleva solo el código de usuario y el idioma, en el fragmento',
        () {
      final url = pairConfig.pairUrl(userCode: 'ABCD-EFGH', language: 'es')!;
      expect('$url', '$pairPage#c=ABCD-EFGH&l=es');
      expect(url.hasQuery, isFalse, reason: 'nada llega al servidor');
      expect('${pairConfig.pairUrl(language: 'es')}', '$pairPage#l=es');
      expect('${pairConfig.pairUrl()}', pairPage);
      // Un idioma raro no se cuela en la dirección.
      expect('${pairConfig.pairUrl(language: 'es&x=1')}', pairPage);
      expect('${pairConfig.pairUrl(userCode: 'A B&c')}', '$pairPage#c=A+B%26c');
    });

    test('QA y cliente propio conservan la página', () {
      expect(
          pairConfig.withQaBases(drive: 'http://x', oauth: '').pairAvailable,
          isTrue);
      expect(
          pairConfig
              .withDesktopClient(const DriveOAuthClient(id: 'mio'))
              .linkPage,
          pairPage);
    });
  });

  test('la dirección de Google lleva el código puesto', () async {
    final code = await auth.requestDeviceCode();
    expect(code.verificationUrl, 'https://www.google.com/device');
    expect(code.verificationUrlComplete,
        'https://www.google.com/device?user_code=${code.userCode}');
    final odd = DriveDeviceCode(
      deviceCode: 'd',
      userCode: 'AB CD',
      verificationUrl: 'google.com/device',
      expiresAt: clock,
      interval: Duration.zero,
    );
    expect(odd.verificationUrlComplete, 'google.com/device',
        reason: 'una dirección que no se entiende se deja como viene');
  });

  group('flujo de dispositivo para los vídeos', () {
    /// Lanza la espera y apunta cómo acaba.
    ({List<DriveTokens> ok, List<DriveError> errors}) wait(
      FakeAsync async, {
      DriveCancelToken? cancel,
    }) {
      final ok = <DriveTokens>[];
      final errors = <DriveError>[];
      auth.requestDeviceCode().then((c) => auth
          .waitForDevice(c, cancel: cancel, grant: DriveGrant.library)
          .then(ok.add,
              onError: (Object e) => errors.add((e as DriveException).error)));
      async.flushMicrotasks();
      return (ok: ok, errors: errors);
    }

    test('pendiente → aceptado: queda como permiso de vídeos, del cliente de TV',
        () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        final r = wait(async);
        async.elapse(const Duration(seconds: 10));
        expect(r.ok, isEmpty);
        expect(drive.devicePolls, hasLength(10));
        drive.approveDevices();
        async.elapse(const Duration(seconds: 1));
        final t = r.ok.single;
        expect(t.viaDevice, isTrue);
        expect(t.canReadLibrary, isTrue);
        expect(t.canReadAll, isFalse);
        DriveTokens? stored, backup;
        const DriveTokenStore().read(DriveGrant.library).then((v) => stored = v);
        const DriveTokenStore().read(DriveGrant.backup).then((v) => backup = v);
        async.flushMicrotasks();
        expect(stored!.viaDevice, isTrue, reason: 'sobrevive al reinicio');
        expect(stored!.refreshToken, t.refreshToken);
        expect(backup, isNull, reason: 'la copia es otro permiso');
        // No se sigue preguntando después.
        final polls = drive.devicePolls.length;
        async.elapse(const Duration(minutes: 1));
        expect(drive.devicePolls, hasLength(polls));
      });
    });

    test('lento: cada slow_down alarga 5 s la espera', () {
      fakeAsync((async) {
        final start = clock;
        drive.now = () => start.add(async.elapsed);
        drive.slowDowns = 2;
        final r = wait(async);
        drive.approveDevices();
        async.elapse(const Duration(seconds: 30));
        expect(r.ok, hasLength(1));
        expect([for (final p in drive.devicePolls) p.difference(start).inSeconds],
            [1, 7, 18]);
      });
    });

    test('denegado', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        final r = wait(async);
        drive.denyDevices();
        async.elapse(const Duration(seconds: 2));
        expect(r.errors, [DriveError.denied]);
        expect(r.ok, isEmpty);
      });
    });

    test('caducado: lo dice Google o lo dice el reloj', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        final google = wait(async);
        drive.expireDevices();
        async.elapse(const Duration(seconds: 2));
        expect(google.errors, [DriveError.codeExpired]);

        final local = wait(async);
        final before = drive.devicePolls.length;
        async.elapse(const Duration(minutes: 31));
        expect(local.errors, [DriveError.codeExpired]);
        // 1800 s a un sondeo por segundo: el último ya no se manda.
        expect(drive.devicePolls.length - before, 1799);
      });
    });

    test('cancelar corta la espera sin más sondeos', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        final cancel = DriveCancelToken();
        final r = wait(async, cancel: cancel);
        async.elapse(const Duration(seconds: 3));
        cancel.cancel();
        async.flushMicrotasks();
        expect(r.errors, [DriveError.cancelled]);
        final polls = drive.devicePolls.length;
        drive.approveDevices();
        async.elapse(const Duration(minutes: 1));
        expect(drive.devicePolls, hasLength(polls));
        expect(r.ok, isEmpty);
      });
    });

    test('aceptar sin la casilla de Drive no vincula', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        drive.deviceWithoutDrive = true;
        final r = wait(async);
        drive.approveDevices();
        async.elapse(const Duration(seconds: 2));
        expect(r.errors, [DriveError.missingScope]);
        DriveTokens? stored;
        auth.tokens(DriveGrant.library).then((v) => stored = v);
        async.flushMicrotasks();
        expect(stored, isNull);
      });
    });

    test('un corte de red no aborta', () {
      fakeAsync((async) {
        drive.now = () => clock.add(async.elapsed);
        drive.failures.add(('/token', FakeResponse(0, const [])));
        final r = wait(async);
        drive.approveDevices();
        async.elapse(const Duration(seconds: 3));
        expect(r.ok, hasLength(1));
      });
    });
  });

  group('la página: publicada y configurada', () {
    final page = Uri.parse(pairPage);
    test('responde y trae el cliente web', () async {
      expect(await DrivePairScreen.pageReady(fakeHttp(drive), page), isTrue);
    });
    test('sin publicar (404) no vale', () async {
      fakePageConfig = null;
      expect(await DrivePairScreen.pageReady(fakeHttp(drive), page), isFalse);
    });
    test('publicada con el config.js vacío del repositorio no vale', () async {
      fakePageConfig = fakePageEmpty;
      expect(await DrivePairScreen.pageReady(fakeHttp(drive), page), isFalse);
      // El que va en el repositorio, tal cual.
      fakePageConfig = File('docs/vincular/config.js').readAsStringSync();
      expect(await DrivePairScreen.pageReady(fakeHttp(drive), page), isFalse);
    });
    test('solo se piden la página y su config.js, sin datos', () async {
      final asked = <http.BaseRequest>[];
      final client = MockClient((r) async {
        asked.add(r);
        return http.Response(fakePageReady, 200);
      });
      await DrivePairScreen.pageReady(client, page);
      expect([for (final r in asked) '${r.method} ${r.url}'],
          ['GET $pairPage', 'GET ${pairPage}config.js']);
      for (final r in asked) {
        expect(r.headers.keys.map((k) => k.toLowerCase()),
            isNot(contains('authorization')));
      }
    });
    test('un corte de red no es «no disponible»: lanza', () async {
      final client = MockClient((_) async => throw const SocketException('x'));
      await expectLater(
          DrivePairScreen.pageReady(client, page), throwsA(anything));
    });
  });

  group('renovación', () {
    /// Con qué cliente se pidió cada renovación.
    late List<String> clients;
    setUp(() {
      clients = [];
      final real = fakeHttp(drive);
      auth = fakeAuth(drive, config: pairConfig,
          client: MockClient((r) async {
        if (r.url.path == '/token' &&
            r.bodyFields['grant_type'] == 'refresh_token') {
          clients.add(r.bodyFields['client_id']!);
        }
        final s = await real.send(http.Request(r.method, r.url)
          ..headers.addAll(r.headers)
          ..bodyBytes = r.bodyBytes);
        return http.Response.fromStream(s);
      }));
    });

    test('el permiso nacido del código se renueva con el cliente de TV',
        () async {
      await connect(drive, auth, DriveGrant.library);
      final t = (await auth.tokens(DriveGrant.library))!;
      await auth.save(DriveGrant.library, t.copyWith(viaDevice: true));
      clock = clock.add(const Duration(hours: 2));
      final next = await auth.accessToken(DriveGrant.library);
      expect(next, isNot(t.accessToken));
      expect(clients, ['tv']);
      expect((await auth.tokens(DriveGrant.library))!.viaDevice, isTrue,
          reason: 'renovar no olvida de qué cliente es');
    });

    test('el del camino anterior sigue con el de escritorio', () async {
      await connect(drive, auth, DriveGrant.library);
      clock = clock.add(const Duration(hours: 2));
      await auth.accessToken(DriveGrant.library);
      expect(clients, ['desk']);
    });

    test('los permisos guardados antes de esta versión se leen igual', () {
      final old = DriveTokens.tryParse(jsonDecode(
          '{"access":"a","refresh":"r","expires":"2027-01-01T00:00:00Z",'
          '"scopes":["https://www.googleapis.com/auth/drive.file"]}'))!;
      expect(old.viaDevice, isFalse);
      expect(old.toJson().containsKey('device'), isFalse);
      expect(
          DriveTokens.tryParse(old.copyWith(viaDevice: true).toJson())!
              .viaDevice,
          isTrue);
    });
  });

  group('selector de la página', () {
    late DriveClient client;

    Future<void> link() async {
      final code = await auth.requestDeviceCode();
      drive.approveDevices();
      await auth.waitForDevice(code, grant: DriveGrant.library);
    }

    setUp(() async {
      drive
        ..addFolder('pelis', 'Películas')
        ..addFolder('accion', 'Acción', parent: 'pelis');
      void v(String id, String name, String parent) => drive.add(FakeFile(
          id: id, name: name, parents: [parent], bytes: List.filled(2000, 0)));
      v('a1', 'Night Harbor (2019).mkv', 'accion');
      v('a1s', 'Night Harbor (2019).es.srt', 'accion');
      v('p1', 'Ocean Drive (2004).mkv', 'pelis');
      v('p2', 'Quiet River (2011).mp4', 'pelis');
      client = DriveClient(
          auth: auth, grant: DriveGrant.library, retryDelay: Duration.zero);
    });

    Future<List<String>> seen() async =>
        [for (final f in await client.listAll('trashed = false')) f.id]..sort();

    test('recién vinculada la tele no ve nada', () async {
      await link();
      expect(await seen(), isEmpty);
    });

    test('archivos: lo marcado en la página lo ve el permiso de la tele',
        () async {
      await link();
      final picked = drive.webPick(['p1', 'a1', 'a1s']);
      expect([for (final d in picked) d['type']], ['video', 'video', 'video']);
      expect(await seen(), ['a1', 'a1s', 'p1']);
      expect((await client.get('p1')).isVideo, isTrue);
      // Elegir más después se suma.
      drive.webPick(['p2']);
      expect(await seen(), ['a1', 'a1s', 'p1', 'p2']);
    });

    test('da igual el orden: elegir antes de vincular también vale', () async {
      drive.webPick(['p1']);
      await link();
      expect(await seen(), ['p1']);
    });

    test('carpeta: se concede la carpeta, no lo que hay dentro', () async {
      await link();
      expect(drive.webPick(['pelis']).single['type'], 'folder');
      expect(await seen(), ['pelis']);
      expect(await client.listChildren('pelis'), isEmpty);
      await expectLater(
          client.get('p1'),
          throwsA(isA<DriveException>()
              .having((e) => e.error, 'error', DriveError.notFound)));
    });

    test('la biblioteca enseña los vídeos y apunta la carpeta que no abre',
        () async {
      await link();
      drive.webPick(['pelis', 'a1', 'a1s']);
      final library = DriveLibrary(
        auth: auth,
        store: MemoryIndexStore(),
        retryDelay: Duration.zero,
        tmdbDelay: Duration.zero,
        tmdb: (t, {year, required mediaType}) async =>
            throw const TmdbException(TmdbFailure.noKey, ''),
      );
      await library.load();
      await library.setFolders(const [DriveFolderRef.picked]);
      await library.reindex();
      expect([for (final v in library.videos) v.id], ['a1']);
      expect([for (final f in library.pickedFolders) f.id], ['pelis']);
    });
  });
}
