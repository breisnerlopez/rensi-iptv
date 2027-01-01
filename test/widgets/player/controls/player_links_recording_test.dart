// Mientras el relevo graba un canal, nadie más abre una conexión con el
// proveedor para ese canal: ni siquiera la pregunta de diagnóstico («¿por qué
// falla?»), que es una petición directa y contaría como segunda conexión.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/open/open_failure.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';

void main() {
  const url = 'http://proveedor.example/live/u/p/7.ts';
  final realAsker = PlayerLinks.asker, realThere = PlayerLinks.recordingThere;
  tearDown(() {
    PlayerLinks.asker = realAsker;
    PlayerLinks.recordingThere = realThere;
  });

  test('grabando ese canal: 0 preguntas al proveedor, y se trata como un '
      'fallo pasajero; sin grabar (u otro canal), se pregunta', () async {
    final asked = <String>[];
    PlayerLinks.asker = (u, agent, within) async {
      asked.add(u);
      return 403;
    };
    String? recording = url;
    PlayerLinks.recordingThere = (u) => u == recording;
    final skipped = PlayerLinks.askSkipped;

    for (var i = 0; i < 5; i++) {
      final status = await PlayerLinks.httpStatus(
          url, 'libmpv', const Duration(seconds: 5));
      expect(status, isNull);
      expect(OpenFailure.of(status), OpenFailure.temporary);
    }
    expect(asked, isEmpty, reason: 'ni una conexión más');
    expect(PlayerLinks.askSkipped, skipped + 5);

    // Otro canal, que no se graba: su pregunta sí se hace.
    const other = 'http://proveedor.example/live/u/p/8.ts';
    expect(
        await PlayerLinks.httpStatus(other, 'libmpv', const Duration(seconds: 5)),
        403);
    expect(asked, [other]);
    // Y al dejar de grabar, también la de este.
    recording = null;
    expect(
        await PlayerLinks.httpStatus(url, 'libmpv', const Duration(seconds: 5)),
        403);
    expect(asked, [other, url]);
  });
}
