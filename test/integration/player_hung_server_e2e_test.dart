import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'player_e2e_support.dart';

/// Paquetes vacíos entre los del clip, como en una emisión: con tan pocos datos
/// mpv se queda esperando más antes de empezar.
Uint8List _conRelleno(Uint8List ts) {
  const paquete = 188;
  final vacio = Uint8List(paquete)
    ..fillRange(0, paquete, 0xff)
    ..setAll(0, const [0x47, 0x1f, 0xff, 0x10]);
  final out = BytesBuilder(copy: false);
  for (var i = 0; i + paquete <= ts.length; i += paquete) {
    out.add(Uint8List.sublistView(ts, i, i + paquete));
    for (var n = 0; n < 30; n++) {
      out.add(vacio);
    }
  }
  return out.toBytes();
}

/// Sin tarjeta de sonido, el audio va a ninguna parte pero marca el tiempo.
class _SinSonido extends MyAudioHandler {
  @override
  void setPlayer(Player? player) {
    if (player?.platform case final NativePlayer mpv) {
      unawaited(mpv.setProperty('ao', 'null'));
    }
    super.setPlayer(player);
  }
}

// Con el libmpv de verdad: un servidor que acepta la conexión y calla. mpv se
// cansa a los 5 s (`network-timeout`) y dice «Failed to open», lo mismo que con
// un 403. No es un rechazo: hay que seguir probando y volver solo.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  // Un solo motor por prueba: los dos casos van seguidos en el mismo.
  testWidgets('colgado: vuelve solo; 403 de verdad: se para',
      (tester) async {
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(_SinSonido());
    }
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1),
    );
    final clip = _conRelleno(
        File('test/fixtures/directo_16s.ts').readAsBytesSync());
    var peticiones = 0;
    var colgado = false;
    var rechaza = false;
    final server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    server.listen((r) async {
      peticiones++;
      if (colgado) return; // ni cabeceras
      if (rechaza) {
        r.response.statusCode = HttpStatus.forbidden;
        await r.response.close();
        return;
      }
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      r.response.add(clip);
      // Sin cerrar: la emisión se queda a medias.
      await r.response.flush().catchError((_) {});
    });
    addTearDown(() => server.close(force: true));

    final canal = liveItem('http://127.0.0.1:${server.port}/c.ts', 'Canal');
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: PlayerWidget(contentItem: canal, queue: [canal])),
    ));
    final state = tester.state(find.byType(PlayerWidget)) as dynamic;

    /// [ritmo]: segundos de la app por cada segundo real, que es el de mpv.
    Future<void> hasta(bool Function() listo, int segundos,
        {int ritmo = 1}) async {
      final reloj = Stopwatch()..start();
      var antes = Duration.zero;
      while (!listo() && reloj.elapsed.inSeconds < segundos) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        final ahora = reloj.elapsed;
        await tester.pump((ahora - antes) * ritmo);
        antes = ahora;
      }
    }

    // ignore: avoid_dynamic_calls
    bool error() => state.hasError == true;
    bool aviso() => find.textContaining('Se perdió').evaluate().isNotEmpty;

    await hasta(() => peticiones == 1, 20);
    colgado = true;
    await hasta(() => aviso() || error(), 60);
    expect(aviso(), isTrue);
    // A tiempo real: con el reloj adelantado, la app reabre antes de que venza el
    // límite de mpv y el fallo no sale. Antes se rendía a la séptima petición.
    await hasta(() => peticiones >= 9 || error(), 150);
    debugPrint('peticiones con el servidor colgado: $peticiones');
    expect(error(), isFalse, reason: 'colgado no es un rechazo');
    expect(peticiones, greaterThanOrEqualTo(9));

    colgado = false;
    await hasta(() => !aviso() || error(), 60, ritmo: 3);
    expect(error(), isFalse);
    expect(aviso(), isFalse, reason: 'vuelve sola');

    // La emisión se corta otra vez, y ahora el servidor contesta que no.
    rechaza = true;
    final antes = peticiones;
    await hasta(error, 120, ritmo: 2);
    expect(error(), isTrue, reason: 'un 403 sí es definitivo');
    final alParar = peticiones;
    debugPrint('peticiones rechazadas: ${alParar - antes}');
    expect(alParar - antes, lessThanOrEqualTo(8));
    await hasta(() => false, 10, ritmo: 10);
    expect(peticiones, alParar, reason: 'y no insiste');
    await disposePlayerCleanly(tester);
  }, timeout: const Timeout(Duration(seconds: 300)));
}
