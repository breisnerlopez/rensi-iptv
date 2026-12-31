import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Clave de OpenSubtitles: la del usuario (almacén seguro) o la de compilación
/// (`--dart-define=OPENSUBTITLES_API_KEY=…`). Sin ninguna, la búsqueda en línea
/// no aparece.
abstract final class OpenSubtitlesCredentials {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );
  static const _storageKey = 'opensubtitles.api_key';
  static const _buildKey = String.fromEnvironment('OPENSUBTITLES_API_KEY');
  static const bool _qa = bool.fromEnvironment('RENSI_QA');

  /// Sube cada vez que el usuario guarda o borra su clave.
  static final ValueNotifier<int> revision = ValueNotifier(0);

  /// La que escribió el usuario, o null.
  static Future<String?> stored() async {
    final v = (await _storage.read(key: _storageKey))?.trim() ?? '';
    return v.isEmpty ? null : v;
  }

  static Future<void> save(String value) async {
    final v = value.trim();
    v.isEmpty
        ? await _storage.delete(key: _storageKey)
        : await _storage.write(key: _storageKey, value: v);
    revision.value++;
  }

  /// Clave y servidor que hay que usar; null si la función está apagada.
  static Future<({String key, Uri? base})?> resolve({bool qa = _qa}) async {
    if (qa) {
      final base = (await SharedPreferences.getInstance())
              .getString('qa_base_opensubtitles')
              ?.trim() ??
          '';
      if (base.isNotEmpty) return (key: 'qa', base: Uri.parse(base));
    }
    final own = await stored();
    if (own != null) return (key: own, base: null);
    return _buildKey.isEmpty ? null : (key: _buildKey, base: null);
  }
}
