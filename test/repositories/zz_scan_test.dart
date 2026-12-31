import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/database/database.dart';
import '../helpers/synthetic_catalog.dart';
import '../helpers/test_database.dart';
void main() {
  test('escaneo', () async {
    for (final s in ['[REC] 2','(500) Días juntos','IT: Capítulo Dos','US: Nosotros','Dune (Parte dos)','Room 720','CAT: Kisses','NETFLIX - Dune','ES • Dune','EX-YU | Dune','4K-ES: Dune','Coco.2017.1080p.WEB-DL','DE - Dune','Up | Down','SUB: Zero','PL: Uno','AR: Relatos','ES| It','MULTI - Dune','DUAL','Cam (2018)','Web','3D','[4K]']) {
      print('L $s => ${deriveKeys(CatalogRaw(name: s)).title}');
    }
    final db = createTestDatabase(); await getIt.reset(); getIt.registerSingleton<AppDatabase>(db);
    await SyntheticCatalog.seed(db);
    final rows = await db.customSelect('SELECT rowid r, name n FROM vod_streams').get();
    final keys = await deriveCatalogKeys([for (final r in rows) CatalogRaw(name: r.read<String>('n'))]);
    await db.batch((b) { for (var i = 0; i < rows.length; i++) b.customStatement('UPDATE vod_streams SET sort_name=?, clean_title=? WHERE rowid=?', [keys[i].sortName, keys[i].title, rows[i].read<int>('r')]); });
    await SearchRepository.instance.warmUp();
    for (final (n, q) in [
      ('columna sort_name (índice cubriente)', "SELECT rowid FROM vod_streams WHERE playlist_id='syn' AND instr(' '||sort_name, ' guerra')>0 ORDER BY length(sort_name) LIMIT 16"),
      ('columna + género', "SELECT rowid FROM vod_streams WHERE playlist_id='syn' AND (instr(' '||sort_name, ' guerra')>0 OR instr(genre_key,'guerra')>0) ORDER BY length(sort_name) LIMIT 16"),
      ('índice propio', "SELECT id FROM search_index_v2 WHERE id>=4294967296 AND id<8589934592 AND (instr(t,' guerra')>0 OR instr(x,' guerra')>0) ORDER BY length(t) LIMIT 16"),
    ]) {
      final t = <int>[];
      for (var i = 0; i < 9; i++) { final w = Stopwatch()..start(); await db.customSelect(q).get(); t.add(w.elapsedMicroseconds); }
      t.sort(); print('M $n: ${t[4] / 1000} ms');
    }
    await db.close();
  });
}
