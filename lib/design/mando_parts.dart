import 'package:flutter/material.dart';

/// Iconos de las pantallas del mando que [RensiIcons] aún no trae: los dibujados
/// en los botones de un mando y los apartados del remapeo.
abstract final class MandoIcons {
  // Botones
  static const IconData power = Icons.power_settings_new_rounded;
  static const IconData input = Icons.input_rounded;
  static const IconData apps = Icons.apps_rounded;
  static const IconData up = Icons.keyboard_arrow_up_rounded;
  static const IconData left = Icons.keyboard_arrow_left_rounded;
  static const IconData right = Icons.keyboard_arrow_right_rounded;
  static const IconData down = Icons.keyboard_arrow_down_rounded;
  static const IconData minus = Icons.remove_rounded;

  // Pantallas
  static const IconData help = Icons.menu_book_outlined;
  static const IconData everywhere = Icons.public_rounded;
  static const IconData test = Icons.radio_button_checked_rounded;
  static const IconData reset = Icons.settings_backup_restore_rounded;
}
