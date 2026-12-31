import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

void main() {
  test('lee y cambia propiedades sin las llamadas síncronas de media_kit',
      () async {
    MediaKit.ensureInitialized();
    final player = Player();
    await MpvProperties.write(player, 'cache-pause', 'no');
    expect(await MpvProperties.read(player, 'cache-pause'), 'no');
    await MpvProperties.write(player, 'cache-pause', 'yes');
    expect(await MpvProperties.read(player, 'cache-pause'), 'yes');
    expect(await MpvProperties.read(player, 'no-existe'), '');

    await player.dispose();
    expect(await MpvProperties.read(player, 'cache-pause'), '');
    await MpvProperties.write(player, 'cache-pause', 'no'); // no lanza
  });
}
