import 'package:shared_preferences/shared_preferences.dart';

/// Con qué servicio hablan los grupos. Los dos valores entran al compilar con
/// `--dart-define`; vacíos → la función no existe en esa compilación.
///
/// No son secretos (van dentro de cualquier app que use Firebase y no dan más
/// acceso que el que permiten las reglas publicadas), pero no se guardan en el
/// repositorio.
class GroupConfig {
  const GroupConfig({
    this.projectId = '',
    this.apiKey = '',
    this.authBase = 'https://identitytoolkit.googleapis.com',
    this.tokenBase = 'https://securetoken.googleapis.com',
    this.storeBase = 'https://firestore.googleapis.com',
  });

  static const prefQaBase = 'qa_base_grupos';
  static const _isQa = bool.fromEnvironment('RENSI_QA');

  static const fromEnvironment = GroupConfig(
    projectId: String.fromEnvironment('GRUPOS_PROJECT_ID'),
    apiKey: String.fromEnvironment('GRUPOS_API_KEY'),
  );

  /// En la app de pruebas, `qa_base_grupos` apunta a un servicio simulado EN
  /// EJECUCIÓN y activa la función aunque falten los valores reales.
  static Future<GroupConfig> load({bool isQa = _isQa}) async {
    if (!isQa) return fromEnvironment;
    final prefs = await SharedPreferences.getInstance();
    return fromEnvironment.withQaBase(prefs.getString(prefQaBase) ?? '');
  }

  GroupConfig withQaBase(String base) {
    final b = base.trim().replaceAll(RegExp(r'/+$'), '');
    if (b.isEmpty) return this;
    // Siempre valores ficticios: los reales no se mandan a un simulado.
    return GroupConfig(
      projectId: 'qa',
      apiKey: 'qa',
      authBase: b,
      tokenBase: b,
      storeBase: b,
    );
  }

  final String projectId;
  final String apiKey;
  final String authBase, tokenBase, storeBase;

  bool get isConfigured => projectId.isNotEmpty && apiKey.isNotEmpty;

  /// Nombre completo de un documento, como lo quiere el servicio.
  String name(String path) =>
      'projects/$projectId/databases/(default)/documents/$path';

  Uri get signUp =>
      Uri.parse('$authBase/v1/accounts:signUp').replace(queryParameters: {
        'key': apiKey,
      });
  Uri get deleteAccount =>
      Uri.parse('$authBase/v1/accounts:delete').replace(queryParameters: {
        'key': apiKey,
      });
  Uri get refresh =>
      Uri.parse('$tokenBase/v1/token').replace(queryParameters: {
        'key': apiKey,
      });
  Uri doc(String path) => Uri.parse('$storeBase/v1/${name(path)}');
  Uri get commit => Uri.parse('$storeBase/v1/${name('')}'
      .replaceAll(RegExp(r'/$'), ':commit'));
  Uri query(String parent) => Uri.parse('$storeBase/v1/${name(parent)}:runQuery');
}
