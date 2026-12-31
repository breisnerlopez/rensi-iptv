import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/boot_guard.dart';

void main() {
  late File file;
  setUp(
    () => file = File(
      '${Directory.systemTemp.createTempSync('rensi_boot').path}/a/b.json',
    ),
  );

  BootGuard boot({String version = '1', bool deliberate = false}) =>
      BootGuard(file)
        ..load()
        ..begin(version: version, deliberate: deliberate);

  test('tres arranques fallidos seguidos llevan al modo seguro', () {
    expect(boot().failures, 0);
    expect(boot().failures, 1);
    expect(boot().shouldEnterSafeMode, isFalse);
    expect(boot().shouldEnterSafeMode, isTrue);
  });

  test('un arranque bueno, o salir a propósito, pone la cuenta a cero', () {
    boot();
    boot();
    boot().markHealthy();
    expect(boot().failures, 0);
    expect(boot().failures, 1);
    boot().markLeft();
    expect(boot().failures, 0);
  });

  test('un cierre forzado por el sistema o la persona no cuenta', () {
    boot();
    boot();
    expect(boot(deliberate: true).failures, 0);
  });

  test('una versión nueva empieza de cero', () {
    for (var i = 0; i < 3; i++) {
      boot();
    }
    expect(boot(version: '2').shouldEnterSafeMode, isFalse);
  });

  test('un archivo dañado no rompe nada, y la sal se conserva', () {
    final salt = boot().salt;
    expect(salt, isNotEmpty);
    expect(boot().salt, salt);
    file.writeAsStringSync('{"fail');
    expect(boot().failures, 0);
  });
}
