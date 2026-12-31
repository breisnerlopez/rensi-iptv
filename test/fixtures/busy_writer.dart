// Escritor suelto para busy_timeout_test.dart: lo ejecuta `dart`, no Flutter,
// porque el perfilador de la VM de pruebas acorta las esperas de SQLite.
import 'dart:ffi';

import 'package:rensi_iptv/database/connection/sqlite_setup.dart';
import 'package:sqlite3/open.dart';
import 'package:sqlite3/sqlite3.dart';

void main(List<String> args) {
  open.overrideFor(
      OperatingSystem.linux, () => DynamicLibrary.open('libsqlite3.so.0'));
  final db = sqlite3.open(args[0]);
  if (args[1] == 'app') configureConnection(db);
  try {
    db.execute('INSERT INTO t VALUES (1)');
    print('escrito'); // ignore: avoid_print
  } on SqliteException catch (e) {
    print('error ${e.resultCode}'); // ignore: avoid_print
  }
  db.dispose();
}
