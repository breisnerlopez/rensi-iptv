import 'package:audio_service/audio_service.dart';
import 'package:rensi_iptv/security/network_policy.dart';
import 'package:rensi_iptv/security/shareable_settings.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// [item] sin nada de la cuenta, para la sesión multimedia del sistema.
///
/// `AudioService` es un `MediaBrowserService` exportado que acepta a cualquier
/// app: lo que lleve la sesión (identificador, carátula y **todos** los
/// `extras`) lo puede leer otra app instalada, sin permisos. La dirección del
/// vídeo lleva usuario y clave, y en una lista M3U el identificador es la
/// propia dirección. Quien reproduce usa su lista, no esta.
MediaItem publicMediaItem(MediaItem item, int index) => MediaItem(
  id: _namesAccount(item.id) ? 'item-$index' : item.id,
  title: scrubCredentials(item.title),
  album: item.album == null ? null : scrubCredentials(item.album),
  artist: item.artist,
  genre: item.genre,
  duration: item.duration,
  artUri: publicArtUri(item.artUri),
  playable: item.playable,
);

/// La carátula, o null si su dirección delata la cuenta: mejor sin imagen.
/// audio_service la escribe además en logcat cuando no la puede bajar.
Uri? publicArtUri(Uri? art) {
  if (art == null || _namesAccount('$art')) return null;
  return Uri.parse(upgradeSecureService('$art'));
}

bool _namesAccount(String text) {
  if (urlCarriesCredentials(text)) return true;
  if (!text.contains('/')) return false;
  final playlist = AppState.currentPlaylist;
  final source = Uri.tryParse(playlist?.url ?? '')?.queryParameters;
  var decoded = text;
  try {
    decoded = Uri.decodeFull(text);
  } catch (_) {
    /* se compara tal cual */
  }
  // Trozos enteros: un usuario «tv» no debe dejar sin carátula a medio catálogo.
  final parts = '$text/$decoded'.split(RegExp(r'[/?&=#:@.]')).toSet();
  for (final secret in [
    playlist?.username,
    playlist?.password,
    source?['username'],
    source?['password'],
  ]) {
    if (secret == null || secret.isEmpty) continue;
    if (parts.contains(secret)) return true;
    if (secret.length >= 6 &&
        (text.contains(secret) || decoded.contains(secret))) {
      return true;
    }
  }
  // Un vídeo siempre delata la cuenta, conozcamos o no la forma de su ruta
  // (`http://servidor/USUARIO/CLAVE/1`); una imagen no.
  final uri = Uri.tryParse(text);
  return uri != null &&
      uri.hasScheme &&
      uri.pathSegments.length == 3 &&
      RegExp(
        r'^\d+(\.(ts|m3u8|mp4|mkv|avi))?$',
      ).hasMatch(uri.pathSegments.last);
}
