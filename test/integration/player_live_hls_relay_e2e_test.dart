// R4, de punta a punta con mpv: un canal HLS en directo (lista que avanza y
// trozos MPEG-TS) por el relevo, con el interruptor encendido.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

import 'live_cut_support.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

/// Un canal HLS en directo: trozos de 3 s del clip de 60 s, de los que la
/// lista enseña los cinco últimos; sale uno nuevo cada 3 s.
class HlsVivo extends DirectoDePrueba {
  HlsVivo(super.tester);

  static const objetivo = 3, total = 20, ventana = 5;
  final _clip = File('test/fixtures/directo_dos_pistas.ts').readAsBytesSync();
  final _reloj = Stopwatch();
  int listas = 0, aLaVez = 0, maxALaVez = 0;
  final pedidos = <int>[];
  final cuandoLista = <int>[];

  int get _ultimo {
    final n = ventana - 1 + _reloj.elapsed.inSeconds ~/ objetivo;
    return n < total - 1 ? n : total - 1;
  }

  @override
  ContentItem contenido(String base) => liveItem('$base/canal.m3u8', 'Canal');

  bool _fin = false;
  int _enCurso = 0;

  /// Deja de servir (lo que llegue se cierra sin más) y espera a que acabe
  /// lo que estuviera a medias: así nada se escribe con el otro lado ya ido.
  Future<void> para() async {
    _fin = true;
    await hasta(() => _enCurso == 0, 5);
  }

  @override
  Future<void> sirve(HttpRequest r, Uint8List _) async {
    if (_fin) return r.response.close().catchError((_) {});
    _enCurso++;
    try {
      await _sirve(r);
    } finally {
      _enCurso--;
    }
  }

  Future<void> _sirve(HttpRequest r) async {
    _reloj.start();
    aLaVez++;
    if (aLaVez > maxALaVez) maxALaVez = aLaVez;
    final res = r.response;
    var contada = true;
    // Una petición cuenta desde que llega hasta justo antes de entregar lo
    // último: así dos seguidas nunca se pisan por cómo se cuenta (el otro
    // lado no puede pedir la siguiente sin haberlo recibido todo), y dos a la
    // vez sí.
    Future<void> acaba(List<int> ultimo) async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      aLaVez--;
      contada = false;
      res.add(ultimo);
      await res.close();
    }

    try {
      final n = int.tryParse(
          RegExp(r'^/t(\d+)\.ts$').firstMatch(r.uri.path)?[1] ?? '');
      if (n == null) {
        listas++;
        cuandoLista.add(_reloj.elapsedMilliseconds);
        final ultimo = _ultimo;
        res.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        final lista = [
          '#EXTM3U',
          '#EXT-X-VERSION:3',
          '#EXT-X-TARGETDURATION:$objetivo',
          '#EXT-X-MEDIA-SEQUENCE:${ultimo - ventana + 1}',
          for (var i = ultimo - ventana + 1; i <= ultimo; i++) ...[
            '#EXTINF:$objetivo.0,',
            't$i.ts',
          ],
          '',
        ].join('\n').codeUnits;
        return await acaba(lista);
      }
      pedidos.add(n);
      final trozo = _clip.length ~/ total ~/ 188 * 188;
      final parte = Uint8List.sublistView(_clip, trozo * n, trozo * (n + 1));
      res.headers.contentType = ContentType('video', 'mp2t');
      res.contentLength = parte.length;
      final medio = parte.length ~/ 2;
      res.add(Uint8List.sublistView(parte, 0, medio));
      await res.flush();
      await acaba(Uint8List.sublistView(parte, medio));
    } catch (_) {
    } finally {
      if (contada) aLaVez--;
    }
  }
}

void main() {
  preparaCortes();
  setUp(() => LiveRelay.hls = true);
  tearDown(() => LiveRelay.hls = false);

  testWidgets(
      'un canal HLS por el relevo se ve: el relevo pide la lista y los trozos '
      'de uno en uno, y el reproductor recibe el flujo seguido',
      (t) async {
    final d = HlsVivo(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 12, 60);
    final segundos = d._reloj.elapsedMilliseconds / 1000;
    // ignore: avoid_print
    print('HLS-RELEVO pos=${d.posicion.inMilliseconds} listas=${d.listas} '
        'trozos=${d.pedidos} a_la_vez=${d.maxALaVez} en_s=$segundos '
        'relevo=${lineas('relevo').length}');
    expect(d.error(), isFalse);
    expect(lineas('relevo activo'), hasLength(1));
    expect(lineas('relevo directo'), isEmpty, reason: 'no va por fuera');
    expect(lineas('relevo corte'), isEmpty);
    expect(lineas('relevo espera'), isEmpty);
    expect(d.maxALaVez, 1, reason: 'nunca dos peticiones a la vez');
    expect(d.pedidos,
        [for (var i = 0; i < d.pedidos.length; i++) d.pedidos.first + i],
        reason: 'cada trozo una vez y en orden');
    expect(d.pedidos.first, HlsVivo.ventana - 3, reason: 'tres desde el final');
    for (var i = 1; i < d.cuandoLista.length; i++) {
      expect(d.cuandoLista[i] - d.cuandoLista[i - 1],
          greaterThanOrEqualTo(HlsVivo.objetivo * 1000 - 50));
    }
    expect(d.listas, lessThanOrEqualTo(segundos / HlsVivo.objetivo + 1));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
