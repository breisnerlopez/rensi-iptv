import '../../database/database.dart';

/// Identifica la cuenta del proveedor a la que pertenece una dirección, para
/// contar conexiones: `host|usuario`, o solo `host` si no se ve el usuario.
/// Nunca lleva la contraseña.
String? accountKeyOf(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.scheme.startsWith('http') || uri.host.isEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  final query = uri.queryParameters['username'];
  if (query != null && query.isNotEmpty) return '$host|$query';
  final s = uri.pathSegments.where((e) => e.isNotEmpty).toList();
  const kinds = {'movie', 'series', 'live', 'timeshift'};
  if (s.length >= 4 && kinds.contains(s.first)) return '$host|${s[1]}';
  // `host/usuario/clave/id(.ts)`, la forma corta de los canales.
  if (s.length == 3 && RegExp(r'^\d+(\.\w+)?$').hasMatch(s[2])) {
    return '$host|${s[0]}';
  }
  return host;
}

/// ¿Pueden ser la misma cuenta? Si de una no se conoce el usuario, basta el
/// servidor: ante la duda se cuenta como la misma.
bool sameAccount(String? a, String? b) {
  if (a == null || b == null) return false;
  if (a == b) return true;
  if (a.contains('|') && b.contains('|')) return false;
  return a.split('|').first == b.split('|').first;
}

/// Límite de conexiones de cada cuenta conocida.
class AccountLimits {
  const AccountLimits(this._byKey, this._byPlaylist);

  final Map<String, int> _byKey;
  final Map<String, int> _byPlaylist;

  /// Lo que se supone cuando el proveedor no lo dice (o dice 0): una.
  static const int unknown = 1;

  static Future<AccountLimits> load(AppDatabase db) async {
    final byKey = <String, int>{};
    final byPlaylist = <String, int>{};
    final hosts = {
      for (final p in await db.select(db.playlists).get())
        p.id: Uri.tryParse(p.url ?? '')?.host.toLowerCase(),
    };
    for (final info in await db.getAllUserInfos()) {
      final max = int.tryParse(info.maxConnections) ?? 0;
      if (max <= 0) continue;
      byPlaylist[info.playlistId] = max;
      final host = hosts[info.playlistId];
      if (host != null && host.isNotEmpty) {
        byKey['$host|${info.username}'] = max;
      }
    }
    return AccountLimits(byKey, byPlaylist);
  }

  int of({required String? account, required String playlistId}) =>
      _byKey[account] ?? _byPlaylist[playlistId] ?? unknown;
}
