import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

/// Lo que el usuario decide sobre la guía. Vive en preferencias (viaja en la
/// copia de seguridad), no en `epg.db`.
abstract final class EpgSettings {
  /// Fuentes en orden de prioridad. Incluye siempre, aunque nunca se hayan
  /// tocado, la URL de versiones anteriores (`xmltv_url`) y la guía propia de
  /// cada lista Xtream de [playlists].
  static Future<List<EpgSourceConfig>> sources(
      Iterable<Playlist> playlists) async {
    final saved = _decode(await UserPreferences.getEpgSourcesJson());
    final main = (await UserPreferences.getXmltvUrl()).trim();
    final xtream = {
      for (final p in playlists)
        if (p.type == PlaylistType.xtream) EpgSourceConfig.panelId(p.id): p,
    };
    final out = <EpgSourceConfig>[];
    for (final s in saved) {
      if (s.id == EpgSourceConfig.mainId) {
        // Su URL manda desde el ajuste de siempre.
        if (main.isNotEmpty) out.add(s.copyWith(url: main));
      } else if (s.isPanel) {
        if (xtream.containsKey(s.id)) out.add(s);
      } else if (isValidUrl(s.url)) {
        out.add(s);
      }
    }
    if (main.isNotEmpty && !out.any((s) => s.id == EpgSourceConfig.mainId)) {
      // Lo que alguien añadió a mano va delante de lo automático.
      out.insert(0, EpgSourceConfig(id: EpgSourceConfig.mainId, url: main));
    }
    for (final MapEntry(key: id, value: p) in xtream.entries) {
      if (!out.any((s) => s.id == id)) {
        out.add(EpgSourceConfig(id: id, playlistId: p.id));
      }
    }
    return out;
  }

  static List<EpgSourceConfig> _decode(String json) {
    if (json.isEmpty) return const [];
    try {
      final seen = <String>{};
      return [
        for (final e in jsonDecode(json) as List)
          if (EpgSourceConfig.fromJson(e) case final s? when seen.add(s.id)) s,
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(List<EpgSourceConfig> sources) =>
      UserPreferences.setEpgSourcesJson(
          jsonEncode([for (final s in sources) s.toJson()]));

  /// Guarda los cambios de una fuente ya existente.
  static Future<void> update(
      Iterable<Playlist> playlists, EpgSourceConfig source) async {
    final all = await sources(playlists);
    await save([for (final s in all) s.id == source.id ? source : s]);
    if (source.id == EpgSourceConfig.mainId) {
      await UserPreferences.setXmltvUrl(source.url);
    }
  }

  /// Añade una guía por URL. Null si la URL no vale o ya estaba.
  static Future<EpgSourceConfig?> add(Iterable<Playlist> playlists, String url,
      {String name = '', String? playlistId}) async {
    final u = url.trim();
    if (!isValidUrl(u)) return null;
    final all = await sources(playlists);
    if (all.any((s) => s.url == u && s.playlistId == playlistId)) return null;
    final source = EpgSourceConfig(
      id: 'x:${sha1.convert(utf8.encode('$u|$playlistId')).toString().substring(0, 16)}',
      url: u,
      name: name.trim(),
      playlistId: playlistId,
    );
    await save([source, ...all]);
    return source;
  }

  static Future<void> remove(
      Iterable<Playlist> playlists, String sourceId) async {
    if (sourceId == EpgSourceConfig.mainId) {
      await UserPreferences.setXmltvUrl('');
    }
    await save([
      for (final s in await sources(playlists))
        if (s.id != sourceId) s,
    ]);
  }

  static bool isValidUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  // --- Asignación manual ------------------------------------------------------------

  static Future<Map<String, Map<String, String>>> _allManual() async {
    final json = await UserPreferences.getEpgOverridesJson();
    if (json.isEmpty) return {};
    try {
      return {
        for (final MapEntry(:key, :value) in (jsonDecode(json) as Map).entries)
          if (value is Map)
            '$key': {
              for (final e in value.entries)
                if (e.value is String) '${e.key}': e.value as String,
            },
      };
    } catch (_) {
      return {};
    }
  }

  /// Clave de canal → identificador elegido; '' = «sin guía».
  static Future<Map<String, String>> manual(String playlistId) async =>
      (await _allManual())[playlistId] ?? const {};

  /// [guideId] null = volver a la correspondencia automática.
  static Future<void> setManual(
      String playlistId, String channelKey, String? guideId) async {
    final all = await _allManual();
    final mine = all.putIfAbsent(playlistId, () => {});
    if (guideId == null) {
      mine.remove(channelKey);
    } else {
      mine[channelKey] = guideId;
    }
    if (mine.isEmpty) all.remove(playlistId);
    await UserPreferences.setEpgOverridesJson(jsonEncode(all));
  }
}
