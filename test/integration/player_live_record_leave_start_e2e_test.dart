import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Se pulsa «Grabar» y se sale del reproductor antes de que la grabación haya
// arrancado (el relevo aún no ha contestado). Al irse el reproductor el canal
// se cierra, así que la grabación no llega a empezar: no queda nada a medias
// (ni archivo, ni conexión, ni marca) y se dice en la pantalla que quede.
void main() {
  preparaCortes();

  testWidgets('salir del reproductor mientras la grabación arranca: no llega '
      'a empezar, se dice, y no queda archivo, conexión ni grabación a medias',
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
    final d = Proveedor(t, corte: 120, rafaga: 6);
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

    // Fuera el reproductor (al menú), con el arranque a medias.
    await t.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: Text('Menú')),
    ));
    await d.hasta(() => d.aLaVez == 0, 15);
    expect(find.byType(PlayerWidget), findsNothing);
    expect(dvr.isRecording, isFalse);

    go.complete();
    await d.hasta(() => returned, 20);
    expect(returned, isTrue, reason: 'el reproductor que se fue no se cuelga');
    await t.pump();
    expect(dvr.isRecording, isFalse, reason: 'sin canal no hay qué grabar');
    expect(find.text('No se pudo grabar este canal'), findsOneWidget,
        reason: 'se dice en la pantalla que queda');
    expect(dvr.holdsConnection, isFalse);
    expect(dvr.saving.value, isFalse);
    expect(dvr.presenter.value, isNull);
    expect(
        dir.listSync(recursive: true).whereType<File>().map((f) => f.path),
        isEmpty,
        reason: 'ni archivo vacío ni ficha');
    expect(d.peticiones, 1, reason: 'no se abrió nada más');
    expect(d.aLaVez, 0);
    // Y se puede volver a grabar después (no quedó «ocupado»).
    expect(dvr.idle.value, isTrue);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
