import 'pref_key.dart';

/// Claves, secretos y tablas del flujo «decoder». El modo elegido
/// (`video_decoder_mode`) está en `core_prefs`, por modelo.
/// Cómo se añade uno: lib/repositories/prefs/README.md
const decoderPrefs = PrefsFragment(
  'decoder',
  keys: [
    // Va siempre con el modo: si viajara a otro aparato sin él, la elección de
    // ese aparato dejaría de respetarse.
    PrefKey<String>(
      'video_decoder_mode_device',
      defaultValue: '',
      scope: PrefScope.backupPerModel,
    ),
    PrefKey<String>(
      'video_decoder_auto_memory',
      defaultValue: '',
      scope: PrefScope.device,
      reason: 'lo que el modo automático aprendió de los fallos de este '
          'decodificador; en otro aparato daría imagen corrupta',
    ),
    PrefKey<String>(
      'decoder_matrix_v1',
      defaultValue: '',
      scope: PrefScope.cache,
      reason: 'medida del decodificador de este aparato: se repite sola',
    ),
  ],
);
