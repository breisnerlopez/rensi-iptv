import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/recording_keep_alive.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

// Con la compuerta de «Grabar» apagada (como sale de fábrica) el directo es el
// de siempre: se ve por el relevo con su única conexión, no hay por dónde
// grabar, y nada de la grabación llega a crearse ni a llamarse.
void main() {
  preparaCortes();

  testWidgets('compuerta apagada: el canal se ve igual y no hay rastro de '
      '«Grabar» (ni ficha, ni archivo, ni relevo grabando, ni servicio)',
      (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_apagada')))!;
    DvrService.canMuxOverride = false;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        RecordingKeepAlive.channel, (call) async {
      calls.add(call.method);
      return null;
    });
    final before = dvr.onStopped;
    RecordingGate.debugOverride = false;
    addTearDown(() {
      RecordingGate.debugOverride = null;
      DvrService.canMuxOverride = null;
      dvr.internalDirectory = null;
      t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(RecordingKeepAlive.channel, null);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final d = Proveedor(t, corte: 120, rafaga: 6);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 4, 25);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    // Se ve, por el relevo, con una conexión.
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(4));
    expect(d.error(), isFalse);
    expect(d.maxALaVez, 1);
    expect(d.peticiones, 1);

    // No hay por dónde grabar.
    expect(state().debugCanRecord, isFalse);
    expect(find.byKey(const ValueKey('player_record_button')), findsNothing);
    expect(find.byKey(const ValueKey('player_recording_mark')), findsNothing);
    expect(find.byKey(const ValueKey('recording_global_mark')), findsNothing);
    // Ni insistiendo (una tecla asignada, un atajo).
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => false, 2);
    expect(dvr.isRecording, isFalse);
    expect(dvr.since.value, isNull);
    expect(dvr.idle.value, isTrue);
    expect(dvr.presenter.value, isNull);
    expect(dvr.onStopped, before, reason: 'el reproductor no se apunta');
    expect(LiveRelay.onRecording, isNull, reason: 'el relevo no graba nada');
    expect((await t.runAsync(LiveRelay.recording)), isNull);
    expect(dir.listSync(), isEmpty, reason: 'ni un archivo');
    expect(calls, isEmpty, reason: 'el servicio de Android ni se toca');
    expect(lineas('relevo grabación'), isEmpty);
    expect(d.maxALaVez, 1);

    await d.para();
    await disposePlayerCleanly(t);
    expect(dvr.isRecording, isFalse);
    expect(calls, isEmpty);
    await t.pump(const Duration(seconds: 8));
  }, timeout: const Timeout(Duration(seconds: 120)));
}
