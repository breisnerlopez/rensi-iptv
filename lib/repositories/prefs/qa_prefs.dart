import 'pref_key.dart';

/// Opciones de más para el demuxer de mpv, para medir en una TV cuáles abren antes.
const qaLavf = PrefKey<String>(
  'qa_lavf',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Qué hacer con la marca de entrelazado de un canal: `off`, `mira`, `marca` o
/// `quita` (`InterlacedMarks`). Vacío, lo de fábrica.
const qaEntrelazado = PrefKey<String>(
  'qa_entrelazado',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: remedio del entrelazado que se está midiendo',
);

/// Claves, secretos y tablas del flujo «qa».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const qaPrefs = PrefsFragment(
  'qa',
  keys: [
    qaLavf,
    qaEntrelazado,
    PrefKey<String>(
      'qa_seed_file_done',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'marca de la app de pruebas: qué datos de ensayo ya cargó',
    ),
  ],
);
