import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/update/app_version.dart';
import 'package:rensi_iptv/update/update_controller.dart';
import 'package:rensi_iptv/update/update_hosts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_releases.dart';

/// Una versión de prueba firmada no debe ofrecerse a las instalaciones reales.
/// Reglas de nombre y número en `docs/CI.md`, «Versión firmada de prueba».
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeReleases fake;
  late FakeSystem system;
  late Directory dir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fake = FakeReleases()..add('v2.23.0');
    system = FakeSystem();
    dir = Directory.systemTemp.createTempSync('rensi_entrega');
  });
  tearDown(() {
    system.dispose();
    dir.deleteSync(recursive: true);
  });

  UpdateController real(String version, int code) => UpdateController(
    client: fake.client,
    directory: () async => Directory('${dir.path}/u'),
    installed: () async => InstalledApp(
      packageName: 'info.breisner.rensi.iptv',
      version: AppVersion.tryParse(version)!,
      versionCode: code,
    ),
    feed: '',
    supported: true,
  );

  /// Lo que ofrece a la app real, a mano y en la comprobación periódica.
  Future<String?> ofrecida(String version, int code) async {
    final periodica = real(version, code);
    final aviso = await periodica.checkIfDue();
    final aMano = real(version, code);
    await aMano.check();
    expect(aviso, aMano.hasUpdate);
    expect(periodica.release?.tag, aMano.release?.tag);
    return aMano.release?.tag;
  }

  test('artefacto de Actions: ni se pregunta por él ni se aceptaría', () async {
    expect(await ofrecida('2.23.0', 1071), isNull);
    // Lo único que se consulta es la lista de versiones publicadas.
    expect(fake.requests, isNotEmpty);
    expect(fake.requests.map((r) => r.url.path).toSet(), {
      '/repos/breisnerlopez/rensi-iptv/releases',
    });
    const hosts = UpdateHosts.github();
    for (final u in [
      'https://github.com/breisnerlopez/rensi-iptv/actions/runs/1/artifacts/2',
      'https://api.github.com/repos/breisnerlopez/rensi-iptv/actions/artifacts/2/zip',
    ]) {
      expect(hosts.allowsAsset(Uri.parse(u)), isFalse, reason: u);
    }
  });

  test('etiqueta que no es una versión: ningún canal la ofrece', () async {
    fake.add('prueba-20261231', prerelease: true);
    expect(await ofrecida('2.23.0', 1071), isNull);
    await UserPreferences.setUpdateChannel('beta', isQa: false);
    await UserPreferences.setUpdateLastCheck(DateTime(2020));
    expect(await ofrecida('2.23.0', 1071), isNull);
  });

  test('prerelease con nombre de versión: solo la ve el canal beta', () async {
    fake.add('v2.24.0-rc.1', prerelease: true);
    expect(await ofrecida('2.23.0', 1071), isNull);
    await UserPreferences.setUpdateChannel('beta', isQa: false);
    await UserPreferences.setUpdateLastCheck(DateTime(2020));
    expect(await ofrecida('2.23.0', 1071), 'v2.24.0-rc.1');
  });

  test(
    'quien instaló la prueba recibe la final, si la prueba lleva sufijo',
    () async {
      fake.add('v2.24.0');
      expect(await ofrecida('2.24.0-rc.1', 1072), 'v2.24.0');
      await UserPreferences.setUpdateLastCheck(DateTime(2020));
      await UserPreferences.setUpdateFound('');
      // Con el nombre de la final se quedaría en la prueba para siempre.
      expect(await ofrecida('2.24.0', 1072), isNull);
    },
  );

  test('el número de pubspec cabe en el código por procesador', () {
    final m = RegExp(
      r'^version: (\S+)\+(\d+)$',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(AppVersion.tryParse(m[1]!)!.isPrerelease, isFalse);
    expect(int.parse(m[2]!), inInclusiveRange(72, 999));
  });
}
