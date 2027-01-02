import 'dart:convert';

/// Motivo de un fallo de Drive. La interfaz lo traduce; nunca se muestra el
/// texto crudo de Google.
enum DriveError {
  notConfigured,
  notConnected,

  /// El permiso caducó o el usuario lo retiró: hay que volver a conectar.
  reconnect,
  denied,
  codeExpired,
  missingScope,
  cancelled,
  offline,
  rateLimited,

  /// 403 `storageQuotaExceeded`: no queda espacio en Drive.
  storageFull,

  /// 403 `downloadQuotaExceeded`: Google bloquea ESE archivo unas horas.
  downloadQuota,
  notFound,
  forbidden,
  apiDisabled,
  server,
  invalidResponse,

  /// No es de Google: el catálogo no se pudo guardar en este aparato.
  catalogue,
}

class DriveException implements Exception {
  const DriveException(this.error, [this.detail, this.retryAfter]);

  /// Cuánto pide Drive esperar antes de volver (`Retry-After`), si lo dijo.
  final Duration? retryAfter;

  final DriveError error;

  /// Solo para diagnóstico: código o razón de Google, nunca datos del usuario.
  final String? detail;

  @override
  String toString() =>
      'DriveException(${error.name}${detail == null ? '' : ': $detail'})';

  /// Traduce una respuesta de error de la API de Drive.
  static DriveException fromResponse(int status, String body) {
    final reason = reasonOf(body);
    final error = switch (reason) {
      'storageQuotaExceeded' => DriveError.storageFull,
      'downloadQuotaExceeded' => DriveError.downloadQuota,
      'userRateLimitExceeded' ||
      'rateLimitExceeded' ||
      'dailyLimitExceeded' ||
      'quotaExceeded' =>
        DriveError.rateLimited,
      'accessNotConfigured' || 'SERVICE_DISABLED' => DriveError.apiDisabled,
      'insufficientPermissions' ||
      'ACCESS_TOKEN_SCOPE_INSUFFICIENT' =>
        DriveError.missingScope,
      _ => switch (status) {
          401 => DriveError.reconnect,
          403 => DriveError.forbidden,
          404 => DriveError.notFound,
          429 => DriveError.rateLimited,
          >= 500 => DriveError.server,
          _ => DriveError.invalidResponse,
        },
    };
    return DriveException(error, '$status ${reason ?? ''}'.trim());
  }

  static String? reasonOf(String body) {
    try {
      final error = (jsonDecode(body) as Map)['error'];
      if (error is! Map) return error is String ? error : null;
      final errors = error['errors'];
      if (errors is List && errors.isNotEmpty && errors.first is Map) {
        final r = (errors.first as Map)['reason'];
        if (r is String) return r;
      }
      return error['status'] as String?;
    } catch (_) {
      return null;
    }
  }
}
