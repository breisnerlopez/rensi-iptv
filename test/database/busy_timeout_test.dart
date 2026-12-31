import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

/// Dos PROCESOS sobre el mismo archivo: uno lee, como el proveedor de Google TV,
/// mientras otro escribe con la configuración de la app.
void main() {
  late Directory dir;
  late String path;

  setUp(() {
    open.overrideFor(
        OperatingSystem.linux, () => DynamicLibrary.open('libsqlite3.so.0'));
    dir = Directory.systemTemp.createTempSync('rensi_busy');
    path = p.join(dir.path, 'rensi-iptv.sqlite');
    sqlite3.open(path)
      ..execute('CREATE TABLE t (x)')
      ..dispose();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// flutter_tester vive en `bin/cache/artifacts/engine/<so>/`.
  final dart = p.join(
      p.dirname(p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable)))),
      'dart-sdk', 'bin', 'dart');

  Future<String> writeWhileReading(String mode) async {
    final reader = sqlite3.open(path)
      ..execute('BEGIN')
      ..select('SELECT count(*) FROM t');
    final writer = await Process.start(dart, [
      '--packages=.dart_tool/package_config.json',
      'test/fixtures/busy_writer.dart',
      path,
      mode,
    ]);
    final out = writer.stdout.transform(utf8.decoder).join();
    final err = writer.stderr.transform(utf8.decoder).join();
    if (mode == 'app') {
      // Se suelta cuando el escritor ya está esperando: su diario existe.
      final journal = File('$path-journal');
      final limit = Stopwatch()..start();
      while (!journal.existsSync() && limit.elapsed.inSeconds < 60) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      reader.execute('COMMIT');
    }
    final result = (await out).trim();
    expect(await writer.exitCode, 0, reason: await err);
    reader.dispose();
    return result;
  }

  test('la escritura de la app espera a que termine la lectura', () async {
    expect(await writeWhileReading('app'), 'escrito');
  });

  test('sin esa configuración falla: SQLITE_BUSY', () async {
    expect(await writeWhileReading('sin'), 'error 5');
  });

  test('las dos formas de abrir la base la aplican', () {
    final source =
        File('lib/database/connection/native.dart').readAsStringSync();
    final opens = RegExp(r'=> NativeDatabase\(|createBackgroundConnection\(')
        .allMatches(source)
        .length;
    expect(opens, 2);
    expect('setup: configureConnection'.allMatches(source).length, opens);
  });
}
