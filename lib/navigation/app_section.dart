import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart' show RensiIcons;
import 'package:rensi_iptv/l10n/localization_extension.dart';

/// Secciones de primer nivel, en el orden del raíl de TV y de la barra del
/// móvil. «Buscar» no está: es una ruta a pantalla completa, no una sección.
enum AppSection {
  home(RensiIcons.homeOn, RensiIcons.home),
  movies(RensiIcons.moviesOn, RensiIcons.movies),
  series(RensiIcons.seriesOn, RensiIcons.series),
  live(RensiIcons.liveOn, RensiIcons.live),
  myList(RensiIcons.myListOn, RensiIcons.myList),
  settings(RensiIcons.settingsOn, RensiIcons.settings);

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
