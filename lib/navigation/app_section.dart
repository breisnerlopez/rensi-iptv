import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

/// Secciones de primer nivel, en el orden del raíl de TV y de la barra del
/// móvil. «Buscar» no está: es una ruta a pantalla completa, no una sección.
enum AppSection {
  home(Icons.home_rounded, Icons.home_outlined),
  movies(Icons.movie_rounded, Icons.movie_outlined),
  series(Icons.video_library_rounded, Icons.video_library_outlined),
  live(Icons.live_tv_rounded, Icons.live_tv_outlined),
  myList(Icons.bookmark_rounded, Icons.bookmark_border_rounded),
  settings(Icons.settings_rounded, Icons.settings_outlined);

  const AppSection(this.icon, this.iconOutlined);

  /// Relleno: la sección activa. Contorno: las demás.
  final IconData icon;
  final IconData iconOutlined;

  IconData resolve(bool active) => active ? icon : iconOutlined;

  String label(BuildContext context) => switch (this) {
        AppSection.home => context.loc.nav_home,
        AppSection.movies => context.loc.nav_movies,
        AppSection.series => context.loc.nav_series,
        AppSection.live => context.loc.nav_live_tv,
        AppSection.myList => context.loc.nav_my_list,
        AppSection.settings => context.loc.nav_settings,
      };

  /// La sección de un índice guardado o recibido de fuera; Inicio si no existe.
  static AppSection fromIndex(int index) =>
      index >= 0 && index < values.length ? values[index] : home;
}
