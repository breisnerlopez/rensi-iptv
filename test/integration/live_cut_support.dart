import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/playback/live_reconnect.dart';

import 'harness.dart';
import 'live_server_support.dart';

/// Un canal que emite a su ritmo y CIERRA la conexión cada [corte] segundos,
/// como hacen muchos proveedores. La conexión siguiente sigue por donde iba.
class SeCorta extends DirectoDePrueba {
  SeCorta(super.tester,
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

List<String> lineas(String que) => [
      for (final l in LiveEvents.instance.lines)
        if (l.contains(' $que')) l,
    ];


/// Cada prueba va en su archivo: en este banco, el reproductor que se abre justo
/// después de cerrar otro en el mismo proceso a veces no llega a abrir.
void preparaCortes() {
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
}

/// Ve el canal [segundos] y devuelve la posición más baja a la que volvió
/// después de haber pasado de 5 s (una recarga la devuelve a cero).
Future<Duration> ve(SeCorta d, int segundos) async {
  await d.hasta(() => d.posicion.inSeconds >= 5, 20);
  var minima = d.posicion;
  final reloj = Stopwatch()..start();
  while (reloj.elapsed.inSeconds < segundos) {
    await d.hasta(() => false, 1);
    if (d.posicion < minima) minima = d.posicion;
  }
  return minima;
}
