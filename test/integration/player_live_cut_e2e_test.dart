import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/playback/live_reconnect.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

/// Un canal que emite a su ritmo y CIERRA la conexión cada [corte] segundos,
/// como hacen muchos proveedores. La conexión siguiente sigue por donde iba.
class _SeCorta extends DirectoDePrueba {
  _SeCorta(super.tester,
      {this.corte = 6, this.luego, this.aTrozos = false, this.basura = 0});

  /// Conexiones, tras la primera, que contestan 200 con algo que no es vídeo.
  final int basura;

  /// Con `Transfer-Encoding: chunked`; si no, hasta que se cierra la conexión.
  final bool aTrozos;

  final int corte;

  /// Lo que contesta a partir de la segunda conexión (p. ej. 403).
  final int? luego;
  final _clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();
  final _reloj = Stopwatch();
  int _enviado = 0;
  int aLaVez = 0, maxALaVez = 0;
  bool _fin = false;

  Future<void> para() async {
    _fin = true;
    await hasta(() => aLaVez == 0, 5);
  }

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    if (_fin) return r.response.close().catchError((_) {});
    peticiones++;
    if (luego != null && peticiones > 1) {
      r.response.statusCode = luego!;
      return r.response.close().catchError((_) {});
    }
    if (peticiones > 1 && peticiones <= 1 + basura) {
      r.response.headers.contentType = ContentType.html;
      r.response.write('<html>${'no es un canal ' * 400}</html>');
      return r.response.close().catchError((_) {});
    }
    aLaVez++;
    if (aLaVez > maxALaVez) maxALaVez = aLaVez;
    _reloj.start();
    final porSegundo = _clip.length ~/ 60;
    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.bufferOutput = false;
    r.response.headers.chunkedTransferEncoding = aTrozos;
    r.response.persistentConnection = false;
    var fuera = false;
    unawaited(r.response.done.then((_) {}, onError: (_) {}).whenComplete(() {
      fuera = true;
    }));
    final abierta = Stopwatch()..start();
    try {
      while (abierta.elapsed.inSeconds < corte && !fuera && !_fin) {
        // Tres segundos por delante del reloj, y ni un byte repetido.
        final hasta = ((_reloj.elapsedMilliseconds + 3000) * porSegundo ~/ 1000)
                ~/ 188 * 188;
        if (hasta > _enviado && _enviado < _clip.length) {
          final fin = hasta > _clip.length ? _clip.length : hasta;
          r.response.add(Uint8List.sublistView(_clip, _enviado, fin));
          _enviado = fin;
          await r.response.flush();
        }
        await Zone.root.run(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
      }
      if (!fuera) await r.response.close();
    } catch (_) {
    } finally {
      aLaVez--;
    }
  }
}

List<String> _lineas(String que) => [
      for (final l in LiveEvents.instance.lines)
        if (l.contains(' $que')) l,
    ];

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() async {
    await setUpHarness();
    LiveEvents.instance.clear();
    LiveReconnect.options = LiveReconnect.standard;
  });
  tearDown(() async {
    LiveReconnect.options = LiveReconnect.standard;
    await tearDownHarness();
  });

  /// Ve el canal [segundos] y devuelve la posición más baja a la que volvió
  /// después de haber pasado de 5 s (una recarga la devuelve a cero).
  Future<Duration> ve(_SeCorta d, int segundos) async {
    await d.hasta(() => d.posicion.inSeconds >= 5, 20);
    var minima = d.posicion;
    final reloj = Stopwatch()..start();
    while (reloj.elapsed.inSeconds < segundos) {
      await d.hasta(() => false, 1);
      if (d.posicion < minima) minima = d.posicion;
    }
    return minima;
  }

  testWidgets('el servidor cierra la conexión cada 6 s: el canal sigue en el '
      'mismo flujo, sin fin ni recarga, y con una conexión a la vez', (t) async {
    final d = _SeCorta(t);
    await d.abre();
    final minima = await ve(d, 20);
    debugPrint('CORTES con=${d.peticiones} minima=${minima.inMilliseconds}'
        ' pos=${d.posicion.inMilliseconds}'
        ' internas=${_lineas('reconexion_interna').length}'
        ' fines=${_lineas('fin_de_flujo').length}');
    expect(d.peticiones, greaterThanOrEqualTo(3));
    expect(d.maxALaVez, 1);
    expect(_lineas('fin_de_flujo'), isEmpty);
    expect(_lineas('reapertura'), isEmpty);
    expect(_lineas('reconexion_interna'), isNotEmpty);
    expect(minima, greaterThanOrEqualTo(const Duration(seconds: 5)));
    expect(d.posicion, greaterThan(const Duration(seconds: 20)));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('como era antes (sin reponer la conexión): cada cierre es un fin '
      'de flujo y una recarga entera', (t) async {
    LiveReconnect.options = '';
    final d = _SeCorta(t);
    await d.abre();
    await ve(d, 20);
    final recargas = [
      for (final l in _lineas('recarga ms='))
        int.parse(RegExp(r'ms=(\d+)').firstMatch(l)![1]!),
    ];
    debugPrint('ANTES con=${d.peticiones} fines='
        '${_lineas('fin_de_flujo').length} recargas_ms=$recargas');
    expect(_lineas('fin_de_flujo'), isNotEmpty);
    expect(_lineas('reconexion_interna'), isEmpty);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));

  // FFmpeg 6.0 (`http.c`): el último trozo de un cuerpo `chunked` devuelve 0 y
  // no pasa por el bucle de reconexión. Hasta que el motor lo haga, ese cierre
  // sigue siendo un fin de flujo; queda apuntado con lo que tarda la recarga.
  testWidgets('cierre limpio de un cuerpo a trozos (chunked): todavía es un fin '
      'de flujo, y la recarga queda medida en el registro', (t) async {
    final d = _SeCorta(t, aTrozos: true);
    await d.abre();
    await ve(d, 16);
    final recargas = [
      for (final l in _lineas('recarga ms='))
        int.parse(RegExp(r'ms=(\d+)').firstMatch(l)![1]!),
    ];
    debugPrint('TROZOS con=${d.peticiones} fines='
        '${_lineas('fin_de_flujo').length} recargas_ms=$recargas'
        ' internas=${_lineas('reconexion_interna').length}');
    expect(_lineas('fin_de_flujo'), isNotEmpty);
    expect(recargas, isNotEmpty);
    expect(d.maxALaVez, 1);
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));

  testWidgets('si al cerrar el servidor pasa a contestar 403, no se insiste en '
      'bucle', (t) async {
    final d = _SeCorta(t, luego: HttpStatus.forbidden);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    await d.hasta(() => d.error(), 60);
    final alParar = d.peticiones;
    debugPrint('403 con=$alParar error=${d.error()}'
        ' internas=${_lineas('reconexion_interna').length}');
    expect(d.error(), isTrue);
    expect(alParar, lessThanOrEqualTo(12));
    await d.hasta(() => false, 8);
    expect(d.peticiones, alParar, reason: 'parado, ya no pide más');
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));

  testWidgets('tras un corte, una recarga que no trae vídeo («Failed to '
      'recognize file format») no saca la pantalla de error: vuelve sola',
      (t) async {
    final d = _SeCorta(t, aTrozos: true, basura: 2);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    // Corte a los 6 s, dos recargas con basura y, a la tercera, el canal.
    await d.hasta(() => d.peticiones >= 4 && d.posicion.inSeconds >= 2, 60);
    await d.hasta(() => false, 2);
    debugPrint('BASURA con=${d.peticiones} error=${d.error()}'
        ' pos=${d.posicion.inMilliseconds}');
    expect(d.peticiones, greaterThanOrEqualTo(4));
    expect(d.error(), isFalse);
    expect(d.posicion, greaterThan(const Duration(seconds: 1)));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));

  testWidgets('con la pantalla de error delante nada reabre ni suena por '
      'detrás', (t) async {
    final d = _SeCorta(t, luego: HttpStatus.forbidden);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 20);
    await d.hasta(() => d.error(), 60);
    expect(d.error(), isTrue);
    await d.hasta(() => false, 3);
    final antes = d.peticiones;
    final parado = d.posicion;
    // Lo que hacía la vuelta de la red con el reproductor parado.
    // ignore: avoid_dynamic_calls
    await t.runAsync(() async =>
        (t.state(find.byType(PlayerWidget)) as dynamic).debugReopen());
    await d.hasta(() => false, 6);
    expect(d.peticiones, antes);
    expect(d.error(), isTrue);
    expect(d.posicion, parado, reason: 'nada avanza por detrás');
    expect(_lineas('reapertura descartada'), isNotEmpty);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
