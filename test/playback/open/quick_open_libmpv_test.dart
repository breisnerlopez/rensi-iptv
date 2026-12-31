import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';

import 'quick_open_support.dart';

// Con libmpv de verdad: cuántas veces pide el archivo al proveedor, directo y por
// el intermediario. Un solo test: media_kit no admite dos reproductores por isolate.
void main() {
  test('libmpv: menos peticiones al abrir, y reanuda en su sitio', () async {
    MediaKit.ensureInitialized();
    final film = clipWithFarIndex(12 * 1024 * 1024);
    final provider = await FakeProvider.start({'1.mp4': film});
    final cache = await Directory.systemTemp.createTemp('arranque');
    QuickOpen.allowLoopback = true;
    QuickOpen.cacheDirectory = cache;
    await QuickOpen.ready();
    final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
    await (player.platform as NativePlayer).setProperty('vid', 'auto');
    final url = provider.url('1.mp4');

    Future<(int, Duration)> open(String address, Duration? start) async {
      provider.asked.clear();
      await player.open(Media(address, start: start));
      final at = await player.stream.position
          .firstWhere((p) => p > (start ?? Duration.zero))
          .timeout(const Duration(seconds: 20));
      final asked = provider.asked.length;
      await player.stop();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return (asked, at);
    }

    const half = Duration(seconds: 30);
    final direct = await open(url, null);
    final directHalf = await open(url, half);
    final quick = await open(QuickOpen.urlFor(url, resume: false), null);
    final quickHalf = await open(QuickOpen.urlFor(url, resume: true), half);
    // ignore: avoid_print
    print('peticiones: directo ${direct.$1} y a mitad ${directHalf.$1}; '
        'intermediario ${quick.$1} y a mitad ${quickHalf.$1}');

    expect(quick.$1, lessThan(direct.$1));
    expect(quickHalf.$1, lessThan(directHalf.$1));
    expect(quickHalf.$1, 1);
    expect(quickHalf.$2, greaterThan(const Duration(seconds: 29)));
    expect(provider.open, 0, reason: 'al parar no queda ninguna abierta');

    await player.dispose();
    await QuickOpen.stop();
    await provider.stop();
    await cache.delete(recursive: true);
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  }, timeout: const Timeout(Duration(minutes: 2)));
}
