// El aviso de «poco espacio» del retroceso, con el libmpv de verdad: se da
// cuando el canal ya se ve, una vez, también si el sitio se acaba con el canal
// abierto (en la memoria de la app o en el USB), y otra vez si volvió a haber
// sitio y se acaba de nuevo.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_host.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/playback/timeshift/live_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mb = 1024 * 1024;
const gb = 1024 * mb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('poco espacio: se dice con el canal ya a la vista, una vez; y de '
      'nuevo si volvió el sitio y se acaba otra vez (también en el USB)',
      () async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    final clip = File('test/fixtures/directo_16s.ts').readAsBytesSync();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      r.response.headers.contentType = ContentType('video', 'mp2t');
      r.response.bufferOutput = false;
      const parts = 160;
      final step = (clip.length / parts).ceil() ~/ 188 * 188 + 188;
      try {
        for (var at = 0; at < clip.length; at += step) {
          final end = at + step > clip.length ? clip.length : at + step;
          r.response.add(clip.sublist(at, end));
          await r.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await Future<void>.delayed(const Duration(seconds: 30));
      } catch (_) {}
    });
    final internal = Directory.systemTemp.createTempSync('aviso_interna');
    final usbDir = Directory.systemTemp.createTempSync('aviso_usb');
    addTearDown(() {
      for (final d in [internal, usbDir]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });
    var free = 900 * mb; // como `qa_pref qa_free_mb=900`
    LiveStore.debugReset();
    LiveShiftHost.debugResetNotices();
    LiveShiftHost.settle = const Duration(milliseconds: 300);
    LiveShiftSession.directoryOverride = () async => internal;
    LiveShiftSession.freeSpaceOverride = (_) async => free;
    addTearDown(() {
      LiveShiftSession.directoryOverride = null;
      LiveShiftSession.freeSpaceOverride = null;
      LiveShiftHost.settle = const Duration(milliseconds: 1500);
      LiveShiftHost.debugResetNotices();
      LiveStore.debugReset();
      liveShiftLimit.value = null;
    });
    MediaKit.ensureInitialized();
    Future<void> wait(double s) =>
        Future<void>.delayed(Duration(milliseconds: (s * 1000).round()));

    /// Un canal: su reproductor y su retroceso, como en `PlayerWidget`.
    Future<(Player, LiveShiftHost, List<LiveShiftNotice>)> channel() async {
      final player = Player();
      final mpv = player.platform as NativePlayer;
      await mpv.setProperty('ao', 'null');
      await mpv.setProperty('vo', 'null');
      await mpv.setProperty('cache', 'yes');
      await mpv.setProperty('cache-pause', 'no');
      final media = Media('http://127.0.0.1:${server.port}/c.ts');
      final seen = <LiveShiftNotice>[];
      final host = LiveShiftHost(
        player: player,
        isLive: true,
        onReopen: () => unawaited(player.open(media, play: true)),
        onNotice: seen.add,
      );
      await host.prepare();
      expect(seen, isEmpty, reason: 'antes de abrir el canal no se dice nada');
      await player.open(media, play: true);
      return (player, host, seen);
    }

    Future<void> close((Player, LiveShiftHost, List<LiveShiftNotice>) c) async {
      await c.$2.dispose();
      await c.$1.dispose();
      await wait(0.5);
    }

    // 1. Sin sitio al abrir: el aviso llega cuando el canal ya se ve.
    final a = await channel();
    expect(liveShiftLimit.value, LiveShiftLimit.noSpace);
    for (var i = 0; i < 60 && a.$3.isEmpty; i++) {
      await wait(0.25);
    }
    expect(a.$3, [LiveShiftNotice.noSpace]);
    expect(a.$2.state.value?.inMemory, isTrue, reason: 'ya había imagen');
    await close(a);

    // 2. El canal siguiente, igual de justo: no se repite.
    final b = await channel();
    await wait(6);
    expect(b.$2.state.value?.inMemory, isTrue);
    expect(b.$3, isEmpty);
    await close(b);

    // 3. Vuelve a haber sitio: cabe en disco, sin aviso…
    free = 50 * gb;
    final c = await channel();
    await wait(5);
    expect(c.$2.active, isTrue);
    expect(c.$3, isEmpty);
    // …y se acaba con el canal abierto: se dice otra vez.
    free = 300 * mb;
    for (var i = 0; i < 80 && c.$3.isEmpty; i++) {
      await wait(0.25);
    }
    expect(c.$3, [LiveShiftNotice.noSpace]);
    await close(c);

    // 4. Lo mismo guardando en el USB: se llena con el canal abierto.
    free = 50 * gb;
    LiveStore.scanOverride = () async => StoreScan(usb: [
          StoreVolume(
              id: '1A2B-3C4D',
              label: 'Pendrive',
              cachePath: '${usbDir.path}/cache'),
        ]);
    LiveStore.speedOverride = (_) async => 20.0 * mb;
    LiveStore.limitProbeOverride = (_) async => false;
    final u = await channel();
    await wait(5);
    expect(u.$2.active, isTrue);
    expect(LiveStore.status.value!.kind, StoreKind.usb);
    expect(u.$3, isEmpty);
    free = 100 * mb;
    for (var i = 0; i < 80 && u.$3.isEmpty; i++) {
      await wait(0.25);
    }
    expect(u.$3, [LiveShiftNotice.noSpace]);
    await close(u);

    // 5. Se saca el USB con el canal abierto: se dice. Se vuelve a poner, se
    // vuelve a guardar en él y se saca otra vez: se dice OTRA vez.
    free = 50 * gb;
    for (var time = 0; time < 2; time++) {
      final scan = LiveStore.scanOverride;
      LiveStore.debugReset(); // como volver a enchufarlo
      LiveStore.scanOverride = scan;
      LiveStore.speedOverride = (_) async => 20.0 * mb;
      LiveStore.limitProbeOverride = (_) async => false;
      final r = await channel();
      await wait(5);
      expect(r.$2.active, isTrue, reason: 'vez ${time + 1}');
      expect(LiveStore.status.value!.kind, StoreKind.usb);
      expect(r.$3, isEmpty);
      LiveStore.debugEject();
      for (var i = 0; i < 80 && r.$3.isEmpty; i++) {
        await wait(0.25);
      }
      expect(r.$3, [LiveShiftNotice.storageLost], reason: 'vez ${time + 1}');
      await close(r);
    }

    // 6. «Almacenamiento USB» elegido y ninguno conectado (p. ej. la copia
    // restaurada en otro aparato): guarda en la interna y lo dice, con el
    // canal ya a la vista, UNA vez por sesión de la app.
    LiveStore.debugReset();
    LiveShiftHost.debugResetNotices();
    SharedPreferences.setMockInitialValues({'store_place': 'usb'});
    for (var time = 0; time < 2; time++) {
      final n = await channel();
      for (var i = 0; i < 40 && (time == 0 && n.$3.isEmpty); i++) {
        await wait(0.25);
      }
      if (time == 1) await wait(5);
      expect(n.$2.active, isTrue, reason: 'el retroceso está entero');
      expect(LiveStore.status.value!.kind, StoreKind.internal);
      expect(n.$3, time == 0 ? [LiveShiftNotice.usbMissing] : isEmpty,
          reason: 'canal ${time + 1}');
      await close(n);
    }
  }, timeout: const Timeout(Duration(seconds: 300)));
}
