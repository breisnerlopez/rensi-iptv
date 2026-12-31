import 'package:shared_preferences/shared_preferences.dart';

/// Alcances de Drive que usa Rensi.
///
/// `drive.file` = solo los archivos que Rensi crea. Es el ÚNICO alcance de
/// Drive que el flujo de dispositivo acepta para el cliente «TVs y dispositivos
/// de entrada limitada» (Google responde `invalid_scope` a `drive.appdata` y a
/// `drive.readonly`, comprobado contra el servicio real). Por eso la copia vive
/// en una carpeta visible «Rensi IPTV» y no en `appDataFolder`.
///
/// `drive.file` alcanza también a los archivos que la persona elige en el
/// selector de Google (`trigger_onepick`), que solo se abre desde el cliente de
/// escritorio: es la forma de menor permiso de ver sus vídeos.
///
/// `drive.readonly` = leer los vídeos que el usuario ya tenía. Alcance
/// restringido: exige el cliente «App de escritorio» (PKCE + bucle local).
abstract final class DriveScopes {
  static const _base = 'https://www.googleapis.com/auth/';
  static const file = '${_base}drive.file';
  static const readonly = '${_base}drive.readonly';
  static const full = '${_base}drive';
}

class DriveOAuthClient {
  const DriveOAuthClient({required this.id, this.secret = ''});

  final String id;
  final String secret;

  bool get isConfigured => id.trim().isNotEmpty;
}

/// Identificadores OAuth y direcciones de Google. Los identificadores entran al
/// compilar con `--dart-define`; vacíos → la función no se muestra.
class DriveConfig {
  const DriveConfig({
    this.tvClient = const DriveOAuthClient(id: ''),
    this.desktopClient = const DriveOAuthClient(id: ''),
    this.apiBase = _google,
    this.oauthBase = _oauth,
    this.consentUrl = _consent,
    this.apiKey = '',
  });

  static const _google = 'https://www.googleapis.com';
  static const _oauth = 'https://oauth2.googleapis.com';
  static const _consent = 'https://accounts.google.com/o/oauth2/v2/auth';

  static const prefDriveBase = 'qa_base_drive';
  static const prefOauthBase = 'qa_base_google_oauth';

  static const _isQa = bool.fromEnvironment('RENSI_QA');

  static const fromEnvironment = DriveConfig(
    tvClient: DriveOAuthClient(
      id: String.fromEnvironment('GOOGLE_OAUTH_TV_CLIENT_ID'),
      secret: String.fromEnvironment('GOOGLE_OAUTH_TV_CLIENT_SECRET'),
    ),
    desktopClient: DriveOAuthClient(
      id: String.fromEnvironment('GOOGLE_OAUTH_DESKTOP_CLIENT_ID'),
      secret: String.fromEnvironment('GOOGLE_OAUTH_DESKTOP_CLIENT_SECRET'),
    ),
    apiKey: String.fromEnvironment('GOOGLE_API_KEY'),
  );

  /// En la app QA, `qa_base_drive` / `qa_base_google_oauth` cambian las
  /// direcciones EN EJECUCIÓN y activan la función aunque falte la clave real.
  static Future<DriveConfig> load({bool isQa = _isQa}) async {
    if (!isQa) return fromEnvironment;
    final prefs = await SharedPreferences.getInstance();
    return fromEnvironment.withQaBases(
      drive: prefs.getString(prefDriveBase) ?? '',
      oauth: prefs.getString(prefOauthBase) ?? '',
    );
  }

  DriveConfig withQaBases({required String drive, required String oauth}) {
    if (drive.isEmpty && oauth.isEmpty) return this;
    String trim(String s) => s.replaceAll(RegExp(r'/+$'), '');
    // Un simulado sirve ambos servicios: basta con declarar uno.
    final d = trim(drive.isEmpty ? oauth : drive);
    final o = trim(oauth.isEmpty ? drive : oauth);
    // Siempre identificadores ficticios: los reales no se mandan a un simulado.
    const fake = DriveOAuthClient(id: 'qa', secret: 'qa');
    return DriveConfig(
      tvClient: fake,
      desktopClient: fake,
      apiBase: d,
      oauthBase: o,
      consentUrl: '$o/o/oauth2/v2/auth',
      apiKey: 'qa',
    );
  }

  final DriveOAuthClient tvClient;
  final DriveOAuthClient desktopClient;
  final String apiBase;
  final String oauthBase;
  final String consentUrl;

  /// Clave de API para leer carpetas compartidas por enlace, sin cuenta.
  final String apiKey;

  /// La misma configuración con el cliente de Google del propio usuario.
  DriveConfig withDesktopClient(DriveOAuthClient client) => DriveConfig(
        tvClient: tvClient,
        desktopClient: client,
        apiBase: apiBase,
        oauthBase: oauthBase,
        consentUrl: consentUrl,
        apiKey: apiKey,
      );

  bool get backupAvailable => tvClient.isConfigured;
  bool get libraryAvailable => desktopClient.isConfigured;
  bool get linksAvailable => apiKey.isNotEmpty;
  bool get isConfigured => backupAvailable || libraryAvailable;

  Uri get deviceCodeUri => Uri.parse('$oauthBase/device/code');
  Uri get tokenUri => Uri.parse('$oauthBase/token');
  Uri get revokeUri => Uri.parse('$oauthBase/revoke');
  Uri api(String path, [Map<String, String>? query]) =>
      Uri.parse('$apiBase$path').replace(queryParameters: query);
}
