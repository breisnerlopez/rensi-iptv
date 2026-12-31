import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Identificador de la app y direcciones de Trakt.
///
/// El `client_id` se inyecta al compilar (`--dart-define=TRAKT_CLIENT_ID=…`) y
/// nunca se escribe en el repo; el usuario puede poner el suyo en Ajustes. Sin
/// ninguno de los dos, Trakt queda «No configurado». La app es un cliente
/// público: no hay `client_secret` (Trakt lo desaconseja y no lo pide ni en el
/// canje ni en la renovación).
@immutable
class TraktConfig {
  const TraktConfig({
    required this.clientId,
    this.apiBase = _api,
    this.authBase = _auth,
  });

  static const _api = 'https://api.trakt.tv';
  static const _auth = 'https://auth.trakt.tv';
  static const _buildClientId = String.fromEnvironment('TRAKT_CLIENT_ID');
  static const _qa = bool.fromEnvironment('RENSI_QA');

  /// Solo en compilaciones QA: dirección del simulado (vacía = Trakt real).
  static const qaBaseKey = 'qa_base_trakt';

  /// Los tests no pueden fijar constantes de compilación.
  @visibleForTesting
  static String? debugClientId;
  @visibleForTesting
  static bool? debugQa;

  final String clientId;
  final String apiBase;
  final String authBase;

  bool get isConfigured => clientId.isNotEmpty;

  /// URI de redirección «fuera de banda»: Trakt muestra el código en pantalla.
  static const redirectUri = 'urn:ietf:wg:oauth:2.0:oob';

  static Future<TraktConfig> load() async {
    final custom = await UserPreferences.getTraktClientIdCustom();
    final own = (debugClientId ?? _buildClientId).trim();
    final id = custom.isNotEmpty ? custom : own;
    if (debugQa ?? _qa) {
      final raw = (await SharedPreferences.getInstance()).get(qaBaseKey);
      final base = raw is String ? raw.trim() : '';
      final uri = Uri.tryParse(base);
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        final clean = base.replaceAll(RegExp(r'/+$'), '');
        return TraktConfig(
          clientId: id.isEmpty ? 'qa' : id,
          apiBase: clean,
          authBase: clean,
        );
      }
    }
    return TraktConfig(clientId: id);
  }
}
