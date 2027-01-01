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
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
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

  // Lo decide `LiveBuffer.cacheOptions` con el colchón de Ajustes y, si el
  // retroceso en directo está encendido, con su caché en disco. De fábrica van
  // los dos: retroceso de 15 min y colchón de 60 s.
  // Al abrir (aquí el canal no llega a abrir): «Empezar cuando haya 8 s», el
  // de fábrica. Ya en marcha pasa a `cache-pause-initial=no` y a la espera de
  // rehacer (`live_start_test`).
  const ritmo60 = {
    'demuxer-readahead-secs': '65.000000',
    'cache-pause': 'yes',
    'cache-pause-wait': '8.000000',
    'cache-pause-initial': 'yes',
  };
  // Con 15 s a mano la caché es la de antes; lo único nuevo es esa espera al
  // abrir (en marcha vuelve a `cache-pause=no`).
  const como15 = {
    'demuxer-readahead-secs': '15.000000',
    'cache-pause': 'yes',
    'cache-pause-wait': '8.000000',
    'cache-pause-initial': 'yes',
  };
  // Con la caché en disco, los topes de memoria cuentan solo el índice.
  final aDisco = {
    'cache-on-disk': 'yes',
    'demuxer-seekable-cache': 'yes',
    'cache-secs': (15 * 60 + 60).toStringAsFixed(6),
    'demuxer-max-bytes': '${15 * 60 * 24 * 1024}',
    'demuxer-max-back-bytes': '${4 * mib}',
    'demuxer-donate-buffer': 'yes',
  };

  testWidgets('directo de fábrica: retroceso de 15 min a disco y colchón de '
      '60 s (65 s de lectura, pausa para rellenar)', (t) async {
    expect(await liveShiftLevel.readOrNull(), isNull);
    expect(await liveBufferSeconds.readOrNull(), isNull);
    final esperado = {...comunes, ...aDisco, ...ritmo60};
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  testWidgets('retroceso de fábrica y 15 s elegidos a mano: a disco, con la '
      'lectura y la pausa de antes', (t) async {
    await liveBufferSeconds.write(15);
    final esperado = {...comunes, ...aDisco, ...como15};
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  testWidgets('retroceso apagado y colchón de fábrica (60 s): 128 MiB por '
      'delante, nada por detrás, en memoria', (t) async {
    await liveShiftLevel.write(0);
    final esperado = {
      ...comunes,
      ...ritmo60,
      'cache-secs': '65.000000',
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '0',
      'demuxer-donate-buffer': 'no',
      'demuxer-seekable-cache': 'auto',
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  testWidgets('retroceso apagado y 15 s elegidos a mano: lo de siempre, 128 + '
      '32 MiB y 15 s, en memoria', (t) async {
    await liveShiftLevel.write(0);
    await liveBufferSeconds.write(15);
    final esperado = {
      ...comunes,
      ...como15,
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '${32 * mib}',
      'demuxer-donate-buffer': 'yes',
      'demuxer-seekable-cache': 'auto',
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  testWidgets('retroceso apagado, 15 s a mano y empezar «Enseguida»: '
      'EXACTAMENTE lo de antes del ajuste', (t) async {
    await liveShiftLevel.write(0);
    await liveBufferSeconds.write(15);
    await liveStartSeconds.write(0);
    final esperado = {
      ...comunes,
      'demuxer-readahead-secs': '15.000000',
      'cache-pause': 'no',
      'cache-pause-initial': 'no',
      'cache-pause-wait': '1.000000',
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '${32 * mib}',
      'demuxer-donate-buffer': 'yes',
      'demuxer-seekable-cache': 'auto',
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  testWidgets('colchón de 60 s y empezar «Enseguida»: sin espera al abrir, '
      '2 s para rehacer', (t) async {
    await liveShiftLevel.write(0);
    await liveStartSeconds.write(0);
    final esperado = {
      ...comunes,
      'demuxer-readahead-secs': '65.000000',
      'cache-pause': 'yes',
      'cache-pause-wait': '2.000000',
      'cache-pause-initial': 'no',
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
  });

  // Sin sitio en el almacenamiento el retroceso se queda con lo que el motor
  // guarda en memoria de lo visto: nada a disco, 16 MiB por detrás y lectura
  // hasta colchón + margen + los 90 s que se pueden retroceder.
  testWidgets('retroceso de fábrica sin sitio y colchón de 60 s: en memoria, '
      '128 MiB por delante y 16 por detrás', (t) async {
    LiveShiftSession.freeSpaceOverride = (_) async => 1024 * mib;
    addTearDown(() {
      LiveShiftSession.freeSpaceOverride = null;
      liveShiftLimit.value = null;
    });
    final esperado = {
      ...comunes,
      ...ritmo60,
      'demuxer-max-bytes': '${128 * mib}',
      'demuxer-max-back-bytes': '${16 * mib}',
      'demuxer-donate-buffer': 'no',
      'demuxer-seekable-cache': 'yes',
      'cache-secs': (60 + 5 + 90).toStringAsFixed(6),
    };
    expect(await ajuste(t, () => canales().first, esperado), esperado);
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
  });
}
