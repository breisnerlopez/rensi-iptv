// El permiso de avisos al enviar a la TV: se pide una sola vez por arranque
// de la app, aunque el aviso se pinte dos veces seguidas al empezar, y no se
// repite en el siguiente envío.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_foreground_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_foreground_task/methods');
  final calls = <String>[];
  var running = false;
  Completer<void>? answering;

  setUp(() {
    calls.clear();
    running = false;
    answering = null;
    CastForegroundService.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'isRunningService':
          return running;
        case 'checkNotificationPermission':
          // Sin conceder: habría que pedirlo.
          return NotificationPermission.denied.index;
        case 'requestNotificationPermission':
          // El cuadro del sistema tarda lo que tarde la persona.
          await answering?.future;
          return NotificationPermission.denied.index;
        case 'startService':
          running = true;
          return null;
        case 'stopService':
          running = false;
          return null;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> notice(String text) => CastForegroundService.startOrUpdate(
        title: 'Dune',
        text: text,
        playing: true,
        playLabel: 'Reproducir',
        pauseLabel: 'Pausar',
        stopLabel: 'Detener',
      );

  int asked() =>
      calls.where((m) => m == 'requestNotificationPermission').length;

  test('dos avisos seguidos con el cuadro abierto: se pide una vez, y el '
      'segundo espera', () async {
    answering = Completer<void>();
    final first = notice('Conectando…');
    final second = notice('En Salón');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked(), 1, reason: 'un solo cuadro del sistema');
    answering!.complete();
    await Future.wait([first, second]);
    expect(asked(), 1);
  });

  test('el siguiente envío del mismo arranque no vuelve a pedirlo', () async {
    await notice('En Salón');
    await CastForegroundService.stop();
    await notice('En Dormitorio');
    expect(asked(), 1);
    expect(calls.where((m) => m == 'checkNotificationPermission').length, 1);
  });

  test('detener mientras el cuadro sigue abierto no deja el servicio vivo',
      () async {
    answering = Completer<void>();
    final start = notice('Conectando…');
    final stop = CastForegroundService.stop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    answering!.complete();
    await Future.wait([start, stop]);
    expect(running, isFalse);
  });
}
