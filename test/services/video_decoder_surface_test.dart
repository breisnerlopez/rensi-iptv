import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/services/video_decoder_session.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

import 'fake_android_controller.dart';

/// Anota las órdenes a mpv y hace de lado nativo: cada tamaño nuevo crea otra
/// Surface, que se anuncia con SU tamaño.
class _Port extends MediaKitDecoderPort {
  _Port(Player player, VideoDecoderMode mode)
      : super(player, SwitchableVideoConfiguration(mode), (_) async {}) {
    attachSurface(android);
  }

  final android = FakeAndroidController();
  final sent = <String>[];
  bool silent = false;
  int _wid = 0;

  @override
  Future<void> resizeSurface(int handle, Size size) async {
    sent.add('surface=${size.width.toInt()}x${size.height.toInt()}');
    if (silent) return;
    scheduleMicrotask(() {
      android.rect.value = Offset.zero & size;
      android.wid.value = ++_wid;
    });
  }

  @override
  Future<void> write(String name, String value) async =>
      sent.add('$name=$value');

  /// Lo que se ha mandado desde la última vez.
  Future<List<String>> take() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final all = [...sent];
    sent.clear();
    return all;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // Uno para todos: ver video_decoder_release_test.dart.
  final player = Player();
  final platform = player.platform!;
  // ignore: invalid_use_of_protected_member
  final params = platform.videoParamsController;
  void size(int w, int h, {int rotate = 0}) => params
      .add(VideoParams(dw: w, dh: h, rotate: rotate));

  test('directo: la salida está montada antes de abrir y no se rehace al saber '
      'el tamaño', () async {
    final port = _Port(player, VideoDecoderMode.direct);
    await port.mountEarly();
    expect(await port.take(), [
      'surface=1920x1080',
      'vo=null',
      'android-surface-size=1920x1080',
      'wid=1',
      'vo=mediacodec_embed',
      'vid=auto',
    ]);
    size(1722, 720);
    // Rehacerla costaba otra conexión con el proveedor.
    expect(await port.take(), isEmpty);
    expect(port.android.rect.value, const Rect.fromLTWH(0, 0, 1722, 720));

    // Android la recrea al volver a la app: el tamaño visible sigue siendo el
    // del vídeo.
    port.android.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    port.android.wid.value = 50;
    expect(port.android.rect.value, const Rect.fromLTWH(0, 0, 1722, 720));
    await port.release();
  });

  test('de directo a software: la Surface pasa a medir lo que el vídeo',
      () async {
    final port = _Port(player, VideoDecoderMode.direct);
    await port.mountEarly();
    size(1722, 720);
    await port.take();
    await port.applyMode(VideoDecoderMode.software);
    final sent = await port.take();
    expect(sent, contains('surface=1722x720'));
    expect(sent.lastWhere((o) => o.startsWith('android-surface-size')),
        'android-surface-size=1722x720');
    expect(sent.lastWhere((o) => o.startsWith('vo=')), 'vo=gpu');
    await port.release();
  });

  test('con copia o software, como media_kit: al saber el tamaño', () async {
    final port = _Port(player, VideoDecoderMode.copy);
    await port.mountEarly();
    expect(await port.take(), isEmpty);
    size(720, 1280, rotate: 90);
    final sent = await port.take();
    expect(sent.first, 'surface=1280x720');
    expect(sent.last, 'vo=gpu');
    await port.release();
  });

  test('si la Surface no llega se abre igual y se monta al saber el tamaño',
      () async {
    final port = _Port(player, VideoDecoderMode.direct)..silent = true;
    await port.mountEarly();
    await port.take();
    port.silent = false;
    size(1280, 720);
    expect(await port.take(),
        containsAllInOrder(['surface=1280x720', 'vo=mediacodec_embed']));
    await port.release();
  });
}
