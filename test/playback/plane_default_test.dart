import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';

void main() {
  test('qué TV son MediaTek: la misma tabla que MediaTekTv.kt', () {
    final rows = File('test/fixtures/mediatek_tv.txt')
        .readAsLinesSync()
        .where((l) => l.isNotEmpty && !l.startsWith('#'));
    expect(rows, hasLength(11));
    for (final row in rows) {
      final c = row.split('|');
      DeviceVideoFacts facts({bool tv = true}) => DeviceVideoFacts(
          isTelevision: tv,
          socManufacturer: c[1],
          hardware: c[2],
          board: c[3],
          platform: c[4],
          socModel: c[5]);
      expect(isMediaTekTv(facts()), c[0] == 'si', reason: row);
      expect(isMediaTekTv(facts(tv: false)), isFalse, reason: 'teléfono: $row');
    }
    // Ni solo por los códecs, que Kotlin no mira, ni sin datos.
    expect(
        isMediaTekTv(const DeviceVideoFacts(isTelevision: true, decoders: [
          VideoCodecInfo('c2.mtk.avc.decoder', 'video/avc', hardware: true)
        ])),
        isFalse);
    expect(isMediaTekTv(const DeviceVideoFacts(isTelevision: true)), isFalse);
    expect(isMediaTekTv(null), isFalse, reason: 'sin datos no se arriesga');
  });
}
