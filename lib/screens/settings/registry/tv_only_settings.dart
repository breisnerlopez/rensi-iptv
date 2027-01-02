// Qué filas de Ajustes solo se pulsan con el mando de este aparato: las de
// las secciones donde se tocan las listas y cuentas del proveedor, las
// cuentas, el PIN y lo parental, los aparatos emparejados y la copia. El
// mando del móvil pasa por ellas sin pulsarlas (`TvOnlyGuard.whenFocused`).
//
// Lo fija test/security/tv_only_structure_test.dart: una sección nueva tiene
// que decir aquí de qué lado cae.
import 'settings_category.dart';
import 'settings_entry.dart';

const tvOnlySettingsCategories = <SettingsCategory>{
  SettingsCategory.sources,
  SettingsCategory.accounts,
  SettingsCategory.parental,
  SettingsCategory.casting,
  SettingsCategory.backup,
};

/// Secciones que el móvil sí maneja: nada de lo que hay en ellas borra datos
/// ni quita una protección sin pasar por una confirmación destructiva o por
/// el PIN, que ya son solo-TV.
const openSettingsCategories = <SettingsCategory>{
  SettingsCategory.playback,
  SettingsCategory.audioSubtitles,
  SettingsCategory.live,
  SettingsCategory.appearance,
  SettingsCategory.tvHome,
  SettingsCategory.remote,
  SettingsCategory.downloads,
  SettingsCategory.advanced,
};

bool settingIsTvOnly(SettingsEntry entry) =>
    tvOnlySettingsCategories.contains(entry.category);
