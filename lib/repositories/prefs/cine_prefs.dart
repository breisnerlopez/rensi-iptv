import 'dart:convert';

import 'pref_key.dart';

int _delay(int v) => v.clamp(-5000, 5000);
int _level(int v) => v.clamp(0, 2);
int _position(int v) => v.clamp(0, 40);
String? _jsonMap(String v) => jsonDecode(v) is Map ? v : null;
String? Function(String) _oneOf(Set<String> valid) =>
    (v) => valid.contains(v) ? v : null;

/// De fábrica nada cambia respecto a no tener estos ajustes.
///
/// `auto`: multicanal si el equipo lo admite · `stereo`. El `passthrough` que
/// pueda traer una copia de seguridad vieja se lee como `auto`, que es lo que hacía.
final audioPassthroughPref = PrefKey<String>(
  'audio_passthrough',
  defaultValue: 'stereo',
  scope: PrefScope.backupPerModel,
  normalize: (v) => _oneOf(const {'auto', 'stereo'})(v == 'passthrough' ? 'auto' : v),
);

/// Baja lo fuerte y sube lo bajo.
const audioNightPref = PrefKey<bool>('audio_night_mode',
    defaultValue: false, scope: PrefScope.backupPerModel);

/// Refuerzo de diálogos: 0 no, 1 medio, 2 alto.
const audioDialoguePref = PrefKey<int>('audio_dialogue_boost',
    defaultValue: 0, scope: PrefScope.backupPerModel, normalize: _level);

/// Retraso del sonido en ms, uno por aparato de salida (`audio_delay_ms.arc`).
const audioDelayPref = PrefKey<int>('audio_delay_ms.',
    defaultValue: 0,
    family: true,
    scope: PrefScope.backupPerModel,
    normalize: _delay);

const audioSurroundFailedPref = PrefKey<List<String>>(
  'audio_surround_failed',
  defaultValue: [],
  scope: PrefScope.device,
  reason: 'equipos de sonido con los que el envolvente no sonó en este aparato',
);

/// Cambiar el modo de la pantalla según el vídeo. `off` no quita la pista de
/// cadencia que el plano da siempre al sistema.
final afrModePref = PrefKey<String>(
  'afr_mode',
  defaultValue: 'off',
  scope: PrefScope.backupPerModel,
  normalize: _oneOf(const {'off', 'seamless', 'always'}),
);
final afrScopePref = PrefKey<String>(
  'afr_scope',
  defaultValue: 'all',
  scope: PrefScope.backupPerModel,
  normalize: _oneOf(const {'all', 'vod', 'live'}),
);

/// Idioma de reserva si no hay subtítulos en el preferido.
const subtitleSecondPref =
    PrefKey<String>('subtitle_track_second', defaultValue: 'none');
const subtitleForcedPref =
    PrefKey<bool>('subtitle_forced', defaultValue: false);

/// Borde de las letras: 0 ninguno, 1 fino, 2 grueso.
const subtitleOutlinePref =
    PrefKey<int>('subtitle_outline', defaultValue: 0, normalize: _level);

/// Cuánto suben, en % del alto de la pantalla.
const subtitlePositionPref =
    PrefKey<int>('subtitle_position', defaultValue: 0, normalize: _position);

/// Retraso de los subtítulos de cada título: `{"lista/tipo/id": ms}`.
const subtitleDelaysPref = PrefKey<String>('subtitle_delay_by_title',
    defaultValue: '{}', normalize: _jsonMap);

/// Cine en casa y subtítulos.
final cinePrefs = PrefsFragment('cine', keys: [
  audioPassthroughPref,
  audioNightPref,
  audioDialoguePref,
  audioDelayPref,
  audioSurroundFailedPref,
  afrModePref,
  afrScopePref,
  subtitleSecondPref,
  subtitleForcedPref,
  subtitleOutlinePref,
  subtitlePositionPref,
  subtitleDelaysPref,
]);
