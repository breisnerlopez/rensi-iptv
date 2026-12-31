// Las TV emparejadas con este móvil. Guarda por id de TV el token de larga
// duración que ella emitió, para no volver a pedir el código. La confianza dura
// hasta que se olvida la TV en Ajustes.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TrustedTv {
  final String tvId;
  final String name;
  const TrustedTv(this.tvId, this.name);
}

class CastTrustStore {
  const CastTrustStore();

  static const _key = 'cast.trust.v1';

  FlutterSecureStorage get _storage => const FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true),
      );

  Future<Map<String, dynamic>> _read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return {};
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  /// Token de [tvId], o null si no está emparejada. Si la TV ya no lo reconoce,
  /// el emparejamiento falla y se vuelve a pedir el código.
  Future<String?> tokenFor(String tvId) async =>
      ((await _read())[tvId] as Map?)?['t'] as String?;

  Future<void> save(String tvId, String token, {String name = ''}) async {
    final map = await _read();
    final previous = (map[tvId] as Map?)?['n'] as String?;
    map[tvId] = {'t': token, 'n': name.isNotEmpty ? name : (previous ?? '')};
    await _storage.write(key: _key, value: jsonEncode(map));
  }

  Future<List<TrustedTv>> all() async => [
        for (final e in (await _read()).entries)
          TrustedTv(e.key, ((e.value as Map)['n'] as String?) ?? ''),
      ];

  Future<void> forget(String tvId) async {
    final map = await _read()
      ..remove(tvId);
    await _storage.write(key: _key, value: jsonEncode(map));
  }
}
