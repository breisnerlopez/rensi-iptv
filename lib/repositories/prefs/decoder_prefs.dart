import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «decoder». El modo elegido
/// (`video_decoder_mode`) está en `core_prefs`, por modelo.
/// Cómo se añade uno: lib/repositories/prefs/README.md
const decoderPrefs = PrefsFragment(
  'decoder',
  keys: [
    PrefKey<String>(
      'video_decoder_auto_memory',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'lo que el modo automático aprendió de los fallos de este '
          'decodificador; en otro aparato daría imagen corrupta',
    ),
    PrefKey<List<String>>(
      'video_decoder_auto_restarts',
      defaultValue: [],
      scope: PrefScope.device,
      reason: 'cuándo se reinició sola la app en este aparato por un '
          'decodificador atascado',
    ),
    PrefKey<bool>(
      'video_decoder_software_ok',
      defaultValue: false,
      scope: PrefScope.device,
      reason: 'quien mira esta TV confirmó que el decodificador por software se '
          've bien; en otro aparato hay que volver a preguntarlo',
    ),
    PrefKey<String>(
      'decoder_matrix_v1',
      defaultValue: '',
      scope: PrefScope.cache,
      reason: 'medida del decodificador de este aparato: se repite sola',
    ),
  ],
);
