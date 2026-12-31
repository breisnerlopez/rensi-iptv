import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';

void main() {
  tearDown(() => XtreamSignInCheck.debugGet = null);

  Future<XtreamSignInResult> check(Future<http.Response> Function(Uri) get) {
    XtreamSignInCheck.debugGet = get;
    return XtreamSignInCheck.run(const ApiConfig(
        baseUrl: 'http://tv.example:8080', username: 'u', password: 'p&?'));
  }

  Future<XtreamSignInStatus> answer(int code, String body) async =>
      (await check((_) async => http.Response(body, code))).status;

  test('distingue cada motivo', () async {
    expect(await answer(200, '{"user_info":{"auth":1,"status":"Active"}}'),
        XtreamSignInStatus.ok);
    expect(await answer(200, '{"user_info":{"username":"u"}}'),
        XtreamSignInStatus.ok,
        reason: 'hay paneles que no mandan auth ni status');
    expect(await answer(200, '{"user_info":{"auth":0}}'),
        XtreamSignInStatus.badCredentials);
    expect(await answer(403, ''), XtreamSignInStatus.badCredentials);
    expect(await answer(200, '{"user_info":{"auth":1,"status":"Expired"}}'),
        XtreamSignInStatus.expired);
    expect(await answer(200, '{"user_info":{"auth":"1","status":"Banned"}}'),
        XtreamSignInStatus.disabled);
    expect(await answer(200, '<html></html>'), XtreamSignInStatus.notAPanel);
    expect(await answer(200, '[]'), XtreamSignInStatus.notAPanel);
    expect(await answer(404, ''), XtreamSignInStatus.notAPanel);
    final failed = await check((_) async => http.Response('', 503));
    expect(failed.status, XtreamSignInStatus.httpError);
    expect(failed.httpCode, 503);
    expect((await check((_) => throw const SocketException('x'))).status,
        XtreamSignInStatus.unreachable);
    expect((await check((_) => throw TimeoutException('x'))).status,
        XtreamSignInStatus.timeout);
  });

  test('una sola petición, con las credenciales codificadas', () async {
    final uris = <Uri>[];
    await check((uri) async {
      uris.add(uri);
      return http.Response('{}', 200);
    });
    expect(uris.single.path, '/player_api.php');
    expect(uris.single.queryParameters, {'username': 'u', 'password': 'p&?'});
  });
}
