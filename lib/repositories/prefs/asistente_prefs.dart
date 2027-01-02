import 'pref_key.dart';

/// Servicios que se ofrecen en Ajustes › Asistente. El orden es el de la lista.
const assistantProviderIds = ['deepseek', 'openai'];

/// El interruptor de Ajustes › Cuentas. Apagado de fábrica, y el asistente
/// está apagado hasta que se pone la clave: guardar una clave válida lo
/// enciende, quitarla lo apaga y entre medias manda la fila de Ajustes
/// (`AssistantSettings`). Encendido sin clave no cuenta. Mientras esté
/// apagado no hay entrada en el menú ni botón, no se lee la clave del almacén
/// seguro al arrancar y no se crea nada del asistente. La fila está en
/// `external_entries.dart`.
const assistantOn = PrefKey<bool>('assistant_on', defaultValue: false);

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
/// del usuario, no respuestas; «Borrar conversación» las quita. No viajan en
/// la copia: son lo que alguien dijo en voz alta en su casa.
const assistantRecent = PrefKey<List<String>>(
  'assistant_recent',
  defaultValue: [],
  normalize: _phrases,
  scope: PrefScope.device,
  reason: 'frases dichas al asistente: se quedan en el aparato, fuera de '
      'la copia y de Drive',
);

/// Topes de llamadas al servicio al día que se ofrecen; 0 es «sin tope».
/// De fábrica 300: una petición corriente son unas tres llamadas, así que
/// vienen a ser cien peticiones al día.
const assistantDailyCaps = [25, 50, 100, 200, 300, 600, 0];

int? _cap(int v) => assistantDailyCaps.contains(v) ? v : null;

/// Llamadas al servicio al día como mucho: el servicio cobra cada una a la
/// cuenta del usuario (una petición hace varias), y un tope evita sustos. Al
/// llegar, el asistente lo dice y no pide.
const assistantDailyCap = PrefKey<int>(
  'assistant_daily_cap',
  defaultValue: 300,
  normalize: _cap,
);

/// Llamadas al servicio hechas hoy en este aparato: «2027-01-31 12».
const assistantDay = PrefKey<String>(
  'assistant_day',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'contador del día de este aparato; en otro empieza de cero',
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
  keys: [
    assistantOn, assistantProvider, assistantModel, assistantRecent, assistantQaBase, //
    assistantDailyCap, assistantDay,
  ],
  secrets: [assistantApiKey],
);
