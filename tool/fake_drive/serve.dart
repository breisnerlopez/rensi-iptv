// Drive simulado para la app QA. Sirve los vídeos de una carpeta como si fueran
// el Drive de una cuenta, y acepta solo el código de dispositivo al 3.er sondeo.
//
//   dart tool/fake_drive/serve.dart <carpeta> [puerto]
//
// En la app: qa_base_drive y qa_base_google_oauth = http://10.0.2.2:<puerto>.
// `/fake/expire` caduca los tokens; `/fake/approve` acepta el código ya.
import 'dart:io';

import 'fake_google_drive.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Uso: dart tool/fake_drive/serve.dart <carpeta> [puerto]');
    exit(2);
  }
  final drive = FakeGoogleDrive()..autoApproveAfter = 3;
  final root = Directory(args.first).absolute;
  final ids = <String, String>{root.path: 'root'};
  var n = 0;
  for (final e in root.listSync(recursive: true)
    ..sort((a, b) => a.path.compareTo(b.path))) {
    final parent = ids[e.parent.path]!;
    final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final id = 'f${++n}';
    if (e is Directory) {
      ids[e.path] = id;
      drive.addFolder(id, name, parent: parent);
    } else if (e is File) {
      drive.add(FakeFile(id: id, name: name, parents: [parent], path: e.path));
    }
  }
  final server = await drive.serve(
    port: args.length > 1 ? int.parse(args[1]) : 8791,
  );
  stdout.writeln('Drive simulado en ${drive.base} con $n elementos '
      '(puerto ${server.port})');
}
