import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/direct_video_output.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

class _Lock {
  Future<void> _last = Future.value();
  Future<void> synchronized(Future<void> Function() body) =>
      _last = _last.then((_) => body());
}

/// Lo que se usa de AndroidVideoController.
class _Android {
  _Android() {
    wid.addListener(widListener);
  }
  final wid = ValueNotifier<int?>(null);
  final rect = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1920, 1080));
  final lock = _Lock();
  int original = 0;
  void widListener() => original++;
}

/// Cada orden tarda un poco, como en mpv; al llegar a [leaveAt] el usuario sale.
class _Output extends DirectVideoOutput {
  _Output(super.player, {this.leaveAt = 0, this.answer});

  final int leaveAt;
  final Future<void>? answer; // mpv bloqueado hasta que termine
  final sent = <String>[];
  Future<void>? released;

  @override
  Future<void> write(String name, String value) async {
    sent.add('$name=$value');
    if (sent.length == leaveAt) released = release();
    await answer;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

const _mount = [
  'vo=null',
  'android-surface-size=1920x1080',
  'wid=7',
  'vo=mediacodec_embed',
  'vid=auto',
];
const _closing = ['vid=no', 'hwdec=no', 'vo=null', 'wid=0'];

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final player = Player();

  group('modo por defecto', () {
    test('la TV del fallo (merak/mt5896) se reconoce como MediaTek', () {
      expect(isMediaTekSoc(['mt5896', 'his9618', 'merak']), isTrue);
      expect(isMediaTekSoc(['', '', '', 'Mediatek', 'MT9689']), isTrue);
      expect(isMediaTekSoc(['MT8696']), isTrue);
    });

    test('otros equipos, no', () {
      for (final ids in [
        ['amlogic', 'dopinder', 'g12a', 'Amlogic', 'S905X2'],
        ['qcom', 'kona', 'QTI', 'SM8250'],
        ['ranchu', 'goldfish_x86_64', '', 'AOSP', 'ranchu'],
        ['', '', ''],
        <String>[],
      ]) {
        expect(isMediaTekSoc(ids), isFalse, reason: '$ids');
      }
    });

    test('solo cambia "auto" en TV MediaTek; lo elegido a mano se conserva', () {
      expect(resolveVideoDecoder('auto', mediaTekTv: true), 'hw_direct');
      expect(resolveVideoDecoder('hw_direct', mediaTekTv: true), 'hw_direct');
      expect(resolveVideoDecoder('software', mediaTekTv: true), 'software');
      for (final m in ['auto', 'hw_direct', 'software']) {
        expect(resolveVideoDecoder(m, mediaTekTv: false), m);
      }
    });

    test('un teléfono MediaTek ni siquiera pregunta por el chip', () async {
      const channel = MethodChannel('info.breisner.rensi.iptv/pip');
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var tv = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'isTelevision' ? tv : <String>['mt6789'];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await ResponsiveHelper.initTelevisionFlag();
      expect(await DirectVideoOutput.isMediaTekTv(), isFalse);
      expect(calls, ['isTelevision']);

      tv = true;
      await ResponsiveHelper.initTelevisionFlag();
      expect(await DirectVideoOutput.isMediaTekTv(), isTrue);
      tv = false;
      await ResponsiveHelper.initTelevisionFlag();
    });
  });

  test('monta la Surface en orden, sin el montaje de media_kit', () async {
    final android = _Android();
    final output = _Output(player)..attach(android);
    android.wid.value = 7;
    await _settle();
    expect(output.sent, _mount);
    expect(android.original, 0);

    // INICIO: Android destruye la Surface.
    output.sent.clear();
    android.wid.value = 0;
    await _settle();
    expect(output.sent, [
      'vo=null',
      'android-surface-size=1920x1080',
      'wid=0',
      'vo=null',
      'vid=no',
    ]);
  });

  test('una Surface que ya estaba se monta al tomar el control', () async {
    final android = _Android()..wid.value = 7;
    final output = _Output(player)..attach(android);
    await _settle();
    expect(output.sent, _mount);
  });

  test('salir a mitad del montaje no recrea el decodificador', () async {
    for (var at = 1; at <= _mount.length; at++) {
      final android = _Android();
      final output = _Output(player, leaveAt: at)..attach(android);
      android.wid.value = 7;
      await _settle();
      await output.released;
      expect(output.sent.skip(at), _closing, reason: 'salida en la orden $at');
    }
    expect(DirectVideoOutput.processStuck, isFalse);
  });

  test('soltar dos veces manda las órdenes una sola vez', () async {
    final output = _Output(player);
    unawaited(output.release());
    await output.release();
    expect(output.sent, _closing);
  });

  test('decodificador bloqueado: se avisa a los 3 s y, si vuelve, se retira',
      () async {
    final answer = Completer<void>();
    final output = _Output(player, answer: answer.future);
    unawaited(output.release());
    var next = false;
    unawaited(DirectVideoOutput.previousReleased().then((_) => next = true));

    await Future<void>.delayed(const Duration(seconds: 2));
    expect(next, isFalse, reason: 'el título siguiente espera');
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(next, isTrue, reason: 'pero no para siempre');
    expect(DirectVideoOutput.processStuck, isTrue);

    answer.complete();
    await _settle();
    expect(DirectVideoOutput.processStuck, isFalse);
  });
}
