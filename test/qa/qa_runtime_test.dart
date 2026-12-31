import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_bridge.dart';
import 'package:rensi_iptv/qa/qa_commands.dart';
import 'package:rensi_iptv/qa/qa_frame_probe.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/qa/qa_nav_probe.dart';
import 'package:rensi_iptv/qa/qa_runtime.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  test('voice-result llega a Buscar solo si está a la vista', () async {
    final heard = <String>[];
    final sub = voiceSearchService.injected.listen(heard.add);
    addTearDown(() {
      voiceSearchService.searchOnTop = null;
      return sub.cancel();
    });
    await QaRuntime.instance.enqueue(const QaVoice('dune'));
    await pumpEventQueue();
    expect(heard, isEmpty);

    voiceSearchService.searchOnTop = () => true;
    await QaRuntime.instance.enqueue(const QaVoice('dune'));
    await pumpEventQueue();
    expect(heard, ['dune']);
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

  Map<String, Object?> lastBeacon(String event) => calls
      .where((c) => c.method == 'log')
      .map((c) => jsonDecode(c.arguments as String) as Map<String, Object?>)
      .lastWhere((b) => b['e'] == event);

  test('el filtro de credenciales llega a los mapas y listas anidados', () async {
    mock((_) => {'pkg': 'x.qa'});
    await QaBridge.instance.connect();
    QaBridge.instance.beacon('STATE', {
      'focus': {
        'text': 'http://h/movie/usuario/clave/1.mp4',
        'rect': [1, double.nan],
      },
    });
    expect(calls.last.arguments, isNot(anyOf(contains('usuario'), contains('clave'))));
    expect((lastBeacon('STATE')['focus'] as Map)['rect'], [1, null]);
  });

  test('qa-seed.json se atiende y se borra cada vez que se sube', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('qa');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/qa-seed.json');
    void push() {
      file.writeAsStringSync('{"url":"no-valida","prefs":{"n":7}}');
      // `adb push` conserva la fecha del archivo local.
      file.setLastModifiedSync(DateTime(2026));
    }

    mock((call) => switch (call.method) {
          'info' => {'pkg': 'x.qa', 'externalDir': dir.path},
          'take' => <Object?>[],
          _ => null,
        });
    int processed() => calls
        .where((c) => c.method == 'log' && '${c.arguments}'.contains('siembra: url'))
        .length;

    push();
    await QaRuntime.instance.start(enabled: true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(file.existsSync(), isFalse);
    expect(processed(), 1);
    expect((await SharedPreferences.getInstance()).getInt('n'), 7);

    // Mismo archivo otra vez, con el proceso vivo.
    push();
    await messenger.handlePlatformMessage(
      QaBridge.channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('wake')),
      (_) {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(file.existsSync(), isFalse);
    expect(processed(), 2);
  });

  test('la app QA no publica filas en la TV salvo que se pida', () async {
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('tv_home_publish_movies'), isFalse);
    expect(prefs.getBool('tv_home_watch_next'), isFalse);
  });

  test('FRAME: percentiles y cuadros perdidos', () {
    final s = QaFrameProbe.summarize([
      for (var i = 0; i < 9; i++) (4000, 5000),
      (2000, 40000),
    ]);
    expect((s['n'], s['late']), (10, 1));
    expect(s['build'], [4.0, 4.0, 4.0]);
    expect(s['raster'], [5.0, 5.0, 40.0]);
  });

  testWidgets('NAV nombra las pantallas aunque la ruta no tenga nombre',
      (tester) async {
    mock((_) => {'pkg': 'x.qa'});
    await QaBridge.instance.connect();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      navigatorObservers: [QaNavObserver()],
      home: const SizedBox(),
    ));
    nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const _PruebaScreen()));
    await tester.pumpAndSettle();
    expect(lastBeacon('NAV'),
        {'e': 'NAV', 'op': 'push', 'route': '_PruebaScreen', 'current': '_PruebaScreen'});
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(lastBeacon('NAV')['op'], 'pop');
    expect(QaNavObserver.current, isNot('_PruebaScreen'));
  });
}

class _PruebaScreen extends StatelessWidget {
  const _PruebaScreen();
  @override
  Widget build(BuildContext context) => const Text('hola');
}
