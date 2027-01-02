import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/adult_content.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';

import '../playback/open/quick_open_support.dart';
import 'decoder_session_support.dart';

// El reproductor de la TV, con libmpv: lo que se ve en incógnito, o es de los que
// no se enseñan sin más, no deja nada en la carpeta del intermediario.
void main() {
  setUpDecoderSessionTest();

  testWidgets('TV: una película normal guarda su índice; al pasar a incógnito se '
      'borra, y una para adultos no llega a escribir nada', (tester) async {
    late FakeProvider provider;
    late Directory cache;
    await tester.runAsync(() async {
      final film = clipWithFarIndex(12 * 1024 * 1024);
      provider = await FakeProvider.start({'1.mp4': film, '2.mp4': film});
      cache = await Directory.systemTemp.createTemp('arranque');
      QuickOpen.allowLoopback = true;
      QuickOpen.cacheDirectory = cache;
      await QuickOpen.ready();
    });
    int files() => cache.listSync().length;

    await playInWidget(tester, [clipItem('a', provider.url('1.mp4'))],
        deviceInfo: hisense);
    expect(position, greaterThan(Duration.zero));
    await until(tester, () => files() > 0);
    expect(files(), greaterThan(0), reason: 'fuera de incógnito, como siempre');

    PlayerState.incognito.value = true;
    await until(tester, () => files() == 0);
    expect(files(), 0);
    final before = position;
    await until(tester, () => position > before + const Duration(seconds: 2));
    expect(position, greaterThan(before), reason: 'y sigue viéndose');
    await finish(tester);
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));
    expect(files(), 0, reason: 'tampoco al cerrar');
    PlayerState.incognito.value = false;

    const name = 'Película XXX';
    expect(isAdultTitle(name), isTrue);
    provider.asked.clear();
    await playInWidget(
        tester,
        [ContentItem('b', name, '', ContentType.vod)..url = provider.url('2.mp4')],
        deviceInfo: hisense);
    expect(position, greaterThan(Duration.zero));
    expect(QuickOpen.original(port.player.state.playlist.medias.single.uri),
        provider.url('2.mp4'),
        reason: 'va por el intermediario');
    await until(tester, () => false, seconds: 2);
    expect(files(), 0);
    expect(provider.most, 1);
    await finish(tester);
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));
    expect(files(), 0);

    // Una película de Xtream de una categoría oculta o con PIN, con un nombre
    // cualquiera: tampoco.
    PlayerCategoryGate.protectedOf = (id) => id == '7';
    addTearDown(() => PlayerCategoryGate.protectedOf = null);
    ContentItem film(String id, String category) => ContentItem(
        id, 'Una película', '', ContentType.vod,
        vodStream: VodStream(
            streamId: id,
            name: 'Una película',
            streamIcon: '',
            categoryId: category,
            rating: '',
            rating5based: 0,
            containerExtension: 'mp4',
            createdAt: DateTime(2026)))
      ..url = provider.url('2.mp4');
    await playInWidget(tester, [film('c', '7')], deviceInfo: hisense);
    expect(position, greaterThan(Duration.zero));
    await until(tester, () => false, seconds: 2);
    expect(files(), 0);
    await finish(tester);
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));
    expect(files(), 0);

    // Y la misma, de una categoría sin protección: como siempre.
    await playInWidget(tester, [film('d', '8')], deviceInfo: hisense);
    await until(tester, () => files() > 0);
    expect(files(), greaterThan(0));
    await finish(tester);
    await until(tester, () => false, seconds: 2);
    await tester.pump(const Duration(seconds: 6));

    await tester.runAsync(() async {
      await QuickOpen.stop();
      await provider.stop();
      await cache.delete(recursive: true);
    });
    QuickOpen.allowLoopback = false;
    QuickOpen.cacheDirectory = null;
  }, timeout: const Timeout(Duration(seconds: 360)));
}
