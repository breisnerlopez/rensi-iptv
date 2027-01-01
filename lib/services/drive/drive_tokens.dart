import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';

/// Los dos permisos que el usuario puede dar, por separado.
enum DriveGrant {
  /// Copia de seguridad: cliente de TV, `drive.file`.
  backup,

  /// Vídeos propios: cliente de escritorio. `drive.file` con lo elegido en el
  /// selector de Google o, si se prefiere, `drive.readonly`.
  library,
}

class DriveTokens {
  const DriveTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.scopes,
    this.account = '',
    this.viaDevice = false,
  });

  /// Nació del flujo de dispositivo: se renueva con el cliente de TV, sea cual
  /// sea el permiso (el de vídeos, si no, se renueva con el de escritorio).
  final bool viaDevice;

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final Set<String> scopes;

  /// Correo (o nombre) de la cuenta, para enseñarlo.
  final String account;

  /// Lee todo el Drive.
  bool get canReadAll =>
      scopes.contains(DriveScopes.readonly) || scopes.contains(DriveScopes.full);

  /// Lee vídeos: todo el Drive o solo lo que la persona eligió en Google.
  bool get canReadLibrary => canReadAll || scopes.contains(DriveScopes.file);
  bool get canWriteBackups =>
      scopes.contains(DriveScopes.file) || scopes.contains(DriveScopes.full);

  DriveTokens copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? expiresAt,
    Set<String>? scopes,
    String? account,
    bool? viaDevice,
  }) =>
      DriveTokens(
        viaDevice: viaDevice ?? this.viaDevice,
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
        expiresAt: expiresAt ?? this.expiresAt,
        scopes: scopes ?? this.scopes,
        account: account ?? this.account,
      );

  Map<String, dynamic> toJson() => {
        'access': accessToken,
        'refresh': refreshToken,
        'expires': expiresAt.toUtc().toIso8601String(),
        'scopes': scopes.toList(),
        'account': account,
        if (viaDevice) 'device': true,
      };

  static DriveTokens? tryParse(Object? json) {
    if (json is! Map) return null;
    final refresh = json['refresh'];
    if (refresh is! String || refresh.isEmpty) return null;
    final scopes = json['scopes'];
    return DriveTokens(
      accessToken: json['access'] is String ? json['access'] as String : '',
      refreshToken: refresh,
      expiresAt: DateTime.tryParse('${json['expires']}')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      scopes: scopes is List ? scopes.whereType<String>().toSet() : const {},
      account: json['account'] is String ? json['account'] as String : '',
      viaDevice: json['device'] == true,
    );
  }
}

/// Guarda los permisos en el almacén seguro del sistema (misma configuración
/// que las credenciales de las listas).
class DriveTokenStore {
  const DriveTokenStore();

  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static String _key(DriveGrant g) => 'drive.tokens.${g.name}';
  static const _passphraseKey = 'drive.backup.passphrase';

  Future<DriveTokens?> read(DriveGrant grant) async {
    try {
      final raw = await _storage.read(key: _key(grant));
      return raw == null ? null : DriveTokens.tryParse(jsonDecode(raw));
    } catch (_) {
      // Un almacén ilegible (claves de Android perdidas tras restaurar el
      // sistema) equivale a «sin conectar», no a un fallo de la pantalla.
      return null;
    }
  }

  Future<void> write(DriveGrant grant, DriveTokens tokens) =>
      _storage.write(key: _key(grant), value: jsonEncode(tokens.toJson()));

  Future<void> delete(DriveGrant grant) => _storage.delete(key: _key(grant));

  static const _ownClientKey = 'drive.own_client';

  /// Identificador de Google del propio usuario (opción avanzada).
  Future<DriveOAuthClient?> readOwnClient() async {
    try {
      final raw = await _storage.read(key: _ownClientKey);
      final j = raw == null ? null : jsonDecode(raw);
      return j is! Map
          ? null
          : DriveOAuthClient(id: '${j['id']}', secret: '${j['secret'] ?? ''}');
    } catch (_) {
      return null;
    }
  }

  Future<void> writeOwnClient(DriveOAuthClient? c) => c == null
      ? _storage.delete(key: _ownClientKey)
      : _storage.write(
          key: _ownClientKey,
          value: jsonEncode({'id': c.id, 'secret': c.secret}),
        );

  Future<String?> readPassphrase() async {
    try {
      final v = await _storage.read(key: _passphraseKey);
      return v == null || v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }

  Future<void> writePassphrase(String? value) => value == null || value.isEmpty
      ? _storage.delete(key: _passphraseKey)
      : _storage.write(key: _passphraseKey, value: value);
}
