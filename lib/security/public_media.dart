import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/security/network_policy.dart';
import 'package:rensi_iptv/security/shareable_settings.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// [item] sin nada de la cuenta, para la sesión multimedia del sistema.
///
/// `AudioService` es un `MediaBrowserService` exportado que acepta a cualquier
/// app: lo que lleve la sesión (identificador, carátula y **todos** los
/// `extras`) lo puede leer otra app instalada, sin permisos. La dirección del
/// vídeo lleva usuario y clave, y en una lista M3U el identificador es la
/// propia dirección. Quien reproduce usa su lista, no esta.
MediaItem publicMediaItem(MediaItem item, int index) => MediaItem(
  // Una dirección, sea como sea: aquí no se sabe dónde va la cuenta.
  id: _plainId.hasMatch(item.id) ? item.id : 'item-$index',
  title: scrubTitle(item.title),
  album: _text(item.album),
  artist: _text(item.artist),
  genre: _text(item.genre),
  duration: item.duration,
  artUri: publicArtUri(item.artUri),
  playable: item.playable,
);

final _plainId = RegExp(r'^[^/%@=]*$');

String? _text(String? text) => text == null ? null : scrubTitle(text);

/// La carátula, o null si su dirección delata la cuenta: mejor sin imagen.
/// audio_service la escribe además en logcat cuando no la puede bajar.
///
/// Se compara con todas las listas, no solo con la activa: la cola puede mezclar
/// canales de varias.
Uri? publicArtUri(Uri? art, {Iterable<Playlist>? playlists}) {
  final known = {?AppState.currentPlaylist, ...?playlists, ...PlaylistService.loaded};
  if (art == null || _namesAccount('$art', known)) return null;
  return Uri.parse(upgradeSecureService('$art'));
}

bool _namesAccount(String text, Iterable<Playlist> playlists) {
  if (urlCarriesCredentials(text)) return true;
  if (!text.contains('/')) return false;
  var decoded = text;
  try {
    decoded = Uri.decodeFull(Uri.decodeComponent(text));
  } catch (_) {
    /* se compara tal cual */
  }
  // Una dirección dentro de otra (`?url=http%3A%2F%2F…`).
  final inner = decoded.indexOf('://', decoded.indexOf('://') + 3);
  if (inner > 0) {
    final start = decoded.lastIndexOf(RegExp('[^a-zA-Z]'), inner - 1) + 1;
    if (urlCarriesCredentials(decoded.substring(start))) return true;
  }
  // Trozos enteros: un usuario «tv» no debe dejar sin carátula a medio catálogo.
  final parts = '$text/$decoded'.split(RegExp(r'[/?&=#:@.]')).toSet();
  for (final playlist in playlists) {
    final source = Uri.tryParse(playlist.url ?? '')?.queryParameters;
    final user = playlist.username ?? source?['username'] ?? '';
    final pass = playlist.password ?? source?['password'] ?? '';
    for (final secret in [
      user,
      pass,
      if (user.isNotEmpty && pass.isNotEmpty) ...[
        _base64('$user:$pass'),
        _base64(user),
        _base64(pass),
      ],
    ]) {
      if (secret.isEmpty) continue;
      if (parts.contains(secret)) return true;
      if (secret.length >= 6 &&
          (text.contains(secret) || decoded.contains(secret))) {
        return true;
      }
    }
  }
  return false;
}

String _base64(String text) =>
    base64Encode(utf8.encode(text)).replaceAll('=', '');
