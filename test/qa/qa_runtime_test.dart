import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_bridge.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/qa/qa_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  void mock(Object? Function(MethodCall) handler) =>
      messenger.setMockMethodCallHandler(QaBridge.channel, (call) async {
        calls.add(call);
        return handler(call);
      });

  setUp(() {
    calls.clear();
    QaBridge.instance.resetForTest();
  });
  tearDown(() => messenger.setMockMethodCallHandler(QaBridge.channel, null));

  test('sin RENSI_QA (como en la app real) no llega a tocar el puente', () async {
    expect(kRensiQa, isFalse);
    mock((_) => {'pkg': 'info.breisner.rensi.iptv.qa'});
    await QaRuntime.instance.start();
    expect(calls, isEmpty);
  });

  test('en un paquete que no es .qa queda inerte y no emite balizas', () async {
    mock((_) => {'pkg': 'info.breisner.rensi.iptv'});
    expect(await QaBridge.instance.connect(), isNull);
    QaBridge.instance.beacon('READY');
    expect(calls.map((c) => c.method), ['info']);
  });

  test('sin puente nativo se rinde', () async {
    expect(
      await QaBridge.instance.connect(attempts: 2, every: Duration.zero),
      isNull,
    );
  });

  test('en .qa conecta, y las balizas salen sin credenciales', () async {
    mock((_) => {'pkg': 'info.breisner.rensi.iptv.qa'});
    expect(await QaBridge.instance.connect(), isNotNull);
    QaBridge.instance.beacon('PLAYER', {
      'state': 'error',
      'url': 'http://h/movie/usuario/clave/1.mp4',
      'vacio': null,
    });
    final line = calls.last.arguments as String;
    expect(line, startsWith('{"e":"PLAYER","state":"error"'));
    expect(line, isNot(anyOf(contains('usuario'), contains('clave'), contains('vacio'))));
  });
}
