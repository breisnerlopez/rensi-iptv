// La línea de arranque `registerCompanionArea()` con el receptor de verdad en
// 127.0.0.1: con «Conectar el móvil» encendido, una orden del móvil llega a
// la app; apagado (así nace), la TV contesta `off`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/services/cast/cast_sender_channel.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';
import 'package:rensi_iptv/services/local_hub/hub_client.dart';
import 'package:rensi_iptv/widgets/cast/cast_receiver_runtime.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/commands/areas/companion_tv_harness.dart' show MemoryTrust;
import 'harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CastReceiverRuntime? tv0;
  late CastReceiverRuntime tv;
  HubClient? phone;

  Future<void> boot({required bool on}) async {
    await setUpHarness(prefs: {'companion_control': on});
    HttpOverrides.global = null;
    registerCompanionArea(); // la línea de main.dart (repetirla no hace nada)
    registerCompanionArea();
    tv = tv0 = CastReceiverRuntime(
      navigator: () => null,
      advertise: false,
      useTls: false,
      preferredPort: 0,
      commands: AppCommands(),
    );
    await tv.ensureStarted();
    expect(tv.port, greaterThan(0));
    expect(tv.companionOn, on);
    final client = phone = HubClient(
      newChannel: CastSenderChannel.new,
      trust: MemoryTrust(),
      identity: const HubIdentity(name: 'Pixel de Ana', deviceId: 'movil-1'),
      attempts: 1,
      connectTimeout: const Duration(seconds: 2),
      replyTimeout: const Duration(seconds: 4),
    );
    await client.connect(CastDevice(
        name: 'Salón',
        host: '127.0.0.1',
        port: tv.port,
        tvId: tv.tvId,
        secure: false));
    expect(await client.pair(tv.pin), isNotNull, reason: 'empareja');
  }

  tearDown(() async {
    await phone?.close();
    phone = null;
    final started = tv0;
    tv0 = null;
    if (started == null) return;
    await started.stop();
    await tearDownHarness();
  });

  test('la línea se registra una sola vez', () {
    registerCompanionArea();
    final n = CastReceiverRuntime.areas.length;
    registerCompanionArea();
    expect(CastReceiverRuntime.areas.length, n);
    expect(
        CastReceiverRuntime.areas
            .where((a) => a.names.contains(TextCommands.state)),
        hasLength(1));
  });

  test('apagado (como nace): la orden del móvil recibe `off`', () async {
    await boot(on: false);
    final r = await phone!.call(TextCommands.state);
    expect(r['ok'], isFalse);
    expect(r['e'], CommandError.off);
  });

  test('encendido: la orden del móvil llega a la app y contesta', () async {
    await boot(on: true);
    final r = await phone!.call(TextCommands.state);
    expect(r['e'], isNot(CommandError.off));
    expect(r['e'], isNot(CommandError.unknown));
    expect(r['ok'], isTrue, reason: '$r');
    // Apagarlo después vale desde la siguiente orden, sin reiniciar nada.
    await (await SharedPreferences.getInstance())
        .setBool('companion_control', false);
    final after = await phone!.call(TextCommands.state);
    expect(after['e'], CommandError.off);
  });
}
