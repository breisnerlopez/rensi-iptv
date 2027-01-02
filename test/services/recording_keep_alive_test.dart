// El envoltorio del servicio «Grabando», con el lado Android simulado.
import 'dart:async';
import 'dart:ui';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/recording_keep_alive.dart';

Future<RecordingNoticeTexts> _texts(int count) async => (
  title: 'T',
  text: count > 1 ? 'N$count' : 'uno',
  stop: 'S',
  channel: 'C',
  channelDescription: 'D',
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  var running = false;
  var allowStart = true;
  var broken = false;

  const keep = RecordingKeepAlive(texts: _texts);

  setUp(() {
    calls.clear();
    running = false;
    allowStart = true;
    broken = false;
    RecordingKeepAlive.resetForTest();
    messenger.setMockMethodCallHandler(RecordingKeepAlive.channel, (
      call,
    ) async {
      calls.add(call);
      if (broken) throw PlatformException(code: 'x');
      switch (call.method) {
        case 'start':
          if (allowStart) running = true;
          return allowStart;
        case 'update':
          return running;
        case 'beat':
          if (((call.arguments as Map)['count'] as int) <= 0) running = false;
          return running;
        case 'stop':
          running = false;
          return null;
      }
      return null;
    });
  });

  tearDown(() async {
    await keep.stop();
    messenger.setMockMethodCallHandler(RecordingKeepAlive.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> native(String event) => messenger.handlePlatformMessage(
    RecordingKeepAlive.channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(event)),
    (_) {},
  );
  Future<void> pressStop() => native('stopRequested');

  test(
    'start manda los textos genéricos y la cuenta, y queda activo',
    () async {
      expect(await keep.start(count: 1), isTrue);
      expect(RecordingKeepAlive.active, isTrue);
      expect(calls.single.method, 'start');
      expect(calls.single.arguments, {
        'title': 'T',
        'text': 'uno',
        'stop': 'S',
        'channel': 'C',
        'channelDescription': 'D',
        'count': 1,
        'seconds': 0,
      });
    },
  );

  test('si Android no deja arrancar, start devuelve false: activo (se '
      'reintentará) pero sin protección', () async {
    allowStart = false;
    expect(await keep.start(count: 1), isFalse);
    expect(RecordingKeepAlive.active, isTrue);
    expect(RecordingKeepAlive.isProtected, isFalse);
    // Sin servicio, update no lo intenta arrancar por su cuenta.
    await keep.update(count: 1, seconds: 30);
    expect(calls.map((c) => c.method), ['start']);
  });

  test(
    'start solo dice true con el servicio confirmado, y espera a saberlo',
    () async {
      final confirm = Completer<bool>();
      messenger.setMockMethodCallHandler(RecordingKeepAlive.channel, (call) {
        calls.add(call);
        return call.method == 'start' ? confirm.future : Future.value(null);
      });
      bool? answer;
      unawaited(keep.start(count: 1).then((v) => answer = v));
      await Future<void>.delayed(Duration.zero);
      expect(answer, isNull, reason: 'aún no lo ha confirmado el servicio');
      expect(RecordingKeepAlive.isProtected, isFalse);
      confirm.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(answer, isTrue);
      expect(RecordingKeepAlive.isProtected, isTrue);
    },
  );

  test('un fallo del canal no se propaga: false y sin excepción', () async {
    broken = true;
    expect(await keep.start(count: 1), isFalse);
    expect(RecordingKeepAlive.isProtected, isFalse);
    await keep.update(count: 1, seconds: 5);
    await keep.stop();
    expect(RecordingKeepAlive.active, isFalse);
  });

  test('protección perdida: llega `lost` una vez, isProtected pasa a false y '
      'stop la deja limpia', () async {
    var lost = 0;
    final sub = keep.lost.listen((_) => lost++);
    await keep.start(count: 1);
    expect(RecordingKeepAlive.isProtected, isTrue);
    running = false; // lo paró el sistema
    await native('lost');
    await native('lost');
    await Future<void>.delayed(Duration.zero);
    expect(lost, 1);
    expect(RecordingKeepAlive.isProtected, isFalse);
    expect(RecordingKeepAlive.active, isTrue, reason: 'Dart sigue grabando');
    // Sin protección no se manda nada al servicio, pero se guarda el tiempo.
    calls.clear();
    await keep.update(count: 1, seconds: 90);
    expect(calls, isEmpty);
    await keep.stop();
    expect(RecordingKeepAlive.active, isFalse);
    await sub.cancel();
  });

  test('parar a propósito no cuenta como pérdida', () async {
    var lost = 0;
    final sub = keep.lost.listen((_) => lost++);
    await keep.start(count: 1);
    await keep.stop();
    await Future<void>.delayed(Duration.zero);
    expect(lost, 0);
    expect(RecordingKeepAlive.isProtected, isFalse);
    await sub.cancel();
  });

  test('update manda los segundos y el texto de varias', () async {
    await keep.start(count: 1);
    await keep.update(count: 2, seconds: 754);
    expect(calls.last.method, 'update');
    expect((calls.last.arguments as Map)['seconds'], 754);
    expect((calls.last.arguments as Map)['text'], 'N2');
  });

  test('update con cero grabaciones equivale a stop', () async {
    await keep.start(count: 1);
    await keep.update(count: 0, seconds: 10);
    expect(calls.last.method, 'stop');
    expect(RecordingKeepAlive.active, isFalse);
    expect(running, isFalse);
  });

  test('stop es idempotente', () async {
    await keep.start(count: 1);
    await keep.stop();
    await keep.stop();
    expect(running, isFalse);
    expect(RecordingKeepAlive.active, isFalse);
  });

  test('start con cero no arranca nada', () async {
    expect(await keep.start(count: 0), isFalse);
    expect(calls.where((c) => c.method == 'start'), isEmpty);
  });

  test('«Parar» del aviso llega por stopRequested, también a quien escuchaba '
      'antes del primer start y a varios a la vez', () async {
    var a = 0, b = 0;
    final s1 = keep.stopRequested.listen((_) => a++);
    final s2 = const RecordingKeepAlive().stopRequested.listen((_) => b++);
    await pressStop();
    await Future<void>.delayed(Duration.zero);
    expect([a, b], [1, 1]);
    await keep.start(count: 1);
    await pressStop();
    await Future<void>.delayed(Duration.zero);
    expect([a, b], [2, 2]);
    await s1.cancel();
    await s2.cancel();
  });

  test('late mientras está activo y deja de latir al parar', () {
    fakeAsync((async) {
      const fast = RecordingKeepAlive(
        texts: _texts,
        beatEvery: Duration(seconds: 10),
      );
      fast.start(count: 1);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 35));
      expect(calls.where((c) => c.method == 'beat').length, 3);
      fast.stop();
      async.flushMicrotasks();
      calls.clear();
      async.elapse(const Duration(minutes: 1));
      expect(calls, isEmpty);
    });
  });

  test('si el servicio desaparece, el latido avisa de la pérdida y lo levanta '
      'otra vez sin poner el reloj a cero', () {
    fakeAsync((async) {
      const fast = RecordingKeepAlive(
        texts: _texts,
        beatEvery: Duration(seconds: 10),
      );
      var lost = 0;
      fast.lost.listen((_) => lost++);
      fast.start(count: 1);
      async.flushMicrotasks();
      fast.update(count: 1, seconds: 600);
      async.flushMicrotasks();
      running = false; // lo paró el sistema, sin avisar
      calls.clear();
      async.elapse(const Duration(seconds: 11));
      expect(calls.map((c) => c.method), ['beat', 'start']);
      expect((calls.last.arguments as Map)['seconds'], 610);
      expect(lost, 1);
      expect(running, isTrue);
      expect(RecordingKeepAlive.isProtected, isTrue);
      fast.stop();
      async.flushMicrotasks();
    });
  });

  test('si el reintento del latido falla, sigue sin protección y lo vuelve a '
      'intentar; al conseguirlo, la recupera', () {
    fakeAsync((async) {
      const fast = RecordingKeepAlive(
        texts: _texts,
        beatEvery: Duration(seconds: 10),
      );
      allowStart = false; // Rensi detrás: Android no deja
      fast.start(count: 1);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 21));
      expect(calls.where((c) => c.method == 'start').length, 3);
      expect(RecordingKeepAlive.isProtected, isFalse);
      allowStart = true; // Rensi vuelve a estar delante
      async.elapse(const Duration(seconds: 10));
      expect(RecordingKeepAlive.isProtected, isTrue);
      fast.stop();
      async.flushMicrotasks();
    });
  });

  test('el latido declara cuántas se graban', () {
    fakeAsync((async) {
      const fast = RecordingKeepAlive(
        texts: _texts,
        beatEvery: Duration(seconds: 10),
      );
      fast.start(count: 1);
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 11));
      final beat = calls.lastWhere((c) => c.method == 'beat');
      expect(beat.arguments, {'count': 1});
      fast.stop();
      async.flushMicrotasks();
    });
  });

  test(
    'el permiso de avisos: lo que diga el sistema, y false si falla',
    () async {
      expect(
        await RecordingKeepAlive(
          askPermission: () async => true,
        ).askNotifications(),
        isTrue,
      );
      expect(
        await RecordingKeepAlive(
          askPermission: () async => false,
        ).askNotifications(),
        isFalse,
      );
      expect(
        await RecordingKeepAlive(
          askPermission: () => throw StateError('x'),
        ).askNotifications(),
        isFalse,
      );
    },
  );

  test(
    'fuera de Android no hay servicio: todo es un no-op que no avisa',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      expect(RecordingKeepAlive.supported, isFalse);
      expect(await keep.start(count: 1), isTrue);
      expect(RecordingKeepAlive.isProtected, isTrue);
      await keep.update(count: 1, seconds: 3);
      await keep.stop();
      expect(await keep.askNotifications(), isTrue);
      expect(calls, isEmpty);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  test(
    'los textos existen en los 10 idiomas y nunca llevan nombre de canal',
    () {
      expect(AppLocalizations.supportedLocales.length, 10);
      for (final locale in AppLocalizations.supportedLocales) {
        final loc = lookupAppLocalizations(locale);
        for (final t in [
          loc.rks_title,
          loc.rks_text,
          loc.rks_stop,
          loc.rks_channel,
          loc.rks_channel_desc,
          loc.rks_no_notice,
          loc.rks_not_kept,
        ]) {
          expect(t.trim(), isNotEmpty, reason: '$locale');
        }
        expect(loc.rks_count(3), contains('3'), reason: '$locale');
        if (locale.languageCode != 'en') {
          expect(
            loc.rks_title,
            isNot(lookupAppLocalizations(const Locale('en')).rks_title),
            reason: 'sin traducir: $locale',
          );
        }
      }
    },
  );

  test(
    'los textos de fábrica salen del idioma y cambian con la cuenta',
    () async {
      final one = await RecordingKeepAlive.noticeTexts(1);
      final two = await RecordingKeepAlive.noticeTexts(2);
      expect(one.title, isNotEmpty);
      expect(one.text, isNot(contains('1')));
      expect(two.text, contains('2'));
    },
  );
}
