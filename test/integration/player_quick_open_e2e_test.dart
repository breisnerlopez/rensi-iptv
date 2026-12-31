import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show Media;
import 'package:rensi_iptv/playback/open/quick_open.dart';

import '../playback/open/quick_open_support.dart';
import 'decoder_session_support.dart';

// El reproductor de la TV de verdad, con libmpv, abriendo por el intermediario.
void main() {
  setUpDecoderSessionTest();

  testWidgets(
      'TV: abre con dos peticiones y, si el proveedor falla a medio abrir, '
      'reabre directo', (tester) async {
    late FakeProvider provider;
    late Directory cache;
    await tester.runAsync(() async {
      provider = await FakeProvider.start(
          {'1.mp4': clipWithFarIndex(12 * 1024 * 1024)});
      cache = await Directory.systemTemp.createTemp('arranque');
      QuickOpen.allowLoopback = true;
      QuickOpen.cacheDirectory = cache;
      await QuickOpen.ready();
    });
    final url = provider.url('1.mp4');
    Media media() => port.player.state.playlist.medias.single;
    await playInWidget(tester, [clipItem('a', url)], deviceInfo: hisense);
    expect(position, greaterThan(Duration.zero));
    expect(provider.asked, hasLength(2));
    expect(QuickOpen.original(media().uri), url);
    await finish(tester);

    // Otra vez, y ahora la segunda petición (el índice) se rechaza siempre
    // mientras se pida por el intermediario: lo guardado se borra antes.
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (final f in cache.listSync()) {
        f.deleteSync();
      }
    });
    provider.asked.clear();
    provider.refuseFrom = 1024 * 1024;
    await playInWidget(tester, [clipItem('b', url)],
        deviceInfo: hisense, waitForPicture: false);
    await until(tester, () => provider.asked.length >= 3);
    provider.refuseFrom = null; // el proveedor se recupera
    await until(tester, () => position > Duration.zero, seconds: 40);
    expect(position, greaterThan(Duration.zero));
    expect(port.player.state.playlist.medias.single.uri, url,
        reason: 'el reintento va directo');
    expect(screenHasError(tester), isFalse);

    await finish(tester);
    // media_kit destruye el reproductor 5 s después de cerrarlo, y en una máquina
    // lenta aún no ha empezado a contar.
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(() async {
      await QuickOpen.stop();
      await provider.stop();
      await cache.delete(recursive: true);
    });
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  });
}
