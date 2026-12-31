import '../../models/playlist_model.dart';
import '../../repositories/prefs/prefs_registry.dart';
import '../../utils/source_privacy.dart';
import 'backup_collector.dart';

/// Lo que identifica a una lista aunque se haya dado de alta dos veces: el
/// servidor y la cuenta (Xtream) o la dirección (M3U). Null si no se puede
/// saber: dos archivos con el mismo nombre pueden ser listas distintas.
String? accountOf(Playlist playlist) {
  if (isFilePlaylist(playlist)) return null;
  final uri = Uri.tryParse(playlist.url?.trim() ?? '');
  if (uri == null || uri.host.isEmpty) return null;
  // http y https del mismo servidor, sin puerto escrito, son la misma cuenta.
  final host = '${uri.host.toLowerCase()}:'
      '${uri.hasPort && uri.port != 80 && uri.port != 443 ? uri.port : ''}';
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  if (playlist.type == PlaylistType.m3u) return 'm3u $host$path?${uri.query}';
  final user = playlist.username?.trim() ?? '';
  return user.isEmpty ? null : 'xtream $host$path $user';
}

/// Cambia el id de unas listas por otro en todo lo que las menciona.
class IdRemap {
  const IdRemap(this._to);

  final Map<String, String> _to;

  /// Empareja las listas de [incoming] que no están en [local] por su id con
  /// la que tenga la misma cuenta. Cada una de [local] se usa una sola vez.
  ///
  /// Una copia sin contraseña ([open]) no dice de qué cuenta es cada lista: vale
  /// el nombre, si a cada lado solo hay una de ese tipo que se llame así.
  factory IdRemap.between(
    Iterable<Playlist> incoming,
    Iterable<Playlist> local, {
    required bool open,
  }) {
    final here = {for (final p in local) p.id};
    final there = {for (final p in incoming) p.id};
    final key = open ? _nameOf : accountOf;
    final mine = _by(key, local.where((p) => !there.contains(p.id)));
    final theirs = _by(key, incoming.where((p) => !here.contains(p.id)));
    return IdRemap({
      for (final MapEntry(key: name, value: lists) in theirs.entries)
        if (mine[name] case final same?)
          if (!open || (same.length == 1 && lists.length == 1))
            lists.first.id: same.first.id,
    });
  }

  static Map<String, List<Playlist>> _by(
    String? Function(Playlist) key,
    Iterable<Playlist> lists,
  ) {
    final out = <String, List<Playlist>>{};
    for (final p in lists) {
      if (key(p) case final k?) (out[k] ??= []).add(p);
    }
    return out;
  }

  /// El nombre tal como sale en una copia sin contraseña.
  static String _nameOf(Playlist p) =>
      '${p.type.name} ${SourcePrivacy.openName(p.name).trim().toLowerCase()}';

  String id(String id) => _to[id] ?? id;

  /// Los ids compuestos empiezan por el de la lista: `<lista>:<canal>:<hora>`
  /// en los recordatorios, `<lista>_<serie>` en las series de una M3U.
  Map<String, Object?> row(Map<String, Object?> row) => _to.isEmpty
      ? row
      : {
          for (final e in row.entries)
            e.key: e.value is String && e.key.endsWith('id')
                ? _leading(e.value! as String)
                : e.value,
        };

  String _leading(String value) {
    for (final e in _to.entries) {
      if (value == e.key ||
          value.startsWith('${e.key}:') ||
          value.startsWith('${e.key}_')) {
        return '${e.value}${value.substring(e.key.length)}';
      }
    }
    return value;
  }

  /// `user_agent_source_<lista>` y demás claves por lista.
  String settingName(String name) {
    for (final e in _to.entries) {
      if (!name.endsWith(e.key)) continue;
      final head = name.substring(0, name.length - e.key.length);
      if (PrefsRegistry.find(name)?.name == head) return '$head${e.value}';
    }
    return name;
  }

  /// La última lista abierta, y los ajustes que guardan ids dentro de un texto.
  Object settingValue(Object value) => switch (value) {
        final String text => _inside(text),
        final List<dynamic> list => <String>[
            for (final item in list) _inside('$item'),
          ],
        _ => value,
      };

  String _inside(String text) {
    if (_to[text] case final id?) return id;
    // Un id de verdad es largo; uno corto podría ser cualquier palabra.
    final long = _to.keys.where((id) => id.length >= 8).map(RegExp.escape);
    if (long.isEmpty) return text;
    return text.replaceAllMapped(
      RegExp('(?<![A-Za-z0-9])(?:${long.join('|')})(?![A-Za-z0-9])'),
      (m) => _to[m[0]]!,
    );
  }
}
