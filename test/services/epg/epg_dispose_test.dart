import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/epg/epg_repository.dart';

import 'epg_test_support.dart';

/// `dispose` termina cuando la base está CERRADA. Al cerrar, SQLite borra sus
/// archivos auxiliares; si aún no ha acabado, quien limpia la carpeta se
/// encuentra con que desaparecen debajo (así fallaba `guide_store_test`).
void main() {
  test('tras dispose no queda nadie tocando la carpeta', () async {
    for (var i = 0; i < 40; i++) {
      final dir = Directory.systemTemp.createTempSync('epg_dispose');
      final repo =
          EpgRepository(path: '${dir.path}/epg.db', setup: loadTestSqlite);
      await repo.statuses();
      await repo.dispose();
      expect([for (final f in dir.listSync()) f.uri.pathSegments.last],
          ['epg.db'],
          reason: 'vuelta $i: sin -wal ni -shm, la base está cerrada');
      dir.deleteSync(recursive: true);
    }
  });

  test('dispose sin haberla abierto, y dos veces', () async {
    final repo = EpgRepository(path: '/no/existe', setup: loadTestSqlite);
    await repo.dispose();
    await repo.dispose();
  });
}
