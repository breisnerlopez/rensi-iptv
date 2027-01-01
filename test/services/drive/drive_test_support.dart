import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../tool/fake_drive/fake_google_drive.dart';

export '../../../tool/fake_drive/fake_google_drive.dart';

/// Conecta el simulado a un cliente HTTP en memoria.
/// La página «vincular» tal como está publicada: su `config.js`. Null → no
/// está publicada (404). [resetDriveStorage] la deja publicada y configurada.
String? fakePageConfig = fakePageReady;
const fakePageReady =
    "window.RENSI_VINCULAR = { clientId: '1-a.apps.googleusercontent.com' };";
const fakePageEmpty = "window.RENSI_VINCULAR = { clientId: '', appId: '' };";

http.Client fakeHttp(FakeGoogleDrive drive) => MockClient((r) async {
      if (r.url.host == 'rensi.example') {
        final config = fakePageConfig;
        if (config == null) return http.Response('no', 404);
        return http.Response.bytes(
          utf8.encode(r.url.path.endsWith('config.js') ? config : '<html>'),
          200,
          headers: {'content-type': 'text/javascript; charset=utf-8'},
        );
      }
      final out = drive.handle(
        r.method,
        r.url,
        r.headers.map((k, v) => MapEntry(k.toLowerCase(), v)),
        r.bodyBytes,
        checkPkce: (verifier, challenge) =>
            base64Url
                .encode(sha256.convert(ascii.encode(verifier)).bytes)
                .replaceAll('=', '') ==
            challenge,
      );
      if (out.status == 0) throw http.ClientException('corte simulado');
      return http.Response.bytes(out.body, out.status, headers: {
        'date': HttpDate.format(drive.now()),
        ...out.headers,
      });
    });

const fakeConfig = DriveConfig(
  tvClient: DriveOAuthClient(id: 'tv', secret: 's'),
  desktopClient: DriveOAuthClient(id: 'desk', secret: 's'),
  apiBase: 'http://fake',
  oauthBase: 'http://fake',
  consentUrl: 'http://fake/o/oauth2/v2/auth',
  apiKey: 'qa',
);

/// Con la página del selector: se ofrece vincular con código y QR.
const pairPage = 'https://rensi.example/vincular/';
const pairConfig = DriveConfig(
  tvClient: DriveOAuthClient(id: 'tv', secret: 's'),
  desktopClient: DriveOAuthClient(id: 'desk', secret: 's'),
  apiBase: 'http://fake',
  oauthBase: 'http://fake',
  consentUrl: 'http://fake/o/oauth2/v2/auth',
  apiKey: 'qa',
  linkPage: pairPage,
);

DriveAuth fakeAuth(
  FakeGoogleDrive drive, {
  http.Client? client,
  DriveConfig config = fakeConfig,
}) =>
    DriveAuth(
      config: config,
      client: client ?? fakeHttp(drive),
      now: () => drive.now(),
    );

void resetDriveStorage([Map<String, Object> prefs = const {}]) {
  fakePageConfig = fakePageReady;
  SharedPreferences.setMockInitialValues(prefs);
  FlutterSecureStorage.setMockInitialValues({});
}

/// Deja la cuenta conectada como tras completar la pantalla.
Future<void> connect(
  FakeGoogleDrive drive,
  DriveAuth auth,
  DriveGrant grant,
) async {
  final t = drive.grant(read: grant == DriveGrant.library);
  await auth.save(
    grant,
    DriveTokens(
      accessToken: t['access_token'] as String,
      refreshToken: t['refresh_token'] as String,
      expiresAt: drive.now().add(Duration(seconds: t['expires_in'] as int)),
      scopes: (t['scope'] as String).split(' ').toSet(),
      account: drive.account,
    ),
  );
}
