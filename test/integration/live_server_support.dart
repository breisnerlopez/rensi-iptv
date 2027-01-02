// Un directo de mentira para las pruebas con el libmpv de verdad.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'player_e2e_support.dart';

/// Paquetes vacíos entre los del clip, como en una emisión: con tan pocos datos
/// mpv se queda esperando más antes de empezar.
Uint8List conRelleno(Uint8List ts) {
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
class SinSonido extends MyAudioHandler {
  Player? motor;

  @override
  void setPlayer(Player? player) {
    if (player?.platform case final NativePlayer mpv) {
      unawaited(mpv.setProperty('ao', 'null'));
    }
    motor = player ?? motor;
    super.setPlayer(player);
  }
}

/// Emite 16 s y se queda a medias; o calla, o contesta con [estado].
class DirectoDePrueba {
  DirectoDePrueba(this.tester);

  final WidgetTester tester;
  final sonido = SinSonido();
  Duration get posicion => sonido.motor?.state.position ?? Duration.zero;
  late final HttpServer _server;

  /// Las de mpv y las de la app, que pregunta el código.
  int peticiones = 0;
  bool colgado = false;
  int estado = HttpStatus.ok;

  /// Lo que se abre. Por defecto, el canal.
  ContentItem contenido(String base) => liveItem('$base/c.ts', 'Canal');
  int? get empiezaEn => null;

  /// El tema de la app, si lo que se abre pinta algo que lo necesita.
  ThemeData? get tema => null;

  /// La lista en la que va el canal.
  List<ContentItem> cola(ContentItem item, String base) => [item];

  Future<void> sirve(HttpRequest r, Uint8List clip) async {
    peticiones++;
    if (colgado) return; // ni cabeceras
    if (estado != HttpStatus.ok) {
      r.response.statusCode = estado;
      await r.response.close();
      return;
    }
    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.bufferOutput = false;
    r.response.add(clip);
    // Sin cerrar: la emisión se queda a medias.
    await r.response.flush().catchError((_) {});
  }

  /// [motorLibre]: falso si la prueba ocupa el motor a propósito.
  Future<void> abre({bool motorLibre = true}) async {
    // Aquí el motor es de verdad y contesta: como en el aparato.
    PlayerState.waitForEngineInTests = true;
    addTearDown(() => PlayerState.waitForEngineInTests = false);
    // Si no, lo que fallara aquí parecería culpa de la app.
    if (motorLibre) {
      expect(NativePlayer.lock.locked, isFalse,
          reason: playerLeftOpen ??
              'otro reproductor tiene el cerrojo de media_kit: este no abriría');
    }
    // flutter_test contesta 400 a todo HttpClient, y la app usa uno.
    HttpOverrides.global = null;
    installPlayerPluginFakes(tester);
    if (!GetIt.instance.isRegistered<MyAudioHandler>()) {
      GetIt.instance.registerSingleton<MyAudioHandler>(sonido);
    }
    AppState.currentPlaylist = Playlist(
      id: 'm',
      name: 'M',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026, 1, 1),
    );
    final clip =
        conRelleno(File('test/fixtures/directo_16s.ts').readAsBytesSync());
    _server = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    _server.listen((r) => sirve(r, clip));
    addTearDown(() => _server.close(force: true));
    final base = 'http://127.0.0.1:${_server.port}';
    final item = contenido(base);
    await tester.pumpWidget(MaterialApp(
      theme: tema,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: 
          PlayerWidget(
              contentItem: item,
              queue: cola(item, base),
              startPositionMs: empiezaEn)),
    ));
  }

  // ignore: avoid_dynamic_calls
  bool error() => (tester.state(find.byType(PlayerWidget)) as dynamic).hasError;
  bool aviso() => find.textContaining('Se perdió').evaluate().isNotEmpty;

  /// Espera a [listo]. [ritmo]: segundos de la app por cada segundo real, que es
  /// el de mpv.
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
}
