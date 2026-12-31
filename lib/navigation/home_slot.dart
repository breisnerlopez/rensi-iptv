import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/xtream_code_home_screen.dart';

/// La pantalla de una lista, en una sección.
Widget homeFor(Playlist playlist, AppSection section, {Key? key}) =>
    switch (playlist.type) {
      PlaylistType.xtream => XtreamCodeHomeScreen(
          key: key, playlist: playlist, initialIndex: section.index),
      PlaylistType.m3u => M3UHomeScreen(
          key: key, playlist: playlist, initialIndex: section.index),
    };

/// Hueco en el que vive el Inicio de una lista. Cambiar de lista cambia lo que
/// hay dentro SIN tirar la ruta raíz: de ella cuelga el receptor de Enviar a la
/// TV, y al quitarla la TV dejaba de poder encontrarse hasta reiniciar la app.
class HomeSlot extends StatefulWidget {
  const HomeSlot({super.key, required this.child});
  final Widget child;

  /// Pone [playlist] en el hueco de fuera del todo.
  static void switchTo(
          BuildContext context, Playlist playlist, AppSection section) =>
      context
          .findRootAncestorStateOfType<_HomeSlotState>()
          ?._show(playlist, section);

  @override
  State<HomeSlot> createState() => _HomeSlotState();
}

class _HomeSlotState extends State<HomeSlot> {
  Widget? _other;
  int _count = 0;

  void _show(Playlist playlist, AppSection section) => setState(() =>
      _other = homeFor(playlist, section, key: ValueKey('slot_${++_count}')));

  @override
  Widget build(BuildContext context) => _other ?? widget.child;
}
