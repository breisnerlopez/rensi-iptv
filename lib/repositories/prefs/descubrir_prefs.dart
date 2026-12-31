import '../../design/guia_icons.dart';
import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Obras quitadas de «Siguiente por ver»: `{obra: epoch ms}`.
const discoveryDismissed =
    PrefKey<String>('discovery_dismissed', defaultValue: '');

/// Avisar de episodios nuevos (solo móvil). Sin valor: aún no se ha preguntado.
final discoveryNotify = PrefKey<bool>(
  'discovery_notify_episodes',
  defaultValue: false,
  setting: SettingDescriptor.toggle(
    section: SettingSection.catalog,
    title: (loc) => loc.dsc_notify_setting,
    subtitle: (loc) => loc.dsc_notify_setting_hint,
    icon: GuiaIcons.reminder,
    audience: SettingAudience.touchOnly,
  ),
);

/// Claves, secretos y tablas del flujo «descubrir».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final descubrirPrefs =
    PrefsFragment('descubrir', keys: [discoveryDismissed, discoveryNotify]);
