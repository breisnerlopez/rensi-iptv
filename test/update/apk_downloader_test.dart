import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/update/apk_downloader.dart';
import 'package:rensi_iptv/update/release_feed.dart';

import 'fake_releases.dart';

void main() {
  late Directory dir;
  late FakeReleases fake;
  setUp(() {
    dir = Directory(
      '${Directory.systemTemp.createTempSync('rensi_apk').path}/u',
    );
    fake = FakeReleases()..add('v2.24.0');
  });

  ReleaseAsset asset() =>
      AppRelease.fromJson(fake.releases.first)!.apkFor(['armeabi-v7a'])!;
  ApkDownloader downloader({int free = 1 << 40}) => ApkDownloader(
    dir: dir,
    client: fake.client(),
    freeBytes: (_) async => free,
  );

  Matcher failsWith(DownloadFailure f) =>
      throwsA(isA<DownloadException>().having((e) => e.failure, 'failure', f));

  test('baja, avisa del avance y comprueba', () async {
    final seen = <int>[];
    final file = await downloader().download(
      asset(),
      onProgress: (r, t) => seen.add(r * 100 ~/ t),
    );
    expect(file.readAsBytesSync(), fake.apk);
    expect(seen.first, 0);
    expect(seen.last, 100);
    // Otra vez no vuelve a bajarlo.
    fake.requests.clear();
    await downloader().download(asset());
    expect(fake.requests, isEmpty);
  });

  test('un corte se reanuda desde donde iba', () async {
    fake.cuts.addAll([100000, 50000]);
    final file = await downloader().download(asset());
    expect(file.readAsBytesSync(), fake.apk);
    expect(fake.requests.map((r) => r.headers['Range']), [
      null,
      'bytes=100000-',
      'bytes=150000-',
    ]);
  });

  test('sin red acaba fallando, y la siguiente vez sigue', () async {
    fake.cuts.addAll([100000, 0, 0, 0, 0]);
    await expectLater(
      downloader().download(asset()),
      failsWith(DownloadFailure.network),
    );
    fake
      ..cuts.clear()
      ..requests.clear();
    final file = await downloader().download(asset());
    expect(fake.requests.single.headers['Range'], 'bytes=100000-');
    expect(file.readAsBytesSync(), fake.apk);
  });

  test('servidor que no sabe reanudar: empieza de nuevo sin mezclar', () async {
    fake
      ..cuts.add(100000)
      ..ignoreRange = true;
    final file = await downloader().download(asset());
    expect(file.readAsBytesSync(), fake.apk);
  });

  test('sigue la redirección de GitHub y ninguna otra', () async {
    fake.redirect = 'https://release-assets.githubusercontent.com/x/a.apk';
    final file = await downloader().download(asset());
    expect(file.readAsBytesSync(), fake.apk);
    file.deleteSync();
    for (final bad in [
      'https://evil.example/a.apk',
      'http://release-assets.githubusercontent.com/a.apk',
    ]) {
      fake
        ..redirect = bad
        ..requests.clear();
      await expectLater(
        downloader().download(asset()),
        failsWith(DownloadFailure.network),
      );
      expect(fake.requests.map((r) => r.url.host).toSet(), {'github.com'});
    }
  });

  test('un archivo alterado se borra y no se entrega', () async {
    fake.releases.clear();
    fake.add('v2.24.0', digest: 'sha256:${'0' * 64}');
    await expectLater(
      downloader().download(asset()),
      failsWith(DownloadFailure.corrupt),
    );
    expect(dir.listSync(), isEmpty);
  });

  test('sin espacio ni siquiera empieza', () async {
    await expectLater(
      downloader(free: 1000).download(asset()),
      failsWith(DownloadFailure.noSpace),
    );
    expect(fake.requests, isEmpty);
  });

  test('cancelar conserva lo bajado', () async {
    final d = downloader();
    await expectLater(
      d.download(
        asset(),
        onProgress: (r, _) {
          if (r >= 100000) d.cancel();
        },
      ),
      throwsA(isA<DownloadCancelled>()),
    );
    expect(
      File('${d.fileFor(asset()).path}.part').lengthSync(),
      greaterThanOrEqualTo(100000),
    );
  });

  test('borra los restos de otras versiones', () async {
    dir.createSync(recursive: true);
    File('${dir.path}/vieja.apk').writeAsStringSync('x');
    await downloader().download(asset());
    expect(dir.listSync(), hasLength(1));
  });
}
