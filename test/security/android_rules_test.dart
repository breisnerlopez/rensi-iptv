import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String path) => File('android/app/$path').readAsStringSync();

  test(
    'los datos no salen por la copia de Android ni al estrenar teléfono',
    () {
      final manifest = read('src/main/AndroidManifest.xml');
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      final rules = read(
        'src/main/res/xml/data_extraction_rules.xml',
      ).replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
      expect(rules, isNot(contains('<include')));
      for (final way in ['cloud-backup', 'device-transfer']) {
        final block = RegExp(
          '<$way>([\\s\\S]*?)</$way>',
        ).firstMatch(rules)![1]!;
        final excluded = RegExp(
          r'<exclude domain="(\w+)" path="\." />',
        ).allMatches(block).map((m) => m[1]);
        expect(excluded, {
          'root', 'file', 'database', 'sharedpref', 'external', 'device_root',
          'device_file', 'device_database', 'device_sharedpref', //
        }, reason: way);
      }
    },
  );

  test('las reglas nombran clases que existen', () {
    final rules = read('proguard-rules.pro');
    const native = 'info.breisner.rensi.iptv.videoplane.MpvNativo';
    expect(rules, contains('-keep class $native { *; }'));
    expect(
      File(
        'android/app/src/main/kotlin/${native.replaceAll('.', '/')}.kt',
      ).readAsStringSync(),
      contains('object MpvNativo'),
    );
    // El nombre que busca el C es el de la clase: van juntos.
    expect(
      read('src/main/cpp/rensi_mpv.c'),
      contains('Java_${native.replaceAll('.', '_')}_'),
    );
    for (final package in ['mediakitandroidhelper', 'media_kit_video']) {
      expect(
        rules,
        contains('-keep class com.alexmercerind.$package.** { *; }'),
      );
    }
  });
}
