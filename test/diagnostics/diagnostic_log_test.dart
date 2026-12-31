import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('rensi_log'));
  tearDown(() => dir.deleteSync(recursive: true));

  int onDisk() => dir.listSync().whereType<File>().fold(
    0,
    (sum, f) => sum + f.lengthSync(),
  );

  test('en memoria quedan solo las últimas entradas, en orden', () {
    final log = DiagnosticLog(memoryLimit: 3);
    for (var i = 0; i < 5; i++) {
      log.info('t', 'm$i');
    }
    expect(log.entries.map((e) => e.message), ['m2', 'm3', 'm4']);
  });

  test('en disco no pasa del límite y conserva lo más reciente', () {
    final log = DiagnosticLog(diskLimit: 8000)..attach(dir);
    for (var i = 0; i < 400; i++) {
      log.error('t', 'mensaje número $i');
    }
    log.detach();
    expect(onDisk(), lessThanOrEqualTo(8000));
    expect(onDisk(), greaterThan(3000));
    final again = DiagnosticLog(diskLimit: 8000)..attach(dir);
    expect(again.entries.last.message, 'mensaje número 399');
    again.detach();
  });

  test('un error queda en disco al instante; una línea cortada se ignora', () {
    final log = DiagnosticLog()..attach(dir);
    log.error('dart', 'se cae', StackTrace.fromString('#0 main'));
    // Sin detach: como si el proceso muriera aquí, a mitad de otra línea.
    File(
      '${dir.path}/registro.0.jsonl',
    ).writeAsStringSync('{"t":1,"l":3', mode: FileMode.append);
    final next = DiagnosticLog()..attach(dir);
    expect(next.entries.single.message, 'se cae\n#0 main');
    expect(next.errors, hasLength(1));
    log.detach();
    next.detach();
  });

  test('una ráfaga del mismo error es una línea con su cuenta', () {
    final log = DiagnosticLog()..attach(dir);
    for (var i = 0; i < 300; i++) {
      log.error('player', 'Failed to open');
    }
    expect(log.entries, hasLength(1));
    // Uno distinto cierra la cuenta y queda detrás de ella.
    log.error('player', 'otro');
    expect(log.entries.map((e) => e.message), [
      'Failed to open',
      contains('299'),
      'otro',
    ]);
    log.detach();
    final again = DiagnosticLog()..attach(dir);
    expect(again.entries, hasLength(3));
    again.detach();
  });

  test('errores distintos seguidos no escriben en disco uno a uno', () {
    final log = DiagnosticLog()..attach(dir);
    for (var i = 0; i < 50; i++) {
      log.error('player', 'fallo $i');
    }
    final file = File('${dir.path}/registro.0.jsonl');
    expect(file.readAsLinesSync(), hasLength(1));
    log.flush();
    expect(file.readAsLinesSync(), hasLength(50));
    log.detach();
  });

  test('ni el archivo contiene credenciales', () {
    final log = DiagnosticLog()
      ..attach(dir)
      ..error('player', 'http://h.example/live/USUARIO1/CLAVE1/3.ts')
      ..detach();
    final text = File('${dir.path}/registro.0.jsonl').readAsStringSync();
    expect(text, isNot(contains('USUARIO1')));
    expect(text, isNot(contains('CLAVE1')));
    expect(text, isNot(contains('h.example')));
    expect(log.entries, hasLength(1));
  });

  test('borrar lo quita también del disco', () {
    final log = DiagnosticLog()
      ..attach(dir)
      ..error('a', 'b')
      ..clear();
    expect(log.entries, isEmpty);
    expect(onDisk(), 0);
    log.detach();
  });

  test('los errores sin manejar se apuntan una vez y siguen su camino', () {
    final flutterBefore = FlutterError.onError;
    final platformBefore = PlatformDispatcher.instance.onError;
    final printBefore = debugPrint;
    addTearDown(() {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
      debugPrint = printBefore;
    });
    final passed = <Object>[];
    FlutterError.onError = (d) => passed.add(d.exception);
    PlatformDispatcher.instance.onError = (e, _) {
      debugPrint('Uncaught: $e');
      passed.add(e);
      return true;
    };
    final printed = <String?>[];
    debugPrint = (m, {wrapWidth}) => printed.add(m);

    final log = DiagnosticLog();
    // Dos veces, como al salir del modo seguro: no debe duplicar entradas.
    DiagnosticsBoot.captureErrors(log);
    DiagnosticsBoot.captureErrors(log);
    FlutterError.onError!(FlutterErrorDetails(exception: 'uno'));
    expect(
      PlatformDispatcher.instance.onError!('dos', StackTrace.empty),
      isTrue,
    );
    debugPrint('tres');

    expect(log.errors.map((e) => e.message.split('\n').first), [
      startsWith('uno'),
      'dos',
    ]);
    expect(log.entries.last.message, 'tres');
    expect(passed, ['uno', 'dos']);
    expect(printed, ['Uncaught: dos', 'tres']);
  });
}
