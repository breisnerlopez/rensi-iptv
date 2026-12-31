// Activa en Ajustes la tarjeta de un flujo ya fusionado:
//   dart tool/settings_enable.dart trakt
import 'dart:io';

const _file = 'lib/screens/settings/registry/external_entries.dart';

void main(List<String> flows) {
  final file = File(_file);
  var source = file.readAsStringSync();
  final known = {
    for (final m in RegExp(r'^ *// @(\w+) ', multiLine: true).allMatches(source))
      m[1]!,
  };
  if (flows.isEmpty) {
    stdout.writeln('Pendientes: ${known.join(', ')}');
    return;
  }
  for (final flow in flows) {
    if (!known.contains(flow)) {
      stderr.writeln('«$flow» no está pendiente. Pendientes: ${known.join(', ')}');
      exitCode = 1;
      continue;
    }
    source = source.replaceAllMapped(
        RegExp('^( *)// @$flow ', multiLine: true), (m) => m[1]!);
  }
  file.writeAsStringSync(source);
}
