import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

import 'decoder_session_support.dart';

void main() {
  setUpDecoderSessionTest();

  testWidgets('el episodio siguiente falla: se detecta y no hereda la posición',
      (tester) async {
    await playInWidget(
        tester,
        // El mismo archivo por otra ruta: para el reproductor es otro título.
        [
          clipItem('1', null, ContentType.series),
          clipItem('2', clip.replaceFirst('/test/', '/./test/'),
              ContentType.series),
        ],
        deviceInfo: hisense);
    unawaited(port.player.seek(const Duration(seconds: 40)));
    await until(tester, () => position.inSeconds >= 44);

    EventBus().emit('player_content_item_index_changed', 1);
    // Antes de que el segundo dé un fotograma ya no tiene salida.
    broken = {VideoDecoderMode.direct};
    await until(tester, () => port.player.state.playlist.index == 1);
    await tester.runAsync(port.mount);
    expect(port.player.state.width, 128,
        reason: 'media_kit conserva el tamaño del anterior: esa es la trampa');
    DecoderSample? sample;
    unawaited(port.sample(Duration.zero).then((s) => sample = s));
    await until(tester, () => sample != null);
    expect(sample!.width, 0);
    expect(sample!.position, lessThan(const Duration(seconds: 10)));

    await until(tester, () => applied.contains('software'));
    expect(applied, ['software']);
    expect(reopened.single, lessThan(const Duration(seconds: 10)));
    await until(tester,
        () => position.inSeconds >= 2 && position.inSeconds < 30);
    expect(position, lessThan(const Duration(seconds: 30)));
    expect(port.player.state.playlist.index, 1);
    expect(screenHasError(tester), isFalse);
    await finish(tester);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
