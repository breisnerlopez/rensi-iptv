import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';

/// Ajustes con [playlist] como lista activa.
class M3uPlaylistSettingsScreen extends StatelessWidget {
  const M3uPlaylistSettingsScreen({super.key, required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context) =>
      SettingsScreen(key: ValueKey('ajustes:${playlist.id}'));
}
