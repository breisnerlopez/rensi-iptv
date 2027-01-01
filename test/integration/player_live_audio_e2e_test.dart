import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/player_state.dart';

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

/// Un canal con español e inglés que manda 20 s de golpe y luego va a su ritmo,
/// como los proveedores.
class _DosPistas extends DirectoDePrueba {
  _DosPistas(super.tester);

  bool _fin = false;
  int _abiertas = 0;

  /// Antes de cerrar el reproductor: escribir en una conexión que mpv acaba de
  /// soltar rompe la prueba desde dentro de `dart:io`.
  Future<void> para() async {
    _fin = true;
    await hasta(() => _abiertas == 0, 5);
  }

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    if (_fin) return r.response.close().catchError((_) {});
    peticiones++;
    _abiertas++;
    final clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();
    final segundo = clip.length ~/ 60;
    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.bufferOutput = false;
    var fuera = false;
    unawaited(r.response.done.then((_) {}, onError: (_) {}).whenComplete(() {
      fuera = true;
    }));
    try {
      r.response.add(Uint8List.sublistView(clip, 0, segundo * 20));
      for (var i = 20; i < 60; i++) {
        await r.response.flush();
        // Fuera del reloj de la prueba.
        await Zone.root.run(
            () => Future<void>.delayed(const Duration(milliseconds: 250)));
        if (fuera || _fin) break;
        if (i % 4 != 0) {
          i--;
          continue;
        }
        r.response
            .add(Uint8List.sublistView(clip, segundo * i, segundo * (i + 1)));
      }
      if (!fuera) await r.response.close();
    } catch (_) {
    } finally {
      _abiertas--;
    }
  }

  Future<String> lee(String propiedad) async =>
      (await tester.runAsync(() =>
          MpvProperties.read(sonido.motor!, propiedad)
              .timeout(const Duration(seconds: 2), onTimeout: () => ''))) ??
      '';

  /// Segundos reales hasta que el sonido avanza, sin contar lo que ya sonaba.
  Future<double> hastaQueSuene(int limite) async {
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < limite) {
      final a = double.tryParse(await lee('audio-pts'));
      await hasta(() => false, 1);
      final b = double.tryParse(await lee('audio-pts'));
      if (a != null && b != null && b > a) break;
    }
    return reloj.elapsedMilliseconds / 1000;
  }

  void elige(String id) => EventBus().emit('audio_track_changed',
      PlayerState.audios.firstWhere((t) => t.id == id, orElse: AudioTrack.no));
}

// Con el libmpv de verdad: de la pista que no está puesta no guarda nada, y de
// un canal no puede volver a pedirlo.
void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('sin audio y otra vez español: suena al momento, sin reabrir',
      (t) async {
    final d = _DosPistas(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    d.elige('no');
    await d.hasta(() => false, 3);
    expect(await d.lee('mute'), 'yes');
    expect(PlayerState.liveAudioOff.value, isTrue);
    final n = d.peticiones;
    d.elige('1');
    final tarda = await d.hastaQueSuene(30);
    debugPrint('VUELVE en $tarda s');
    expect(tarda, lessThan(4));
    expect(await d.lee('mute'), 'no');
    expect(PlayerState.liveAudioOff.value, isFalse);
    expect(d.peticiones, n);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('otra pista: suena enseguida y la imagen sigue', (t) async {
    final d = _DosPistas(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    d.elige('2');
    final tarda = await d.hastaQueSuene(30);
    debugPrint('OTRA en $tarda s, ${d.peticiones} peticiones');
    expect(tarda, lessThan(8));
    expect(await d.lee('aid'), '2');
    final antes = d.posicion;
    await d.hasta(() => false, 3);
    expect(d.posicion, greaterThan(antes + const Duration(seconds: 1)));
    expect(d.peticiones, 2);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 90)));

  testWidgets('con inglés preferido, el canal ya abre en inglés', (t) async {
    await UserPreferences.setAudioTrack('eng');
    final d = _DosPistas(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    final tarda = await d.hastaQueSuene(30);
    debugPrint('PREFERIDA en $tarda s');
    expect(await d.lee('aid'), '2');
    expect(tarda, lessThan(4));
    expect(d.peticiones, 1);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
