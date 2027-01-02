// La compuerta de «Grabar»: apagada, no hay por dónde grabar ni nada que lo
// enseñe.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/recording/recording_bridge.dart';

void main() {
  final dvr = DvrService.instance;
  tearDown(() {
    RecordingGate.debugOverride = null;
    DvrService.canMuxOverride = null;
    DvrService.relayOffered = null;
  });

  test('en las pruebas viene encendida (las de grabar la necesitan)', () {
    expect(RecordingGate.on, isTrue);
  });

  test('apagada: ni se ofrece, ni se puede, ni hay capa sobre la app, aunque '
      'el motor y el relevo sepan grabar', () async {
    DvrService.canMuxOverride = true;
    DvrService.relayOffered = true;
    RecordingGate.debugOverride = false;
    expect(dvr.offered, isFalse);
    expect(dvr.canRecord(relayUrl: 'http://x.invalid/1.ts'), isFalse);
    expect(dvr.canRecord(), isFalse);
    expect(recordingLayers(), isEmpty);
    // (Las filas de Ajustes y «Grabaciones» en TV en vivo cuelgan de
    // `offered`.)
  });

  test('apagada: pedir grabar no llega ni al relevo ni al disco', () async {
    MediaKit.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('compuerta');
    final player = Player();
    final started = <String>[];
    final realStart = dvr.relayStart;
    addTearDown(() async {
      dvr
        ..relayStart = realStart
        ..internalDirectory = null;
      await player.dispose();
      dir.deleteSync(recursive: true);
    });
    dvr
      ..internalDirectory = (() async => dir)
      ..relayStart = (u, p, r) async {
        started.add(u);
        return true;
      };
    RecordingGate.debugOverride = false;
    expect(
        await dvr.record(player,
            channelName: 'Canal', relayUrl: 'http://x.invalid/1.ts'),
        DvrProblem.failed);
    expect(started, isEmpty);
    expect(dir.listSync(), isEmpty);
    expect(dvr.isRecording, isFalse);
    expect(dvr.idle.value, isTrue);
  });

  test('encendida: hay capa (la marca «REC» y quien lleva el servicio)', () {
    RecordingGate.debugOverride = true;
    expect(recordingLayers(), hasLength(1));
  });

  group('interruptor de ejecución (qa_grabar)', () {
    tearDown(RecordingGate.debugForget);

    test('de fábrica (sin la preferencia) está apagada', () async {
      SharedPreferences.setMockInitialValues({});
      await RecordingGate.load(qa: true);
      expect(RecordingGate.on, isFalse);
      expect(DvrService.instance.offered, isFalse);
      expect(recordingLayers(), isEmpty);
    });

    test('la app de pruebas la enciende con qa_grabar=1, y la apaga con 0',
        () async {
      SharedPreferences.setMockInitialValues({'qa_grabar': 1});
      await RecordingGate.load(qa: true);
      expect(RecordingGate.on, isTrue);
      SharedPreferences.setMockInitialValues({'qa_grabar': 0});
      await RecordingGate.load(qa: true);
      expect(RecordingGate.on, isFalse);
    });

    test('en la app real la preferencia no la enciende', () async {
      SharedPreferences.setMockInitialValues({'qa_grabar': 1});
      await RecordingGate.load(qa: false);
      expect(RecordingGate.on, isFalse);
    });

    test('es de aparato: no viaja en la copia', () {
      expect(qaGrabar.scope, PrefScope.device);
      expect(qaGrabar.defaultValue, 0);
    });
  });
}
