import 'dart:io' hide ContentType;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

/// 60 s de silencio PCM: un archivo que libmpv abre sin depender de fixtures.
Uint8List _wav() {
  const rate = 8000, seconds = 60, size = rate * seconds * 2;
  final b = BytesBuilder();
  void u32(int v) =>
      b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u16(int v) =>
      b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  b.add('RIFF'.codeUnits);
  u32(36 + size);
  b.add('WAVEfmt '.codeUnits);
  u32(16);
  u16(1);
  u16(1);
  u32(rate);
  u32(rate * 2);
  u16(2);
  u16(16);
  b.add('data'.codeUnits);
  u32(size);
  b.add(Uint8List(size));
  return b.toBytes();
}

// Con libmpv REAL: un servidor que tarda ~11 s en entregar el inicio del archivo
// (y luego va rápido) no es una conexión lenta. Antes, a los 8 s salía "Conexión
// demasiado lenta" porque las métricas ilegibles contaban como caché vacía.
// En una máquina sin tarjeta de sonido el archivo acaba en la pantalla de error
// en vez de sonar: también ahí el aviso tiene que quitarse de en medio.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('apertura lenta: nunca acusa a la conexión y el aviso se va solo',
      (tester) async {
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(MyAudioHandler());
    }
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1),
    );
    final wav = _wav();
    final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    server.listen((req) async {
      try {
        final res = req.response..bufferOutput = false;
        res.headers.set('content-type', 'audio/wav');
        res.contentLength = wav.length;
        // Goteo: 1 byte cada segundo (por debajo del timeout de red de 5 s).
        for (var i = 0; i < 11; i++) {
          res.add([wav[i]]);
          await res.flush();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        res.add(Uint8List.sublistView(wav, 11));
        await res.close();
      } catch (_) {} // el player cerró la conexión
    });
    final item = ContentItem('http://127.0.0.1:${server.port}/peli.wav',
        'Lenta en abrir', '', ContentType.vod);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlayerWidget(contentItem: item, queue: [item])),
    ));

    final clock = Stopwatch()..start();
    var sawPreparing = false;
    var dismissed = false;
    while (clock.elapsed < const Duration(seconds: 40)) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Conexión demasiado lenta para esta calidad'),
          findsNothing,
          reason: 'a los ${clock.elapsed.inSeconds} s');
      final preparing = find.text('Reproducir ahora').evaluate().isNotEmpty;
      sawPreparing |= preparing;
      if (sawPreparing && !preparing) {
        dismissed = true;
        break;
      }
    }
    expect(sawPreparing, isTrue, reason: 'no llegó al pre-buffer');
    expect(dismissed, isTrue, reason: 'el overlay no se retiró solo');
    expect(clock.elapsed, greaterThan(const Duration(seconds: 9)),
        reason: 'el servidor no llegó a ser lento: la prueba no prueba nada');

    // El listener de pistas aplica idioma, subtítulos y velocidad en cadena; si se
    // desmonta a mitad, media_kit lanza "[Player] has been disposed".
    await pumpReal(tester, cycles: 12);
    await disposePlayerCleanly(tester);
    await tester.runAsync(() => server.close(force: true));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
