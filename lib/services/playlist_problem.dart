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

/// Qué le pasa a una lista Xtream YA guardada, en una frase, o null si su panel
/// contesta bien. A diferencia del alta, aquí la dirección funcionó alguna vez:
/// no se pide revisarla.
Future<String?> playlistProblem(AppLocalizations loc, Playlist playlist) async =>
    (await findPlaylistProblem(playlist))?.call(loc);

/// Lo mismo, para quien pregunta sin tener a mano el idioma.
Future<String Function(AppLocalizations loc)?> findPlaylistProblem(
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
      return (AppLocalizations loc) => offline ? loc.dat_offline : loc.dat_panel_down;
    case XtreamSignInStatus.badCredentials:
      return (AppLocalizations loc) => loc.foc_signin_bad_credentials;
    case XtreamSignInStatus.expired:
      return (AppLocalizations loc) => loc.foc_signin_expired;
    case XtreamSignInStatus.disabled:
      return (AppLocalizations loc) => loc.foc_signin_disabled;
    case XtreamSignInStatus.notAPanel:
      return (AppLocalizations loc) => loc.dat_panel_down;
    case XtreamSignInStatus.httpError:
      final code = check.httpCode ?? 0;
      return (AppLocalizations loc) => loc.foc_signin_http_error(code);
  }
}
