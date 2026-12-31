import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';

/// Una suscripción inventada con la que se provocan todos los avisos, registros
/// e informes de la app: si alguna de estas palabras aparece, hay una fuga.
const trapHost = 'panel-trampa.example';
const trapUser = 'usuarioTrampa77';
const trapPass = 'Cl4ve(Trampa)99';
const trapServer = 'http://$trapHost:8080';
const trapUrl = '$trapServer/live/$trapUser/$trapPass/1.ts';

/// La forma más incómoda: sin `/live/` que delate dónde está la cuenta.
const trapBareUrl = '$trapServer/$trapUser/$trapPass/1.ts';
final trapM3u =
    '$trapServer/get.php?username=$trapUser'
    '&password=${Uri.encodeQueryComponent(trapPass)}&type=m3u_plus';

final trapPlaylist = Playlist(
  id: 'lista-1',
  name: 'Lista de casa',
  type: PlaylistType.xtream,
  url: trapServer,
  username: trapUser,
  password: trapPass,
  createdAt: DateTime(2026),
);

/// Los errores tal como los escriben Dart, libmpv y los complementos.
final trapErrors = <String>[
  'Failed to open $trapUrl.',
  'Failed to open $trapBareUrl',
  'HttpException: Connection closed, uri = $trapM3u',
  'ClientException: XMLHttpRequest error., uri=$trapServer/player_api.php'
      '?username=$trapUser&password=$trapPass',
  'HttpException: cortada, uri = /live/$trapUser/$trapPass/1.ts',
  'FormatException: Unexpected character {"username":"$trapUser",'
      '"password":"$trapPass"}',
  'Intent { dat=${Uri.encodeComponent(trapUrl)} }',
];

/// Falla si [output] deja ver la cuenta, tal cual, codificada o en base64.
void expectNoLeak(Object? output, String where) {
  final text = '$output'.toLowerCase();
  for (final secret in [trapUser, trapPass, '$trapUser:$trapPass']) {
    for (final shape in {
      secret,
      Uri.encodeComponent(secret),
      Uri.encodeQueryComponent(secret),
      base64.encode(utf8.encode(secret)),
    }) {
      if (text.contains(shape.toLowerCase())) {
        fail('$where deja ver la cuenta: $output');
      }
    }
  }
}
