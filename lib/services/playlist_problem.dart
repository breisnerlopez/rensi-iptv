import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/xtream_sign_in_check.dart';

/// El aparato no tiene red (ni wifi ni cable ni datos).
Future<bool> isDeviceOffline() async {
  try {
    final conn = await Connectivity().checkConnectivity();
    return conn.isEmpty || conn.every((c) => c == ConnectivityResult.none);
  } catch (_) {
    return false;
  }
}

/// Por qué no sirve ahora una lista.
class PlaylistProblem {
  const PlaylistProblem(this.text, {this.unreachable = false});

  final String Function(AppLocalizations loc) text;

  /// No se llegó al panel. Si es falso, contestó, pero con un problema (cuenta
  /// caducada, contraseña mala…): eso no es «Sin conexión».
  final bool unreachable;
}

/// Qué le pasa a una lista Xtream YA guardada, en una frase, o null si su panel
/// contesta bien. A diferencia del alta, aquí la dirección funcionó alguna vez:
/// no se pide revisarla.
Future<String?> playlistProblem(AppLocalizations loc, Playlist playlist) async =>
    (await findPlaylistProblem(playlist))?.text(loc);

/// Lo mismo, para quien pregunta sin tener a mano el idioma.
Future<PlaylistProblem?> findPlaylistProblem(
    Playlist playlist) async {
  final check = await XtreamSignInCheck.run(
    ApiConfig(
      baseUrl: playlist.url ?? '',
      username: playlist.username ?? '',
      password: playlist.password ?? '',
    ),
    timeout: const Duration(seconds: 10),
  );
  switch (check.status) {
    case XtreamSignInStatus.ok:
      return null;
    case XtreamSignInStatus.unreachable || XtreamSignInStatus.timeout:
      final offline = await isDeviceOffline();
      return PlaylistProblem((loc) => offline ? loc.dat_offline : loc.dat_panel_down, unreachable: true);
    case XtreamSignInStatus.badCredentials:
      return PlaylistProblem((loc) => loc.foc_signin_bad_credentials);
    case XtreamSignInStatus.expired:
      return PlaylistProblem((loc) => loc.foc_signin_expired);
    case XtreamSignInStatus.disabled:
      return PlaylistProblem((loc) => loc.foc_signin_disabled);
    case XtreamSignInStatus.notAPanel:
      return PlaylistProblem((loc) => loc.dat_panel_down);
    case XtreamSignInStatus.httpError:
      final code = check.httpCode ?? 0;
      return PlaylistProblem((loc) => loc.foc_signin_http_error(code));
  }
}
