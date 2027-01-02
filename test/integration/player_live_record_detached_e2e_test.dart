import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

/// El reproductor, abierto ENCIMA de una lista (como en la app).
class _SobreLista extends Proveedor {
  _SobreLista(super.tester) : super(corte: 120, rafaga: 6);
  late String url;

  @override
  ContentItem contenido(String base) => liveItem(url = '$base/u/p/1', 'Uno');

  @override
  Widget envuelve(Widget player) => _Lista(player);
}

class _Lista extends StatefulWidget {
  const _Lista(this.player);
  final Widget player;
  @override
  State<_Lista> createState() => _ListaState();
}

class _ListaState extends State<_Lista> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context)
        .push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: widget.player))));
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Text('La lista de canales'));
}

// La actividad se destruye (ATRÁS hasta salir) mientras se graba: el motor
// sigue vivo por el servicio, y la grabación, por el relevo. Al volver, la
// pantalla del reproductor (ya liberado) se quita sola, sin abrir nada.
void main() {
  preparaCortes();

  testWidgets('grabando, «detached» no corta la grabación (una conexión); al '
      '«resumed» se vuelve a la lista sin abrir otra', (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_detached')))!;
    DvrService.canMuxOverride = false;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    addTearDown(() {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      DvrService.canMuxOverride = null;
      dvr.internalDirectory = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final d = _SobreLista(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 25);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final path = dvr.activePath!;
    await d.hasta(() => false, 3);

    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
      await d.hasta(() => false, 1);
    }
    await d.hasta(() => false, 3);
    expect(dvr.isRecording, isTrue, reason: 'destruir la actividad no la cierra');
    expect(LiveRelay.isRecording(d.url), isTrue,
        reason: 'la lleva el relevo, desligada del reproductor');
    expect(dvr.presenter.value, isNull);
    final size = File(path).lengthSync();
    await d.hasta(() => false, 5);
    expect(File(path).lengthSync(), greaterThan(size + 20 * 1024),
        reason: 'sigue escribiendo');
    expect(d.aLaVez, 1);
    expect(d.maxALaVez, 1, reason: 'una sola conexión en todo momento');
    expect(d.peticiones, 1);

    // Se vuelve a abrir Rensi: mismo motor, la pantalla del reproductor sobra.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await d.hasta(() => find.byType(PlayerWidget).evaluate().isEmpty, 10);
    expect(find.byType(PlayerWidget), findsNothing);
    expect(find.text('La lista de canales'), findsOneWidget);
    await d.hasta(() => false, 3);
    expect(dvr.isRecording, isTrue);
    expect(d.peticiones, 1, reason: 'volver no abre ninguna conexión');
    expect(d.maxALaVez, 1);

    expect(await t.runAsync(() => dvr.stop(null)), path);
    expect(RecordingCard.read(path)!.end, RecordingEnd.stopped);
    expect(File(path).lengthSync() % 188, 0);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
