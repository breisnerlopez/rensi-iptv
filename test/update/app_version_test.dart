import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/update/app_version.dart';

AppVersion v(String s) => AppVersion.tryParse(s)!;

void main() {
  test('orden de versiones', () {
    final ordered = [
      '2.9.0', '2.23.0', '2.23.1', '2.24.0-beta.2', '2.24.0-beta.10',
      '2.24.0-rc.1', '2.24.0', '3.0.0-1', '3.0.0-alpha', '3.0.0-alpha.1',
      '3.0.0', '10.0.0', //
    ];
    for (var i = 0; i + 1 < ordered.length; i++) {
      expect(
        v(ordered[i + 1]) > v(ordered[i]),
        isTrue,
        reason: '${ordered[i + 1]} > ${ordered[i]}',
      );
      expect(v(ordered[i]) > v(ordered[i + 1]), isFalse);
    }
  });

  test('formas equivalentes', () {
    expect(v('v2.24.0'), v('2.24.0'));
    expect(v('2.24'), v('2.24.0'));
    expect(v('2.24.0+71'), v('2.24.0'));
    expect(v('2.24.0-qa'), v('2.24.0'));
    expect(v('2.24.0-beta.1-qa'), v('2.24.0-beta.1'));
    expect(v('2.24.0-qa').isPrerelease, isFalse);
  });

  test('lo que no es una versión', () {
    for (final s in ['', 'latest', 'v2', '2.x.0', 'nightly-2026', '1.2.3.4']) {
      expect(AppVersion.tryParse(s), isNull, reason: s);
    }
  });

  test('número de compilación con APK por procesador y en la variante QA', () {
    InstalledApp app(String package, int code) => InstalledApp(
      packageName: package,
      version: v('2.23.0'),
      versionCode: code,
    );
    expect(app('info.breisner.rensi.iptv', 1071).build, 71);
    expect(app('info.breisner.rensi.iptv', 2071).build, 71);
    expect(app('info.breisner.rensi.iptv', 71).build, 71);
    expect(app('info.breisner.rensi.iptv.qa', 260123001).build, 260123001);
  });
}
