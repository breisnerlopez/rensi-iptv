// Activa en Ajustes la tarjeta de un flujo ya fusionado. Se puede repetir y
// lanzar desde cualquier carpeta:
//   dart tool/settings_enable.dart trakt
import 'dart:io';

final _root = File.fromUri(Platform.script).parent.parent.path;
final _file = '$_root/lib/screens/settings/registry/external_entries.dart';

/// Los flujos que esta herramienta conoce, activados o no.
const _flows = {'trakt', 'drive', 'mando', 'casting', 'decoder', 'controles'};

void main(List<String> flows) {
  final file = File(_file);
  var source = file.readAsStringSync();
  final known = {
    for (final m in RegExp(r'^ *// @(\w+) |// espera @(\w+)$', multiLine: true)
        .allMatches(source))
      m[1] ?? m[2]!,
  };
  if (flows.isEmpty) {
    stdout.writeln('Pendientes: ${known.join(', ')}');
    return;
  }
  for (final flow in flows) {
    if (!known.contains(flow)) {
      if (_flows.contains(flow)) {
        stdout.writeln('«$flow» ya estaba activado.');
      } else {
        stderr.writeln('«$flow» no existe. Hay: ${_flows.join(', ')}');
        exitCode = 1;
      }
      continue;
    }
    final missing = [
      for (final m in RegExp("// @$flow import 'package:rensi_iptv/([^']+)'")
          .allMatches(source))
        if (!File('$_root/lib/${m[1]}').existsSync()) 'lib/${m[1]}',
    ];
    if (missing.isNotEmpty) {
      stderr.writeln('Falta fusionar la rama de «$flow»: ${missing.join(', ')}');
      exitCode = 1;
      continue;
    }
    source = source
        .replaceAllMapped(
            RegExp('^( *)// @$flow ', multiLine: true), (m) => m[1]!)
        // Sus ajustes ya tienen quien los lea.
        .replaceAll(RegExp('^.*// espera @$flow\n', multiLine: true), '');
  }
  file.writeAsStringSync(source);
}
