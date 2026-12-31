import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/update/app_version.dart';
import 'package:rensi_iptv/update/release_feed.dart';
import 'package:rensi_iptv/update/update_texts.dart';

import 'fake_releases.dart';

InstalledApp installed(String version, int code, {bool qa = false}) =>
    InstalledApp(
      packageName: 'info.breisner.rensi.iptv${qa ? '.qa' : ''}',
      version: AppVersion.tryParse(version)!,
      versionCode: code,
    );

void main() {
  test('estable: la más alta sin prereleases ni borradores', () async {
    final fake = FakeReleases()
      ..add('v2.23.0')
      ..add('v2.25.0-beta.1', prerelease: true)
      ..add('v2.26.0', draft: true)
      ..add('v2.24.1')
      ..add('v2.24.0');
    final feed = ReleaseFeed(client: fake.client());
    expect((await feed.latest(beta: false))!.tag, 'v2.24.1');
    expect((await feed.latest(beta: true))!.tag, 'v2.25.0-beta.1');
    // Una beta marcada por error como final sigue siendo beta.
    fake.add('v3.0.0-rc.1');
    expect((await feed.latest(beta: false))!.tag, 'v2.24.1');
  });

  test('pide sin credenciales a la API pública', () async {
    final fake = FakeReleases()..add('v2.24.0');
    await ReleaseFeed(client: fake.client()).latest(beta: false);
    final r = fake.requests.single;
    expect(
      '${r.url}',
      startsWith(
        'https://api.github.com/repos/breisnerlopez/rensi-iptv/releases',
      ),
    );
    expect(
      r.headers.keys.map((k) => k.toLowerCase()),
      isNot(contains('authorization')),
    );
  });

  test('a igual versión decide el número de compilación publicado', () async {
    final fake = FakeReleases()..add('v2.24.0', build: 75);
    final r = (await ReleaseFeed(client: fake.client()).latest(beta: false))!;
    expect(r.build, 75);
    expect(r.isNewerThan(installed('2.24.0', 1074)), isTrue);
    expect(r.isNewerThan(installed('2.24.0', 1075)), isFalse);
    expect(r.isNewerThan(installed('2.25.0', 1001)), isFalse);
    expect(r.withBuild(null).isNewerThan(installed('2.24.0', 1001)), isFalse);
    expect(
      r.withBuild(null).isNewerThan(installed('2.24.0-rc.1', 1001)),
      isTrue,
    );
  });

  test('APK según el procesador, por orden de preferencia', () async {
    final r = AppRelease.fromJson(
      (FakeReleases()..add('v2.24.0')).releases.first,
    )!;
    String? pick(List<String> abis) => r.apkFor(abis)?.name;
    expect(pick(['armeabi-v7a', 'armeabi']), contains('armeabi-v7a'));
    expect(pick(['arm64-v8a', 'armeabi-v7a']), contains('arm64-v8a'));
    // x86_64 no es x86.
    expect(pick(['x86']), isNull);
    expect(pick(['x86_64', 'x86']), contains('x86_64'));
    expect(pick([]), isNull);
    final universal = AppRelease(
      tag: r.tag,
      version: r.version,
      assets: [ReleaseAsset(name: 'rensi.apk', url: Uri(), size: 1)],
    );
    expect(universal.apkFor(['riscv64'])?.name, 'rensi.apk');
  });

  test('errores distinguibles', () async {
    Future<FeedError> fail(void Function(FakeReleases) set) async {
      final fake = FakeReleases();
      set(fake);
      try {
        await ReleaseFeed(client: fake.client()).latest(beta: false);
      } on FeedException catch (e) {
        return e.error;
      }
      return fail((_) {});
    }

    expect(await fail((f) => f.offline = true), FeedError.offline);
    expect(await fail((f) => f.status = 429), FeedError.rateLimited);
    expect(
      await fail(
        (f) => f
          ..status = 403
          ..responseHeaders = {'x-ratelimit-remaining': '0'},
      ),
      FeedError.rateLimited,
    );
    expect(await fail((f) => f.status = 403), FeedError.server);
    expect(await fail((f) => f.status = 500), FeedError.server);
  });

  test('las notas se leen sin Markdown ni plantilla de descargas', () {
    expect(
      plainReleaseNotes(
        '## 🎉 Rensi v2\r\n\r\nMejora **grande**.\n'
        '- Uno\n* [Dos](http://x)\n\n### 📥 Descargas\n- `a.apk`\n\n'
        '### 🔧 Instalación\n- pasos\n\n---\nRensi is a fork',
      ),
      '🎉 Rensi v2\n\nMejora grande.\n• Uno\n• Dos',
    );
  });

  // Contra la API real: RENSI_CONTRACT=1 flutter test test/update/release_feed_test.dart
  test('contrato con GitHub', () async {
    HttpOverrides.global = null;
    final r = (await ReleaseFeed().latest(beta: false))!;
    for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
      final apk = r.apkFor([abi])!;
      expect(apk.name, contains(abi));
      expect(apk.size, greaterThan(10 * 1000 * 1000));
      expect(apk.sha256, hasLength(64));
    }
  }, skip: Platform.environment['RENSI_CONTRACT'] == null);
}
