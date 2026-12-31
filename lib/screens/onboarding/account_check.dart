import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:rensi_iptv/screens/onboarding/local_setup_server.dart';

/// Comprueba una cuenta Xtream antes de guardarla. Devuelve null o la clave de
/// error de la página del teléfono: `credentials`, `expired`, `unreachable`,
/// `timeout`, `panel`.
///
/// Un panel contesta a una contraseña mala con HTTP 200 y `auth: 0`: hay que
/// leer la respuesta.
Future<String?> checkXtreamAccount(
  SetupRequest r, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final c = client ?? http.Client();
  try {
    final uri = Uri.parse('${r.url}/player_api.php').replace(
      queryParameters: {'username': r.username, 'password': r.password},
    );
    final http.Response response;
    try {
      response = await c.get(uri).timeout(timeout);
    } on TimeoutException {
      return 'timeout';
    } catch (_) {
      return 'unreachable';
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      return 'credentials';
    }
    if (response.statusCode != 200) return 'panel';
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      return 'panel';
    }
    final user = body is Map ? body['user_info'] : null;
    if (user is! Map) return 'panel';
    if (user.containsKey('auth') && '${user['auth']}' == '0') {
      return 'credentials';
    }
    return switch ('${user['status'] ?? ''}'.trim().toLowerCase()) {
      'expired' || 'banned' || 'disabled' => 'expired',
      _ => null,
    };
  } finally {
    if (client == null) c.close();
  }
}
