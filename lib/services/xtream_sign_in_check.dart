import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/services/http_service.dart';
import 'package:rensi_iptv/utils/type_convertions.dart';

/// Why an Xtream account could not be used, or [ok].
enum XtreamSignInStatus {
  ok,
  badCredentials,
  expired,
  disabled,
  unreachable,
  timeout,
  notAPanel,
  httpError,
}

class XtreamSignInResult {
  const XtreamSignInResult(this.status, {this.httpCode});

  final XtreamSignInStatus status;
  final int? httpCode;
}

/// Asks a panel whether an account works, before saving it as a playlist.
///
/// One request, and it tells the failures apart: the sign-up form used to blame
/// "your information" for a wrong port, a dead server and a wrong password
/// alike. It also reads the body: a panel answers a wrong password with HTTP 200
/// and `auth: 0`, which used to be accepted and ended in an empty playlist.
class XtreamSignInCheck {
  XtreamSignInCheck._();

  static const Duration timeout = Duration(seconds: 20);

  /// Replaces the network in tests.
  @visibleForTesting
  static Future<http.Response> Function(Uri uri)? debugGet;

  static Future<XtreamSignInResult> run(ApiConfig config,
      {Duration timeout = XtreamSignInCheck.timeout}) async {
    final http.Response response;
    try {
      final uri = Uri.parse('${config.baseUrl}/player_api.php')
          .replace(queryParameters: config.baseParams);
      response = await (debugGet?.call(uri) ??
          HttpService.get(uri, timeout: timeout));
    } on TimeoutException {
      return const XtreamSignInResult(XtreamSignInStatus.timeout);
    } catch (_) {
      return const XtreamSignInResult(XtreamSignInStatus.unreachable);
    }

    final code = response.statusCode;
    if (code == 401 || code == 403) {
      return const XtreamSignInResult(XtreamSignInStatus.badCredentials);
    }
    if (code == 404) {
      return const XtreamSignInResult(XtreamSignInStatus.notAPanel);
    }
    if (code != 200) {
      return XtreamSignInResult(XtreamSignInStatus.httpError, httpCode: code);
    }

    final Object? body;
    try {
      body = json.decode(utf8.decode(response.bodyBytes, allowMalformed: true));
    } on FormatException {
      return const XtreamSignInResult(XtreamSignInStatus.notAPanel);
    }
    final user = body is Map ? body['user_info'] : null;
    if (user is! Map) {
      return const XtreamSignInResult(XtreamSignInStatus.notAPanel);
    }
    if (user.containsKey('auth') && safeInt(user['auth']) == 0) {
      return const XtreamSignInResult(XtreamSignInStatus.badCredentials);
    }
    // Only what the panel states outright: `exp_date` depends on this device's
    // clock, which on a television is often wrong.
    return switch (safeString(user['status']).trim().toLowerCase()) {
      'expired' => const XtreamSignInResult(XtreamSignInStatus.expired),
      'banned' ||
      'disabled' =>
        const XtreamSignInResult(XtreamSignInStatus.disabled),
      _ => const XtreamSignInResult(XtreamSignInStatus.ok),
    };
  }
}
