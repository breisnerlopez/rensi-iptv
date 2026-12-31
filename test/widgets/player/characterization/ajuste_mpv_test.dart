// Ajuste de libmpv según el contenido, con el motor REAL: se monta el
// reproductor y se le pregunta a mpv qué valores quedaron. Protege la futura
// extracción de `mpv_tuning.dart`.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../../helpers/player/player_bench.dart' show canales, pelicula;
import '../../../integration/harness.dart';
import '../../../integration/player_e2e_support.dart';

class _Espia extends MyAudioHandler {
  Player? player;
  @override
  void setPlayer(Player? p) {
    player ??= p;
    super.setPlayer(p);
  }
}

void main() {
  setUpAll(MediaKit.ensureInitialized);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  Future<Map<String, String>> ajuste(
      WidgetTester t, ContentItem Function() item) async {
    installPlayerPluginFakes(t);
    final espia = _Espia();
    GetIt.instance.registerSingleton<MyAudioHandler>(espia);
    AppState.currentPlaylist = Playlist(
        id: 'm',
        name: 'M',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026, 1, 1));
    await t.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlayerWidget(contentItem: item())),
    ));
    await pumpReal(t, cycles: 10, ms: 100);
    final mpv = espia.player!.platform! as NativePlayer;
    final out = <String, String>{};
    for (final p in [
      'cache',
      'cache-on-disk',
      'demuxer-max-bytes',
      'demuxer-max-back-bytes',
      'demuxer-readahead-secs',
      'cache-pause',
      'demuxer-lavf-o',
      'deinterlace',
    ]) {
      final f = mpv.getProperty(p);
      await pumpReal(t, cycles: 1, ms: 20);
      out[p] = await f;
    }
    await disposePlayerCleanly(t);
    return out;
  }

  const comunes = {
    'cache': 'yes',
    'cache-on-disk': 'no',
    'cache-pause': 'no',
    'demuxer-lavf-o':
        'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5',
    'deinterlace': 'yes',
  };
  const mib = 1024 * 1024;

  testWidgets('película: 64 + 16 MiB y 10 s de lectura anticipada', (t) async {
    expect(await ajuste(t, pelicula), {
      ...comunes,
      'demuxer-max-bytes': '${64 * mib}',
      'demuxer-max-back-bytes': '${16 * mib}',
      'demuxer-readahead-secs': '10.000000',
    });
  });

  testWidgets('directo: 128 + 32 MiB y 15 s', (t) async {
    expect(await ajuste(t, () => canales().first), {
      ...comunes,
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '${32 * mib}',
      'demuxer-readahead-secs': '15.000000',
    });
  });
}
