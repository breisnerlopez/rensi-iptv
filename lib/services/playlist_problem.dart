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
Future<String?> playlistProblem(AppLocalizations loc, Playlist playlist) async {
  final check = await XtreamSignInCheck.run(
    ApiConfig(
      baseUrl: playlist.url ?? '',
      username: playlist.username ?? '',
      password: playlist.password ?? '',
    ),
    timeout: const Duration(seconds: 10),
  );
  return switch (check.status) {
    XtreamSignInStatus.ok => null,
    XtreamSignInStatus.unreachable ||
    XtreamSignInStatus.timeout =>
      await isDeviceOffline() ? loc.dat_offline : loc.dat_panel_down,
    XtreamSignInStatus.badCredentials => loc.foc_signin_bad_credentials,
    XtreamSignInStatus.expired => loc.foc_signin_expired,
    XtreamSignInStatus.disabled => loc.foc_signin_disabled,
    XtreamSignInStatus.notAPanel => loc.dat_panel_down,
    XtreamSignInStatus.httpError =>
      loc.foc_signin_http_error(check.httpCode ?? 0),
  };
}
