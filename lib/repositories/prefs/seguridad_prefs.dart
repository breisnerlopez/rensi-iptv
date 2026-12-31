import 'pref_key.dart';

/// Bloqueos seguidos por fallar el PIN: cada uno espera más que el anterior.
const parentalBlocks = PrefKey<int>(
  'parental_blocks',
  defaultValue: 0,
  scope: PrefScope.device,
  reason: 'bloqueos seguidos del PIN en este aparato',
);

/// Claves del flujo «seguridad».
/// Cómo se añade una: lib/repositories/prefs/README.md
final seguridadPrefs = PrefsFragment('seguridad', keys: [parentalBlocks]);
