import 'pref_key.dart';

/// Servicios que se ofrecen en Ajustes › Asistente. El orden es el de la lista.
const assistantProviderIds = ['deepseek', 'openai'];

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

List<String>? _phrases(List<String> v) => [
      for (final p in v.take(8))
        if (p.trim().isNotEmpty)
          p.trim().length > 200 ? p.trim().substring(0, 200) : p.trim(),
    ];

/// Últimas peticiones hechas al asistente, la más nueva primero. Son frases
/// del usuario, no respuestas; «Borrar conversación» las quita.
const assistantRecent = PrefKey<List<String>>(
  'assistant_recent',
  defaultValue: [],
  normalize: _phrases,
);

/// Dirección del servicio simulado. Solo la lee la app de pruebas.
const assistantQaBase = PrefKey<String>(
  'qa_base_asistente',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'dirección del asistente simulado, solo en compilaciones QA',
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
  keys: [assistantProvider, assistantModel, assistantRecent, assistantQaBase],
  secrets: [assistantApiKey],
);
