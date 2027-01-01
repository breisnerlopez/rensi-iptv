import 'pref_key.dart';
import 'setting_descriptor.dart';

/// Guardar (y enseñar) las primeras líneas de lo que contesta el proveedor
/// cuando un contenido no abre, ya sin usuario, contraseña ni servidor. El
/// código, el tipo y el tamaño de la respuesta se apuntan siempre.
final providerResponseText = PrefKey<bool>(
  'provider_response_text',
  defaultValue: true,
  setting: SettingDescriptor<bool>.toggle(
    section: SettingSection.advanced,
    title: (l) => l.res_save_title,
    subtitle: (l) => l.res_save_hint,
    order: 52,
  ),
);

/// Claves del flujo «respuesta del proveedor».
/// Cómo se añade uno: lib/repositories/prefs/README.md
final respuestaPrefs = PrefsFragment('respuesta', keys: [providerResponseText]);
