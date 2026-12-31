import 'package:sqlite3/common.dart';

/// Lo que toda conexión de la app necesita antes de la primera consulta. Sin
/// Flutter, para poder probarlo en un proceso Dart suelto.
///
/// El proveedor de sugerencias de Google TV lee este mismo archivo desde otro
/// proceso. Sin espera, una escritura que coincida con esa lectura falla al
/// instante con «database is locked» y se pierde.
///
/// En compilaciones debug y profile la espera real es de solo unos 60 ms: el
/// perfilador de la VM interrumpe los `usleep` de SQLite. En release, 5 s.
///
/// El diario sigue siendo el de siempre (`delete`): cada lectura del proveedor
/// dura milisegundos, y pasar a WAL obligaría a tratar `-wal` y `-shm` en las
/// copias del archivo.
void configureConnection(CommonDatabase db) {
  db.execute('PRAGMA busy_timeout = 5000');
}
