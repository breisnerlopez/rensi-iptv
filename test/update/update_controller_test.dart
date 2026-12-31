import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/update/app_version.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_releases.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeReleases fake;
  late FakeSystem system;
  late Directory dir;
  var now = DateTime(2026, 12, 31, 12);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fake = FakeReleases()..add('v2.24.0');
    system = FakeSystem();
    dir = Directory.systemTemp.createTempSync('rensi_up');
    now = DateTime(2026, 12, 31, 12);
  });
  tearDown(() => system.dispose());

  UpdateController make({
    String version = '2.23.0',
    int code = 1071,
    bool qa = false,
    String feed = '',
  }) => UpdateController(
    client: fake.client,
    directory: () async => Directory('${dir.path}/u'),
    installed: () async => InstalledApp(
      packageName: 'info.breisner.rensi.iptv${qa ? '.qa' : ''}',
      version: AppVersion.tryParse(version)!,
      versionCode: code,
    ),
    now: () => now,
    feed: feed,
    supported: true,
  );

  test('de encontrarla a tenerla instalando', () async {
    final u = make();
    final stages = <UpdateStage>[];
    u.addListener(() {
      if (stages.isEmpty || stages.last != u.stage) stages.add(u.stage);
    });
    await u.check();
    expect(u.stage, UpdateStage.available);
    expect(u.asset!.name, contains('armeabi-v7a'));
    await u.download();
    expect(u.stage, UpdateStage.ready);
    await u.install();
    expect(stages, [
      UpdateStage.checking,
      UpdateStage.available,
      UpdateStage.downloading,
      UpdateStage.verifying,
      UpdateStage.ready,
      UpdateStage.verifying,
      UpdateStage.installing,
    ]);
    expect(system.calls, contains('installApk'));
    // Cancelar en la pantalla del sistema la deja lista para otra vez.
    await system.installer('confirming');
    expect(u.stage, UpdateStage.installing);
    await system.installer('aborted');
    expect(u.stage, UpdateStage.ready);
  });

  test('al día', () async {
    final u = make(version: '2.24.0');
    await u.check();
    expect(u.stage, UpdateStage.upToDate);
    expect(u.hasUpdate, isFalse);
  });

  test('sin permiso para instalar lo pide y sigue sola al volver', () async {
    system.canInstall = false;
    final u = make();
    await u.check();
    await u.download();
    await u.install();
    expect(u.stage, UpdateStage.needsPermission);
    await u.onResumed();
    expect(u.stage, UpdateStage.needsPermission);
    expect(system.calls, isNot(contains('installApk')));
    system.canInstall = true;
    await u.onResumed();
    expect(u.stage, UpdateStage.installing);
  });

  test('un APK de otro autor o de otra app se borra', () async {
    for (final (key, problem) in [
      ('sameSignature', UpdateProblem.wrongSignature),
      ('samePackage', UpdateProblem.wrongApp),
      ('readable', UpdateProblem.corrupt),
    ]) {
      system.verify = {
        'readable': true, 'samePackage': true, 'sameSignature': true, //
        key: false,
      };
      final u = make();
      await u.check();
      await u.download();
      expect(u.problem, problem);
      expect(Directory('${dir.path}/u').listSync(), isEmpty);
      await u.install();
      expect(system.calls, isNot(contains('installApk')));
    }
  });

  test('lo que ya estaba en disco se comprueba antes de instalar', () async {
    // La app murió entre bajar el APK y comprobarlo.
    final first = make();
    await first.check();
    await first.download();
    system
      ..calls.clear()
      ..verify = {
        'readable': true, 'samePackage': false, 'sameSignature': false, //
      };
    final u = make();
    await u.check();
    expect(u.stage, UpdateStage.ready);
    await u.install();
    expect(u.problem, UpdateProblem.wrongApp);
    expect(system.calls, isNot(contains('installApk')));
    expect(Directory('${dir.path}/u').listSync(), isEmpty);
  });

  test('alterado en disco después de descargarlo', () async {
    final u = make();
    await u.check();
    await u.download();
    File(u.apkPath!).writeAsBytesSync(List.filled(fake.apk.length, 1));
    await u.install();
    expect(u.problem, UpdateProblem.corrupt);
    expect(system.calls, isNot(contains('installApk')));
  });

  test('sin una respuesta clara de Android no se instala', () async {
    for (final verify in <Map<String, Object?>?>[
      null,
      {},
      {'readable': true, 'samePackage': true, 'sameSignature': null},
    ]) {
      system.verify = verify;
      final u = make();
      await u.check();
      await u.download();
      expect(u.stage, UpdateStage.failed, reason: '$verify');
      await u.install();
      expect(system.calls, isNot(contains('installApk')));
    }
  });

  test('un APK de otro servidor ni se pide', () async {
    ((fake.releases.first['assets'] as List)[1]
            as Map)['browser_download_url'] =
        'http://evil.example/a.apk';
    final u = make();
    await u.check();
    await u.download();
    expect(fake.requests.map((r) => r.url.host).toSet(), {'api.github.com'});
    expect(u.stage, isNot(UpdateStage.ready));
  });

  test('una versión anterior se rechaza antes de bajar 40 MB', () async {
    final u = make(version: '2.25.0');
    await u.offer('v2.24.0');
    expect(u.problem, UpdateProblem.older);
    system.verify = {
      'readable': true, 'samePackage': true, 'sameSignature': true,
      'versionCode': 1070, 'installedVersionCode': 1071, //
    };
    final v = make();
    await v.check();
    await v.download();
    expect(v.problem, UpdateProblem.older);
  });

  test('Android mata la app al dar el permiso: se retoma', () async {
    system.canInstall = false;
    final before = make();
    await before.check();
    await before.download();
    await before.install();
    expect(before.stage, UpdateStage.needsPermission);

    system.canInstall = true;
    fake.offline = true;
    final u = make();
    expect(await u.recallInstall(), isTrue);
    await u.install();
    expect(u.stage, UpdateStage.installing);
    // Solo una vez, y no si pasó mucho tiempo.
    expect(await make().recallInstall(), isFalse);
  });

  test('el sistema la rechaza: se dice y se puede reintentar', () async {
    final u = make();
    await u.check();
    await u.download();
    await u.install();
    await system.installer('conflict', 'INSTALL_FAILED_UPDATE_INCOMPATIBLE');
    expect(u.problem, UpdateProblem.rejected);
    expect(u.problemDetail, contains('INCOMPATIBLE'));
    await u.retry();
    expect(u.stage, UpdateStage.installing);
  });

  test('el instalador no se abre', () async {
    system.installs = false;
    final u = make();
    await u.check();
    await u.download();
    await u.install();
    expect(u.problem, UpdateProblem.noInstaller);
  });

  test('ninguna versión para este procesador', () async {
    system.device = {
      'abis': ['riscv64'],
    };
    final u = make();
    await u.check();
    expect(u.problem, UpdateProblem.noApk);
  });

  group('comprobación periódica', () {
    test('una vez al día; un fallo no se enseña', () async {
      final u = make();
      fake.offline = true;
      expect(await u.checkIfDue(), isFalse);
      expect(u.stage, UpdateStage.idle);
      fake.offline = false;
      // Tras un fallo se espera una hora: la app se abre muchas veces.
      expect(await u.checkIfDue(), isFalse);
      now = now.add(const Duration(hours: 1));
      expect(await u.checkIfDue(), isTrue);
      final asked = fake.requests.length;
      now = now.add(const Duration(hours: 23));
      await u.checkIfDue();
      expect(fake.requests.length, asked);
      now = now.add(const Duration(hours: 2));
      await u.checkIfDue();
      expect(fake.requests.length, greaterThan(asked));
    });

    test('el aviso sobrevive a un reinicio, sin red', () async {
      expect(await make().checkIfDue(), isTrue);
      now = now.add(const Duration(hours: 2));
      fake.offline = true;
      final u = make();
      expect(await u.checkIfDue(), isTrue);
      expect(u.release!.tag, 'v2.24.0');
      expect(await u.checkIfDue(), isFalse, reason: 'una vez por arranque');
      await u.skip();
      expect(await make().checkIfDue(), isFalse);
      // Y no se ofrece la que ya está instalada.
      expect(await make(version: '2.24.0').checkIfDue(), isFalse);
    });

    test(
      'publicada sin compilar: se ofrece la anterior y se mira en una hora',
      () async {
        fake.add('v2.25.0', abis: []);
        final u = make(version: '2.24.0');
        expect(await u.checkIfDue(), isFalse);
        fake.releases.clear();
        fake.add('v2.25.0');
        now = now.add(const Duration(hours: 1));
        expect(await u.checkIfDue(), isTrue);
        expect(u.release!.tag, 'v2.25.0');
        fake.add('v2.26.0', abis: []);
        final manual = make();
        await manual.check();
        expect(manual.release!.tag, 'v2.25.0');
      },
    );

    test('desactivada no usa la red', () async {
      await UserPreferences.setUpdateCheck('never');
      expect(await make().checkIfDue(), isFalse);
      expect(fake.requests, isEmpty);
    });

    test('un reloj que estaba adelantado no la bloquea', () async {
      await UserPreferences.setUpdateLastCheck(
        now.add(const Duration(days: 400)),
      );
      expect(await make().checkIfDue(), isTrue);
    });

    test(
      'una versión omitida no se vuelve a avisar; la siguiente, sí',
      () async {
        final u = make();
        await u.checkIfDue();
        await u.skip();
        expect(u.hasUpdate, isFalse);
        now = now.add(const Duration(days: 2));
        expect(await u.checkIfDue(), isFalse);
        // A mano se sigue ofreciendo.
        await u.check();
        expect(u.stage, UpdateStage.available);
        await u.skip();
        fake.add('v2.25.0');
        now = now.add(const Duration(days: 2));
        expect(await u.checkIfDue(), isTrue);
        expect(u.release!.tag, 'v2.25.0');
      },
    );
  });

  group('variante QA', () {
    test('sin fuente simulada está desactivada', () async {
      final u = make(qa: true);
      await u.check();
      expect(u.problem, UpdateProblem.unavailable);
      expect(fake.requests, isEmpty);
    });

    test('con fuente simulada compara el código de versión entero', () async {
      fake.releases.clear();
      fake.add('v2.24.0', build: 260123002);
      const feed = 'http://127.0.0.1:8799/releases-falsas';
      final u = make(
        version: '2.24.0-qa',
        code: 260123001,
        qa: true,
        feed: feed,
      );
      await u.check();
      expect(u.stage, UpdateStage.available);
      expect('${fake.requests.first.url}', startsWith('$feed/releases?'));
    });

    test('su canal beta no contagia a la app real', () async {
      await UserPreferences.setUpdateChannel('beta', isQa: true);
      final copy = await UserPreferences.exportSettings();
      SharedPreferences.setMockInitialValues({});
      await UserPreferences.importSettings(copy);
      expect(await UserPreferences.getUpdateChannel(isQa: false), 'stable');
      expect(await UserPreferences.getUpdateChannel(isQa: true), 'beta');
    });
  });

  test('enlace a una versión concreta, aunque no sea más nueva', () async {
    final u = make(version: '2.24.0');
    await u.offer('v2.24.0');
    expect(u.stage, UpdateStage.available);
    await u.offer('../../otro/repo');
    expect(u.release!.tag, 'v2.24.0');
    expect(fake.requests.where((r) => '${r.url}'.contains('otro')), isEmpty);
  });

  test('«Novedades» solo tras cambiar de versión, y borra el APK', () async {
    expect(await make().consumeJustUpdated(), isFalse);
    expect(await make().consumeJustUpdated(), isFalse);
    Directory('${dir.path}/u').createSync();
    final u = make(version: '2.24.0', code: 1072);
    expect(await u.consumeJustUpdated(), isTrue);
    expect(u.justUpdated, isTrue);
    expect(Directory('${dir.path}/u').existsSync(), isFalse);
    expect(
      await make(version: '2.24.0', code: 1072).consumeJustUpdated(),
      isFalse,
    );
  });
}
