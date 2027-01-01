import 'pref_key.dart';

/// Servicios que se ofrecen en Ajustes › Asistente. El orden es el de la lista.
const assistantProviderIds = ['deepseek', 'openai', 'custom'];

/// Servicio elegido. Cada uno guarda su clave y su modelo: se puede tener los
/// dos y pasar de uno a otro.
const assistantProvider = PrefKey<String>(
  'assistant_provider',
  defaultValue: 'deepseek',
  normalize: _known,
);

String? _known(String v) => assistantProviderIds.contains(v) ? v : null;

String? _short(String v) {
  final t = v.trim();
  return t.length > 120 || t.contains(RegExp(r'\s')) ? null : t;
}

/// Modelo de cada servicio (`assistant_model_deepseek`…). Vacío: el de fábrica.
const assistantModel = PrefKey<String>(
  'assistant_model_',
  defaultValue: '',
  family: true,
  normalize: _short,
);

String? _address(String v) {
  final t = v.trim();
  if (t.isEmpty) return t;
  final uri = Uri.tryParse(t);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !(uri.isScheme('http') || uri.isScheme('https'))) {
    return null;
  }
  return t.length > 300 ? null : t;
}

/// Dirección del servicio «Personalizado» (compatible con OpenAI).
const assistantCustomUrl = PrefKey<String>(
  'assistant_custom_url',
  defaultValue: '',
  normalize: _address,
);

/// Claves de API, una por servicio (`assistant.api_key.deepseek`…).
const assistantApiKey = SecretPref(
  'assistant.api_key.',
  family: true,
  scope: PrefScope.device,
  reason: 'clave de pago del usuario: no sale del aparato ni en la copia '
      'cifrada; en otro aparato se vuelve a escribir',
);

/// Claves, secretos y tablas del flujo «asistente».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const asistentePrefs = PrefsFragment(
  'asistente',
  keys: [assistantProvider, assistantModel, assistantCustomUrl],
  secrets: [assistantApiKey],
);
