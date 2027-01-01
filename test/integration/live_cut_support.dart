import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/playback/live_reconnect.dart';

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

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
    LiveReconnect.forgetSession();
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

/// Un canal HLS: una lista de diez trozos de 6 s, sin fin, y sus trozos.
class CanalHls extends DirectoDePrueba {
  CanalHls(super.tester, {required this.ruta, required this.conLongitud});

  /// Por dónde se pide la lista (con o sin `.m3u8`).
  final String ruta;

  /// La lista lleva `Content-Length`; si no, va a trozos.
  final bool conLongitud;
  final _clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();
  int listas = 0, trozos = 0;

  @override
  ContentItem contenido(String base) => liveItem('$base/$ruta', 'Canal');

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    final res = r.response;
    try {
      if (r.uri.path == '/${ruta.split('?').first}') {
        listas++;
        final lista = [
          '#EXTM3U',
          '#EXT-X-VERSION:3',
          '#EXT-X-TARGETDURATION:6',
          '#EXT-X-MEDIA-SEQUENCE:0',
          for (var i = 0; i < 10; i++) ...['#EXTINF:6.0,', '/t$i.ts'],
          '',
        ].join('\n').codeUnits;
        res.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        if (conLongitud) {
          res.contentLength = lista.length;
        } else {
          res.headers.chunkedTransferEncoding = true;
        }
        res.add(lista);
        return await res.close();
      }
      final n = int.tryParse(
          RegExp(r'^/t(\d+)\.ts$').firstMatch(r.uri.path)?[1] ?? '');
      if (n == null) {
        res.statusCode = HttpStatus.notFound;
        return await res.close();
      }
      trozos++;
      final trozo = _clip.length ~/ 10 ~/ 188 * 188;
      final parte = Uint8List.sublistView(_clip, trozo * n, trozo * (n + 1));
      res.headers.contentType = ContentType('video', 'mp2t');
      res.contentLength = parte.length;
      res.add(parte);
      await res.close();
    } catch (_) {}
  }
}

/// El canal HLS abre, baja trozos y no pide la lista sin parar. [red]: la
/// dirección parece un flujo continuo y hace falta la red de seguridad.
void pruebaHls(String nombre,
    {required String ruta, required bool conLongitud, bool red = false}) {
  preparaCortes();
  testWidgets(nombre, (t) async {
    final d = CanalHls(t, ruta: ruta, conLongitud: conLongitud);
    final reloj = Stopwatch()..start();
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 45);
    final abre = reloj.elapsedMilliseconds;
    final antes = d.listas;
    await d.hasta(() => false, 6);
    // ignore: avoid_print
    print('HLS ruta=$ruta longitud=$conLongitud abre_ms=$abre '
        'listas=${d.listas} listas_en_6s=${d.listas - antes} trozos=${d.trozos}'
        ' pos=${d.posicion.inMilliseconds}'
        ' internas=${lineas('reconexion_interna n=').length}'
        ' agotada=${lineas('reconexion_interna agotada').length}');
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(3));
    expect(d.trozos, greaterThan(0));
    expect(d.listas - antes, lessThanOrEqualTo(4));
    expect(d.error(), isFalse);
    if (red) {
      expect(lineas('reconexion_interna agotada'), hasLength(1));
    } else {
      // (Con la lista a trozos FFmpeg apunta alguna reposición suya al
      // refrescarla, con o sin nuestras opciones: lo que importa es el total.)
      expect(lineas('reconexion_interna agotada'), isEmpty);
      expect(d.listas, lessThanOrEqualTo(8));
    }
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}

/// Emite y, a los [calla] s, deja de mandar sin cerrar. La conexión siguiente
/// vuelve a emitir, sin callar.
class SeCalla extends DirectoDePrueba {
  SeCalla(super.tester, {this.calla = 8});

  final int calla;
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
    final primera = ++peticiones == 1;
    aLaVez++;
    if (aLaVez > maxALaVez) maxALaVez = aLaVez;
    _reloj.start();
    final porSegundo = _clip.length ~/ 60;
    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.headers.chunkedTransferEncoding = false;
    r.response.persistentConnection = false;
    // A pelo: callada no escribe, y solo así se entera de que el otro colgó.
    final s = await r.response.detachSocket();
    var fuera = false;
    s.listen((_) {}, onDone: () => fuera = true, onError: (_) => fuera = true);
    final abierta = Stopwatch()..start();
    try {
      while (!fuera && !_fin) {
        final callada = primera && abierta.elapsed.inSeconds >= calla;
        final hasta = ((_reloj.elapsedMilliseconds + 3000) * porSegundo ~/ 1000)
                ~/ 188 * 188;
        if (!callada && hasta > _enviado && _enviado < _clip.length) {
          final fin = hasta > _clip.length ? _clip.length : hasta;
          s.add(Uint8List.sublistView(_clip, _enviado, fin));
          _enviado = fin;
          await s.flush();
        }
        await Zone.root.run(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
      }
    } catch (_) {
    } finally {
      aLaVez--;
      s.destroy();
    }
  }
}
