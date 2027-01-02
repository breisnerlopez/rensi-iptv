import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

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
  int aLaVez = 0, maxALaVez = 0, silencios = 0;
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
    var contada = true;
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
      // Hasta aquí emite. Terminar de cerrar tarda un instante, y el otro lado
      // ya ha visto el final y puede estar llamando de nuevo.
      aLaVez--;
      contada = false;
      if (!fuera) await r.response.close();
    } catch (_) {
    } finally {
      if (contada) aLaVez--;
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
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
  });
  tearDown(() async {
    await LiveRelay.stop();
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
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

/// El canal HLS abre, baja trozos y no pide la lista sin parar, se pida como se
/// pida: si parece un flujo continuo pasa por el relevo, que ve que no lo es y
/// lo manda directo (una petición de más, la suya).
void pruebaHls(String nombre,
    {required String ruta, required bool conLongitud}) {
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
        ' relevo=${lineas('relevo').length}');
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(3));
    expect(d.trozos, greaterThan(0));
    expect(d.listas - antes, lessThanOrEqualTo(4));
    expect(d.listas, lessThanOrEqualTo(9));
    expect(d.error(), isFalse);
    expect(lineas('relevo activo'), isEmpty);
    expect(lineas('relevo corte'), isEmpty);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}

enum PausaAlApagar { ninguna, sistema, usuario }

/// La TV se apaga (o se sale a INICIO) viendo un canal: la conexión con el
/// proveedor se cierra en 5 s y detrás no se abre otra; al volver, el canal
/// sigue solo, con una. Con la pausa del sistema (al apagar se pierde el
/// audio y pausa antes), igual. La del usuario se respeta un plazo (aquí 8 s
/// en vez de 90) y después también se suelta.
void pruebaApagar(String nombre, PausaAlApagar pausa) {
  preparaCortes();
  testWidgets(nombre, (t) async {
    PlayerWidget.debugUserPauseGrace = const Duration(seconds: 8);
    addTearDown(() {
      PlayerWidget.debugUserPauseGrace = null;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    final d = Proveedor(t, corte: 300, rafaga: 6);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 25);
    expect(d.aLaVez, 1);
    if (pausa != PausaAlApagar.ninguna) {
      await t.runAsync(() => pausa == PausaAlApagar.sistema
          ? d.sonido.pause()
          : d.sonido.motor!.pause());
      await d.hasta(() => false, 1);
      expect(d.aLaVez, 1, reason: 'en pausa sigue ocupando la conexión');
    }
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump();
    }
    final reloj = Stopwatch()..start();
    if (pausa == PausaAlApagar.usuario) {
      await d.hasta(() => d.aLaVez == 0, 5);
      expect(d.aLaVez, 1, reason: 'dentro del plazo conserva la pausa');
      expect(lineas('detras accion=espera'), hasLength(1));
      await d.hasta(() => d.aLaVez == 0, 8);
    } else {
      await d.hasta(() => d.aLaVez == 0, 5);
    }
    // ignore: avoid_print
    print('APAGAR pausa=${pausa.name} suelta_ms=${reloj.elapsedMilliseconds}');
    expect(d.aLaVez, 0, reason: 'la conexión se suelta');
    await d.hasta(() => false, 20);
    expect(d.peticiones, 1, reason: 'detrás no se pide nada');
    expect(d.aLaVez, 0);
    expect(lineas('detras accion=para'), hasLength(1));

    for (final s in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump();
    }
    await d.hasta(() => d.aLaVez == 1 && d.posicion.inSeconds >= 2, 25);
    final antes = d.posicion;
    await d.hasta(() => false, 3);
    expect(d.posicion, greaterThan(antes), reason: 'sigue solo');
    expect(d.sonido.motor!.state.playing, isTrue);
    expect(d.peticiones, 2, reason: 'una conexión nueva, y solo una');
    expect(d.maxALaVez, 1);
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}

/// Como un proveedor de verdad: cada conexión empieza con una RÁFAGA de
/// [rafaga] s de contenido ya emitido (el reproductor va eso por detrás del
/// directo) y sigue a tiempo real; y cierra cada [corte] s.
class Proveedor extends DirectoDePrueba {
  Proveedor(super.tester,
      {this.corte = 8, this.rafaga = 10, this.ritmo, this.calla = 0});

  /// Entrega a ráfagas: [pulso] s mandando y [pulso] s callado, sin cerrar.
  int pulso = 0;

  /// Como una reemisión por segmentos: el contenido sale de [segmentos] en
  /// [segmentos] s, y entre medias no hay nada nuevo para nadie (tampoco para
  /// una conexión recién abierta).
  int segmentos = 0;

  /// Al reconectar, lo que tarda el primer byte tras las cabeceras.
  int primerByte = 0;

  /// El canal se ha muerto: las conexiones abiertas dejan de mandar y las
  /// nuevas contestan 200 y nada más.
  bool muerto = false;

  /// El proveedor deja de servir el canal: corta lo abierto y a cada petición
  /// contesta 200 con esta página.
  String? pagina;

  /// La primera conexión, a los [enmudece] s, deja de mandar y se queda
  /// abierta 20 s (o hasta que la cierren).
  int enmudece = 0;

  /// Al reconectar, tras mandar la ráfaga se queda [calla] s sin mandar nada
  /// (con la conexión abierta) antes de seguir.
  final int calla;

  /// La ráfaga no llega de golpe sino a [ritmo] veces el tiempo real (una red
  /// lenta): mientras llega lo ya visto, al reproductor no le entra nada.
  final double? ritmo;

  final int corte, rafaga;
  final _clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();
  final _reloj = Stopwatch();
  int aLaVez = 0, maxALaVez = 0, silencios = 0;
  bool _fin = false;

  Future<void> para() async {
    _fin = true;
    await hasta(() => aLaVez == 0, 5);
  }

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    if (_fin) return r.response.close().catchError((_) {});
    peticiones++;
    if (estado != HttpStatus.ok) {
      r.response.statusCode = estado;
      return r.response.close().catchError((_) {});
    }
    if (pagina case final html?) {
      r.response.headers.contentType = ContentType.html;
      r.response.write(html);
      return r.response.close().catchError((_) {});
    }
    aLaVez++;
    if (aLaVez > maxALaVez) maxALaVez = aLaVez;
    _reloj.start();
    final porSegundo = _clip.length ~/ 60;
    int byte(int ms) {
      final b = ms * porSegundo ~/ 1000 ~/ 188 * 188;
      return b > _clip.length ? _clip.length : b;
    }

    r.response.headers.contentType = ContentType('video', 'mp2t');
    r.response.headers.chunkedTransferEncoding = false;
    r.response.persistentConnection = false;
    final s = await r.response.detachSocket();
    var fuera = false;
    // Se descuenta en cuanto el otro lado cierra, no cuando este bucle se
    // entera: si no, un cierre y una apertura seguidos parecen dos a la vez.
    var contada = true;
    void sale() {
      fuera = true;
      if (contada) aLaVez--;
      contada = false;
    }

    s.listen((_) {}, onDone: sale, onError: (_) => sale());
    var callado = false;
    final primera = peticiones == 1;
    final abierta = Stopwatch()..start();
    // Empieza en lo que se emitía hace [rafaga] s.
    var enviado = byte(_reloj.elapsedMilliseconds);
    try {
      while ((abierta.elapsed.inSeconds < corte || muerto) &&
          !fuera &&
          !_fin &&
          pagina == null) {
        if (muerto ||
            (pulso > 0 && (abierta.elapsed.inSeconds ~/ pulso).isOdd) ||
            (!primera && abierta.elapsed.inSeconds < primerByte)) {
          await Zone.root.run(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          continue;
        }
        var hasta = byte(_reloj.elapsedMilliseconds + rafaga * 1000);
        if (segmentos > 0) {
          final tramo = segmentos * 1000;
          hasta = byte(_reloj.elapsedMilliseconds ~/ tramo * tramo +
              rafaga * 1000);
        }
        if (ritmo != null) {
          final tope = enviado + (porSegundo * ritmo! / 10).round() ~/ 188 * 188;
          if (hasta > tope) hasta = tope;
        }
        if (hasta > enviado) {
          s.add(Uint8List.sublistView(_clip, enviado, hasta));
          enviado = hasta;
          await s.flush();
        }
        final muda = enmudece > 0 &&
            primera &&
            abierta.elapsed.inSeconds >= enmudece;
        if (!callado && (muda || (calla > 0 && !primera))) {
          callado = true;
          silencios++;
          final mudo = Stopwatch()..start();
          while (mudo.elapsed.inSeconds < (muda ? 20 : calla) && !fuera) {
            await Zone.root.run(() =>
                Future<void>.delayed(const Duration(milliseconds: 50)));
          }
          if (muda) break;
        }
        await Zone.root.run(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
      }
    } catch (_) {
    } finally {
      if (contada) aLaVez--;
      contada = false;
      s.destroy();
    }
  }
}
