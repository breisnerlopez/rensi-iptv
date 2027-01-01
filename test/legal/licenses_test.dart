import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/legal/rensi_licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cada componente trae sus textos completos en la app', () async {
    for (final c in legalComponents) {
      expect(c.source, startsWith('https://'));
      for (final t in c.texts) {
        expect((await rootBundle.loadString(t)).length, greaterThan(500),
            reason: '${c.name}: $t');
      }
    }
  });

  test('el registro de Flutter los recibe, Rensi primero', () async {
    registerRensiLicenses();
    registerRensiLicenses();
    final all = await loadLicenses(() async* {
      yield const LicenseEntryWithLineBreaks(['zeta'], 'z');
      yield* LicenseRegistry.licenses;
      yield const LicenseEntryWithLineBreaks(['rensi_iptv'], 'MIT');
    }());
    final names = all.map((p) => p.name).toList();
    expect(names.first, 'Rensi IPTV');
    expect(names.sublist(1, 1 + legalComponents.length),
        legalComponents.map((c) => c.name));
    expect(names.last, 'zeta');
    // Registrar dos veces no duplica.
    final mpv = all.firstWhere((p) => p.name.startsWith('mpv'));
    expect(mpv.entries, hasLength(1));
    final text = mpv.entries.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('78d43740f52db817d98bcf24fb30a76ab6fa13ff'));
    expect(text, contains('GNU LESSER GENERAL PUBLIC LICENSE'));
  });

  test('LICENSE conserva al autor original y NOTICE cita todo', () {
    final license = File('LICENSE').readAsStringSync();
    expect(license, contains('Copyright (c) 2025 Another IPTV Player'));
    expect(license, contains('https://github.com/bsogulcan/another-iptv-player'));
    expect(license, contains('Copyright (c) 2026'));
    final notice = File('NOTICE').readAsStringSync();
    expect(notice, contains('https://github.com/bsogulcan/another-iptv-player'));
    for (final c in legalComponents) {
      expect(notice, contains(c.name));
      expect(notice, contains(c.version));
      expect(notice, contains(c.license));
      expect(notice, contains(c.source));
    }
    for (final f in ['README.md', 'README.en.md']) {
      expect(File(f).readAsStringSync(),
          contains('https://github.com/bsogulcan/another-iptv-player'));
    }
  });

  test('la versión de libmpv citada es la que se empaqueta', () {
    // Dónde está cada paquete, según `pub get`.
    final config = File('.dart_tool/package_config.json').readAsStringSync();
    final root = RegExp(
            r'"name": "media_kit_libs_android_video",\s*"rootUri": "([^"]+)"')
        .firstMatch(config)![1]!;
    final gradle = File.fromUri(
            Uri.file('${Directory.current.path}/.dart_tool/')
                .resolve('$root/android/build.gradle'))
        .readAsStringSync();
    final urls = RegExp(r'libmpv-android-video-build/releases/download/'
            r'(v[\d.]+)/(\w+)-')
        .allMatches(gradle);
    expect(urls, isNotEmpty);
    for (final m in urls) {
      expect(libmpvBuildScripts, endsWith('/${m[1]}'),
          reason: 'revisar lib/legal/rensi_licenses.dart y NOTICE');
      // La variante «encoders-gpl» obligaría a distribuir el APK bajo GPL.
      expect(m[2], 'default');
    }
  });

  test('la libmpv propia dice qué cambia y con qué se rehace', () {
    final notice = File('NOTICE').readAsStringSync();
    for (final f in ['ffmpeg.txt', 'compilar.sh', 'fuentes.sh']) {
      expect(File('tool/motor/$f').existsSync(), isTrue);
      expect(notice, contains(f));
    }
    for (final f in Directory('tool/motor/parches').listSync()) {
      expect(notice, contains('parches/${f.uri.pathSegments.last}'));
    }
    for (final f in Directory('tool/motor/ffmpeg').listSync()) {
      expect(notice, contains('ffmpeg/${f.uri.pathSegments.last}'));
    }
    // Una suma por arquitectura que lleva el motor propio (solo la de 32 bits):
    // Gradle no acepta otra cosa.
    expect(
        File('tool/motor/sumas.txt')
            .readAsLinesSync()
            .map((l) => RegExp(r'^[0-9a-f]{64}  rensi-(.+)\.jar$').firstMatch(l)![1]),
        ['armeabi-v7a']);
    expect(File('android/app/build.gradle.kts').readAsStringSync(),
        contains('listOf("armeabi-v7a").forEach'));
  });

  test('la biblioteca de desugaring citada es la que se compila', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final deps =
        RegExp(r'coreLibraryDesugaring\("([^"]+)"\)').allMatches(gradle);
    final cited =
        legalComponents.firstWhere((c) => c.name.startsWith('desugar'));
    expect(deps.map((m) => m[1]),
        ['com.android.tools:desugar_jdk_libs:${cited.version}'],
        reason: 'revisar lib/legal/rensi_licenses.dart y NOTICE, enlace incluido');
  });
}
