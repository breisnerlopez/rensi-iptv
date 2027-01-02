import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _DosCanales extends Proveedor {
  _DosCanales(super.tester) : super(corte: 120, rafaga: 6);

  late ContentItem dos;

  @override
  ContentItem contenido(String base) {
    dos = liveItem('$base/u/p/2', 'Dos');
    return liveItem('$base/u/p/1', 'Uno');
  }
}

// Como `player_live_record_leave_start_e2e_test`, pero al salir se abre OTRO
// canal antes de que llegue la respuesta: «No se pudo grabar este canal» no
// debe salir sobre un canal que no es aquel.
void main() {
  preparaCortes();

  testWidgets('salir mientras la grabación arranca y abrir otro canal: el '
      'fallo del primero no se dice sobre el segundo',
      (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_salir')))!;
    DvrService.canMuxOverride = false;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    final realStart = dvr.relayStart;
    addTearDown(() {
      dvr.relayStart = realStart;
      DvrService.canMuxOverride = null;
      dvr.internalDirectory = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    // El relevo tarda en contestar al «empieza».
    final go = Completer<void>();
    dvr.relayStart = (u, p, r) async {
      await go.future;
      return realStart(u, p, r);
    };
    var returned = false;
    // ignore: avoid_dynamic_calls
    (state().debugToggleRecording() as Future<void>)
        .whenComplete(() => returned = true);
    await d.hasta(() => false, 1);
    expect(dvr.isRecording, isFalse, reason: 'aún arrancando');

    // Fuera ese reproductor y dentro otro, en otro canal, con el arranque
    // del primero a medias.
    await t.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: PlayerWidget(key: UniqueKey(), contentItem: d.dos)),
    ));
    await d.hasta(() => d.peticiones >= 2 && d.posicion.inSeconds >= 1, 30);
    expect(state().contentItem.name, 'Dos');

    go.complete();
    await d.hasta(() => returned, 20);
    expect(returned, isTrue);
    await t.pump();
    expect(dvr.isRecording, isFalse);
    expect(find.text('No se pudo grabar este canal'), findsNothing,
        reason: '«este canal» sería Dos, que ni se intentó grabar');
    expect(
        dir.listSync(recursive: true).whereType<File>().map((f) => f.path),
        isEmpty);
    expect(d.error(), isFalse, reason: 'Dos se sigue viendo');
    expect(dvr.idle.value, isTrue);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
