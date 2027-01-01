import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/interlaced_marks.dart';
import 'package:rensi_iptv/playback/output_trials.dart';

void main() {
  test('sin el motor propio no se le pide nada a mpv', () async {
    expect(await OutputTrials.properties(live: true), isEmpty);
  });

  test('con el motor propio, fuera de la app de pruebas: todo apagado',
      () async {
    InterlacedMarks.debugAvailable = true;
    addTearDown(() => InterlacedMarks.debugAvailable = null);
    for (final live in [true, false]) {
      expect(await OutputTrials.properties(live: live),
          {'vd-lavc-o': '', 'mediacodec-embed-timed': 'no'});
    }
  });

  test('las variantes de formato son opciones del decodificador de FFmpeg', () {
    expect(OutputTrials.formats['cadencia'], 'rensi_cadencia=1');
    expect(OutputTrials.formats['media3'], startsWith('rensi_cadencia=1,'));
    expect(OutputTrials.formats['media3'], contains('priority:0'));
    // mpv parte la lista por comas y por el primer «=»: dentro, ni una ni otro.
    final extra = OutputTrials.formats['media3']!.split('rensi_formato=').last;
    expect(extra, isNot(contains(',')));
    expect(extra, isNot(contains('=')));
  });
}
