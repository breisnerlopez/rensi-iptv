import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rensi_iptv/models/content_type.dart' as app;
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/audio_handler.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

import 'decoder_session_support.dart';
import 'live_server_support.dart' show SinSonido;

/// Sirve 40 s por rangos, casi al ritmo de verlos. [corta] deja a medias el
/// episodio 1 y lo rechaza; el 2 sigue abriendo.
class _Serie {
  _Serie(this._server, this._clip) {
    _server.listen((r) => unawaited(_sirve(r)));
  }
  final HttpServer _server;
  final Uint8List _clip;
  final pedidos = <String>[];
  bool corta = false;

  String url(int episodio) =>
      'http://127.0.0.1:${_server.port}/e$episodio.mp4';

  Future<void> _sirve(HttpRequest r) async {
    pedidos.add(r.uri.path);
    bool cortado() => corta && r.uri.path == '/e1.mp4';
    final socket = await r.response.detachSocket(writeHeaders: false);
    unawaited(socket.drain<void>().catchError((_) {}));
    try {
      if (cortado()) return;
      final desde = int.parse(RegExp(r'bytes=(\d+)-')
              .firstMatch(r.headers.value('range') ?? '')?[1] ??
          '0');
      socket.write('HTTP/1.1 206 X\r\nContent-Type: video/mp4\r\n'
          'Accept-Ranges: bytes\r\nConnection: close\r\n'
          'Content-Length: ${_clip.length - desde}\r\n'
          'Content-Range: bytes $desde-${_clip.length - 1}/${_clip.length}'
          '\r\n\r\n');
      final trozo = _clip.length ~/ 200; // 0,2 s de vídeo
      for (var i = desde; i < _clip.length && !cortado(); i += trozo) {
        socket.add(Uint8List.sublistView(
            _clip, i, i + trozo > _clip.length ? _clip.length : i + trozo));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    } catch (_) {
    } finally {
      socket.destroy();
    }
  }
}

// En una TV la sesión del decodificador se entera antes que el reproductor de que
// mpv ha pasado al archivo siguiente.
void main() {
  setUpDecoderSessionTest();

  testWidgets('un corte a mitad sigue en el mismo episodio; el final, no',
      (tester) async {
    HttpOverrides.global = null;
    GetIt.instance.registerSingleton<MyAudioHandler>(SinSonido());
    final serie = (await tester.runAsync(() async => _Serie(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        await File('test/fixtures/pelicula_40s.mp4').readAsBytes())))!;
    addTearDown(() => serie._server.close(force: true));
    final fines = <Object?>[];
    final sub =
        EventBus().on<dynamic>('cast_player_completed').listen(fines.add);
    addTearDown(sub.cancel);
    PlayerLinks.httpStatus = (_, __, ___) async => null;
    final cola = [
      for (var i = 1; i <= 2; i++)
        clipItem('e$i', serie.url(i), app.ContentType.series),
    ];
    await playInWidget(tester, cola, deviceInfo: hisense);
    await until(tester, () => position.inSeconds >= 4);
    final corte = position;
    serie.corta = true;
    final hasta = serie.pedidos.length;
    // FFmpeg insiste por su cuenta; agotado, mpv lo da por terminado.
    var terminado = 0;
    final fin = port.player.stream.completed.listen((c) {
      if (c) terminado = serie.pedidos.length;
    });
    addTearDown(fin.cancel);
    await until(tester, () => terminado > 0, seconds: 90);
    expect(terminado, greaterThan(0));
    await until(tester, () => PlayerState.currentIndex != 0, seconds: 3);
    expect(PlayerState.currentIndex, 0);
    expect(
        serie.pedidos.skip(hasta).where((p) => p == '/e1.mp4'), isNotEmpty);
    serie.corta = false;
    await until(tester, () => port.player.state.playing && position.inSeconds >= 12);
    debugPrint('SERIE corte en $corte, sigue en $position, ${serie.pedidos}');
    expect(PlayerState.currentContent?.id, 'e1');
    expect(position.inSeconds, greaterThanOrEqualTo(12));
    expect(fines, isEmpty, reason: 'un corte no es el final');

    await tester.runAsync(
        () => port.player.seek(const Duration(seconds: 38)));
    await until(tester, () => PlayerState.currentIndex == 1, seconds: 60);
    expect(PlayerState.currentIndex, 1, reason: 'el final sí pasa');
    expect(fines, ['e1']);
    await finish(tester);
  }, timeout: const Timeout(Duration(seconds: 240)));
}
