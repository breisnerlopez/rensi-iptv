import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' show Media;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import '../playback/open/quick_open_support.dart';
import 'decoder_session_support.dart';

// El reproductor de la TV de verdad, con libmpv, abriendo por el intermediario.
void main() {
  setUpDecoderSessionTest();

  testWidgets(
      'TV: abre con una sola conexión a la vez y, si el proveedor falla a medio abrir, '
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
    expect(provider.asked.length, lessThanOrEqualTo(3));
    expect(provider.most, 1);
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

  testWidgets(
      'corte y cambio de episodio antes del reintento: el nuevo no se reabre en '
      'la posición del anterior', (tester) async {
    late Directory cache;
    await tester.runAsync(() async {
      cache = await Directory.systemTemp.createTemp('arranque');
      QuickOpen.cacheDirectory = cache;
      await QuickOpen.ready();
    });
    await playInWidget(
        tester,
        [
          clipItem('1', null, ContentType.series),
          clipItem('2', clip.replaceFirst('/test/', '/./test/'),
              ContentType.series),
        ],
        deviceInfo: hisense);
    unawaited(port.player.seek(const Duration(seconds: 40)));
    await until(tester, () => position.inSeconds >= 41);
    QuickOpen.fail(port.player.state.playlist.medias.first.uri);
    await tester.pump(const Duration(milliseconds: 50));

    EventBus().emit('player_content_item_index_changed', 1);
    await until(tester, () => port.player.state.playlist.index == 1);
    // El reintento estaba a un segundo.
    await until(tester, () => false, seconds: 6);
    expect(port.player.state.playlist.index, 1);
    expect(position, greaterThan(Duration.zero));
    expect(position, lessThan(const Duration(seconds: 20)));
    await finish(tester);
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(() async {
      await QuickOpen.stop();
      await cache.delete(recursive: true);
    });
    QuickOpen.cacheDirectory = null;
  });
}
