import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';
import 'package:rensi_iptv/services/player_state.dart';

import 'harness.dart';
import 'live_cut_support.dart' show lineas;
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

  @override
  List<ContentItem> cola(ContentItem item, String base) =>
      [item, liveItem('$base/otro.ts', 'Otro')];

  /// Con la máquina cargada mpv puede tardar en contestar: se insiste.
  Future<String> lee(String propiedad) async {
    for (var i = 0; i < 5; i++) {
      final v = await tester.runAsync(() =>
          MpvProperties.read(sonido.motor!, propiedad)
              .timeout(const Duration(seconds: 2), onTimeout: () => ''));
      if (v != null && v.isNotEmpty) return v;
    }
    return '';
  }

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
      PlayerState.audios.firstWhere((t) => t.id == id,
          orElse: () => id == 'auto' ? AudioTrack.auto() : AudioTrack.no()));
}

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() async {
    await setUpHarness();
    LiveEvents.instance.clear();
  });
  tearDown(tearDownHarness);

  testWidgets('de «Pista 1» a «Automático», que es la misma: no se reabre',
      (t) async {
    final d = _DosPistas(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    expect(await d.lee('aid'), '1');
    d.elige('1');
    await d.hasta(() => false, 2);
    final antes = d.posicion;
    d.elige('auto');
    await d.hasta(() => false, 4);
    // No por peticiones: el servidor de esta prueba calla a ratos, y el FFmpeg
    // de escritorio (7.1) repone también eso; el del motor (6.0), no.
    expect(lineas('reapertura n='), isEmpty);
    expect(lineas('pista reabre'), isEmpty);
    expect(await d.lee('aid'), '1');
    expect(d.posicion, greaterThan(antes + const Duration(seconds: 2)));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 90)));
}
