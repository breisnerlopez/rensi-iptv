import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

class _Lock {
  Future<void> _last = Future.value();
  Future<void> synchronized(Future<void> Function() body) =>
      _last = _last.then((_) => body());
}

/// Lo que se usa de AndroidVideoController.
class _Android {
  final wid = ValueNotifier<int?>(null);
  final rect = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1920, 1080));
  final lock = _Lock();
  void widListener() {}
}

/// Cada orden tarda un poco, como en mpv; al llegar a [leaveAt] el usuario sale.
class _Port extends MediaKitDecoderPort {
  _Port(Player player, this.leaveAt)
      : super(player, SwitchableVideoConfiguration(VideoDecoderMode.direct),
            (_) async {});

  final int leaveAt;
  final sent = <String>[];
  Future<DecoderRelease>? released;

  /// mpv espera un búfer que solo llega si Flutter suelta imágenes.
  Completer<void>? stuck;
  int held = 3;
  int rescues = 0;

  @override
  Future<String> freeImages() async {
    rescues++;
    if (held > 0 && !(stuck?.isCompleted ?? true)) stuck!.complete();
    return 'cola=0 dibujadas=$held soltadas=${held > 0 ? held - 1 : 0}';
  }

  @override
  Future<void> write(String name, String value) async {
    sent.add('$name=$value');
    if (sent.length == leaveAt) released = release();
    await stuck?.future;
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

const _closing = ['vid=no', 'hwdec=no', 'vo=null', 'wid=0'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // Sin fotogramas media_kit no termina de crear el controlador, y cerrar el
  // reproductor lo esperaría siempre: uno para todos, y se va con el proceso.
  final player = Player();

  for (final (what, orders, act) in [
    ('se monta la Surface', 5, (_Port p, _Android a) => a.wid.value = 7),
    (
      'se cambia de modo',
      7,
      (_Port p, _Android a) {
        unawaited(p.applyMode(VideoDecoderMode.direct));
      }
    ),
  ]) {
    test('salir mientras $what no vuelve a crear el decodificador', () async {
      for (var leaveAt = 1; leaveAt <= orders; leaveAt++) {
        final android = _Android();
        final port = _Port(player, leaveAt)..attachSurface(android);
        act(port, android);
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(port.released, isNotNull, reason: 'faltan órdenes: $leaveAt');
        expect(await port.released, DecoderRelease.clean);
        expect(port.sent.skip(leaveAt), _closing,
            reason: 'salida en la orden $leaveAt: ${port.sent}');
      }
    });
  }

  test('sin búferes: se rescata devolviendo las imágenes retenidas', () async {
    final port = _Port(player, 0)
      ..attachSurface(_Android())
      ..stuck = Completer();
    expect(await port.release(), DecoderRelease.forced);
    expect(port.rescues, 1);
    expect(port.sent, _closing);
  });

  test('si ni así responde: atascado, y avisa si acaba soltando', () async {
    final port = _Port(player, 0)
      ..attachSurface(_Android())
      ..stuck = Completer()
      ..held = 0;
    var freed = false;
    unawaited(port.freed.then((_) => freed = true));
    expect(await port.release(), DecoderRelease.stuck);
    expect(freed, isFalse);
    port.stuck!.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(freed, isTrue);
  });
}
