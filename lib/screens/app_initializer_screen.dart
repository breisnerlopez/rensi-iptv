import 'dart:async';

import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../controllers/active_playlist_controller.dart';
import '../../repositories/user_preferences.dart';
import '../../services/app_state.dart';
import '../../services/playlist_service.dart';
import 'xtream-codes/xtream_code_home_screen.dart';

class AppInitializerScreen extends StatefulWidget {
  const AppInitializerScreen({super.key});

  @override
  State<AppInitializerScreen> createState() => _AppInitializerScreenState();
}

class _AppInitializerScreenState extends State<AppInitializerScreen> {
  bool _isLoading = true;
  Playlist? _lastPlaylist;
  // Show the one-time TMDb-key nudge on a COLD START (phones and tablets) when
  // the user has a playlist but no key in effect and hasn't answered it. (It does NOT appear in the same
  // session a playlist is first created — those flows pushReplacement straight to
  // the home and bypass this screen — it appears on the next launch.)
  bool _needsTmdbNudge = false;

  @override
  void initState() {
    super.initState();
    _loadLastPlaylist();
  }

  Future<void> _loadLastPlaylist() async {
    final lastPlaylistId = await UserPreferences.getLastPlaylist();

    if (lastPlaylistId != null) {
      final playlist = await PlaylistService.getPlaylistById(lastPlaylistId);
      if (playlist != null) {
        if (mounted) {
          context.read<ActivePlaylistController>().setInitialPlaylist(playlist);
        } else {
          AppState.currentPlaylist = playlist;
        }
        _lastPlaylist = playlist;
      }
    }

    // Offer the TMDb key once on cold start: only when the user already has a
    // playlist, no key is in effect (their own or the build's default — either
    // way there is artwork), and they haven't answered before.
    //
    // Never on a television: it stood between the viewer and a playlist that was
    // already set up, to ask for a 32-character key with a remote. There the key
    // is entered from Settings, or arrives in a backup.
    // Tampoco delante de una lista a la que le faltan sus propios datos.
    if (_lastPlaylist?.lacksAccess == false &&
        !ResponsiveHelper.isTelevisionDevice) {
      final seen = await UserPreferences.getTmdbOnboardingSeen();
      _needsTmdbNudge =
          !seen && await TmdbCredentialsService.getCredential() == null;
    }

    if (!mounted) return;
    setState(() {
      _isLoading = false;
    });
    // El arranque llegó a una pantalla útil (modo seguro, lib/diagnostics).
    WidgetsBinding.instance
        .addPostFrameCallback((_) => DiagnosticsBoot.firstScreen());
    // Un catálogo que se quedó a medias sigue bajando sin tapar la pantalla.
    final playlist = _lastPlaylist;
    if (playlist != null) unawaited(CatalogSync.instance.resume(playlist));
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_lastPlaylist == null) {
      return const WelcomeGate();
    }

    // One-time TMDb key nudge, gated before the home so a fresh install shows
    // artwork guidance once. onDone clears it and falls through to the home.
    if (_needsTmdbNudge) {
      return TmdbOnboardingScreen(
        onDone: () => setState(() => _needsTmdbNudge = false),
      );
    }

    {
      switch (_lastPlaylist!.type) {
        case PlaylistType.xtream:
          return XtreamCodeHomeScreen(playlist: _lastPlaylist!);
        case PlaylistType.m3u:
          return M3UHomeScreen(playlist: _lastPlaylist!);
      }
    }
  }
}
