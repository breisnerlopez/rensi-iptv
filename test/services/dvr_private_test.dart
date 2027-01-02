// Una grabación de un canal protegido (o en incógnito) hereda la protección:
// su archivo y su ficha, que pueden ir en un USB, no dicen ni el canal ni el
// programa; esos nombres se quedan en la carpeta privada de la app.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final dvr = DvrService.instance;
  late Directory dir, usb;
  late Player player;
  const url = 'http://proveedor.example/live/u/p/7.ts';
  final realStart = dvr.relayStart, realStop = dvr.relayStop;
  final realBusy = dvr.relayBusy, realFree = dvr.freeSpace;

  setUpAll(MediaKit.ensureInitialized);
  setUp(() {
    dir = Directory.systemTemp.createTempSync('privada');
    usb = Directory('${dir.path}/usb/recordings');
    player = Player();
    DvrService.canMuxOverride = false;
    SharedPreferences.setMockInitialValues({'rec_location': usb.path});
    dvr
      ..internalDirectory = (() async => Directory('${dir.path}/app')
        ..createSync(recursive: true))
      ..freeSpace = ((_) async => 50 * 1024 * 1024 * 1024)
      ..relayStart = ((u, p, r) async {
        File(p).writeAsBytesSync(List.filled(188 * 10, 0x47));
        return true;
      })
      ..relayStop = ((_) async => 1880)
      ..relayBusy = (_) => false;
  });
  tearDown(() async {
    if (dvr.isRecording) await dvr.stop(null);
    DvrService.canMuxOverride = null;
    dvr
      ..relayStart = realStart
      ..relayStop = realStop
      ..relayBusy = realBusy
      ..freeSpace = realFree
      ..internalDirectory = null;
    await player.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  /// Todo lo que hay en la unidad externa: nombres de archivo y contenido de
  /// lo que no es vídeo.
  String outside() {
    final out = StringBuffer();
    for (final f in usb.listSync(recursive: true)) {
      out.writeln(f.path.substring(usb.path.length));
      if (f is File && !f.path.endsWith('.ts')) out.writeln(f.readAsStringSync());
    }
    return out.toString();
  }

  test('canal normal: el archivo y la ficha dicen el canal y el programa (es '
      'su USB y quiere reconocerlo)', () async {
    await dvr.record(player,
        channelName: 'La 1 HD', programName: 'Telediario', relayUrl: url);
    expect(dvr.recordingLocked, isFalse);
    await dvr.stop(null);
    expect(outside(), contains('La_1_HD-'));
    expect(outside(), contains('Telediario'));
  });

  test('canal protegido: nombre de archivo neutro, y ni el canal ni el '
      'programa en nada de lo que queda fuera de la app', () async {
    await dvr.record(player,
        channelName: 'Canal Secreto',
        programName: 'Programa Privado',
        relayUrl: url,
        locked: true);
    expect(dvr.recordingLocked, isTrue);
    final path = dvr.activePath!;
    expect(path.split('/').last, startsWith('Grabacion-'));
    // También mientras se graba (la marca y la ficha ya están escritas).
    for (final when in ['grabando', 'cerrada']) {
      final all = outside();
      expect(all, isNot(contains('Secreto')), reason: when);
      expect(all, isNot(contains('Privado')), reason: when);
      expect(all, isNot(contains('Canal')), reason: when);
      expect(all, contains('"locked":true'), reason: when);
      if (when == 'grabando') await dvr.stop(null);
    }
    // En este aparato sí se sabe qué es (para enseñarlo tras el PIN).
    final r = (await dvr.listFast()).single;
    expect(r.card.locked, isTrue);
    expect(r.card.channel, 'Canal Secreto');
    expect(r.card.program, 'Programa Privado');
    expect(r.title, 'Grabacion');
    // Y esos nombres están dentro de la carpeta de la app.
    final private = Directory('${dir.path}/app/${DvrService.privateCards}');
    expect(private.listSync().single.path, startsWith('${dir.path}/app/'));
  });

  test('la protección no se pierde al apuntar por dónde se dejó o por qué '
      'terminó; y en otro aparato (sin la carpeta privada) no hay nombres',
      () async {
    await dvr.record(player,
        channelName: 'Canal Secreto', relayUrl: url, locked: true);
    final path = dvr.activePath!;
    await dvr.stop(null);
    RecordingCard.read(path)!
        .copyWith(watched: const Duration(minutes: 3))
        .write(path);
    expect(outside(), isNot(contains('Secreto')));
    expect(RecordingCard.read(path)!.locked, isTrue);
    expect(RecordingCard.read(path)!.end, RecordingEnd.stopped);
    // El USB en otra TV: la ficha sigue protegida y no sabe de nombres.
    RecordingCard.privateDir = '${dir.path}/otra';
    final other = RecordingCard.read(path)!;
    expect(other.locked, isTrue);
    expect(other.channel, isEmpty);
    expect(other.program, isEmpty);
  });

  test('borrarla borra también sus nombres guardados', () async {
    await dvr.record(player,
        channelName: 'Canal Secreto', relayUrl: url, locked: true);
    await dvr.stop(null);
    final private = Directory('${dir.path}/app/${DvrService.privateCards}');
    expect(private.listSync(), hasLength(1));
    expect(await dvr.delete((await dvr.listFast()).single), isTrue);
    expect(private.listSync(), isEmpty);
    expect(usb.listSync(), isEmpty);
  });
}
