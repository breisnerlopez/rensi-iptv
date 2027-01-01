// Ajuste de libmpv según el contenido, con el motor REAL: se monta el
// reproductor y se le pregunta a mpv qué valores quedaron. Protege la futura
// extracción de `mpv_tuning.dart`.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import '../../../helpers/player/player_bench.dart' show canales, pelicula;
import '../../../integration/harness.dart';
import '../../../integration/player_e2e_support.dart';

class _Espia extends MyAudioHandler {
  Player? player;

  /// Ya abrió. El estado no vale: mpv vacía la lista en cuanto falla.
  bool abierto = false;
  @override
  void setPlayer(Player? p) {
    if (player == null && p != null) {
      player = p;
      p.stream.playing.listen((playing) => abierto |= playing);
    }
    super.setPlayer(p);
  }
}

void main() {
  setUpAll(MediaKit.ensureInitialized);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  Future<Map<String, String>> ajuste(
      WidgetTester t, ContentItem Function() item,
      Map<String, String> esperado) async {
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
    // Hasta que ha abierto: desmontarlo antes deja un `open` sobre un motor ya
    // cerrado, y en un ejecutor cargado un segundo no bastaba.
    await pumpUntil(t, () => espia.abierto, cycles: 300, ms: 100);
    expect(espia.abierto, isTrue);
    final mpv = espia.player!.platform! as NativePlayer;
    final out = <String, String>{};
    for (var i = 0; i < 100 && !mapEquals(out, esperado); i++) {
      for (final p in esperado.keys) {
        final f = mpv.getProperty(p);
        await pumpReal(t, cycles: 1, ms: 20);
        out[p] = await f;
      }
    }
    await disposePlayerCleanly(t);
    return out;
  }

  const comunes = {
    'cache': 'yes',
    'cache-on-disk': 'no',
    'demuxer-lavf-o':
        'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=5',
    'deinterlace': 'yes',
  };
  const mib = 1024 * 1024;

  testWidgets('película: 64 + 16 MiB y 10 s de lectura anticipada', (t) async {
    final esperado = {
      ...comunes,
      'demuxer-max-bytes': '${64 * mib}',
      'demuxer-max-back-bytes': '${16 * mib}',
      'demuxer-readahead-secs': '10.000000',
      'cache-pause': 'no',
    };
    expect(await ajuste(t, pelicula, esperado), esperado);
  });

  // Lo decide `LiveBuffer.cacheOptions` con el colchón de Ajustes.
  testWidgets('directo de fábrica (60 s): 128 MiB por delante, nada por '
      'detrás, 65 s y pausa para rellenar', (t) async {
    final esperado = {
      ...comunes,
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '0',
      'demuxer-donate-buffer': 'no',
      'demuxer-readahead-secs': '65.000000',
      'cache-pause': 'yes',
      'cache-pause-wait': '1.500000',
      'cache-pause-initial': 'no',
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  testWidgets('directo con 15 s elegidos a mano: como antes del ajuste, 128 + '
      '32 MiB y 15 s', (t) async {
    await liveBufferSeconds.write(15);
    final esperado = {
      ...comunes,
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '${32 * mib}',
      'demuxer-readahead-secs': '15.000000',
      'cache-pause': 'no',
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });
}
