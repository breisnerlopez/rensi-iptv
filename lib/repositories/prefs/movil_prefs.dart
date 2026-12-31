import 'pref_key.dart';

/// Claves del flujo «movil».
/// Cómo se añade una: lib/repositories/prefs/README.md

/// Veces que se han explicado los gestos del reproductor táctil (hasta tres).
const touchHintSeen = PrefKey<int>(
  'touch_hint_seen',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'aviso ya visto en este teléfono, no una elección',
);

const movilPrefs = PrefsFragment('movil', keys: [touchHintSeen]);
