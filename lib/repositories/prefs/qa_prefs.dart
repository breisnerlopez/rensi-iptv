import 'pref_key.dart';

/// Opciones de más para el demuxer de mpv, para medir en una TV cuáles abren antes.
const qaLavf = PrefKey<String>(
  'qa_lavf',
  defaultValue: '',
  scope: PrefScope.device,
  reason: 'solo la app de pruebas: opciones que se están midiendo',
);

/// Claves, secretos y tablas del flujo «qa».
/// Cómo se añade uno: lib/repositories/prefs/README.md
const qaPrefs = PrefsFragment(
  'qa',
  keys: [
    qaLavf,
    PrefKey<String>(
      'qa_seed_file_done',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'marca de la app de pruebas: qué datos de ensayo ya cargó',
    ),
  ],
);
