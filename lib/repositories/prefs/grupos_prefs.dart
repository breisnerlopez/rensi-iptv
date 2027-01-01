import 'pref_key.dart';

/// Secretos del flujo «grupos».
/// Cómo se añade uno: lib/repositories/prefs/README.md

/// A qué grupo pertenece este aparato y la clave con la que se cifra lo que se
/// comparte en él.
const groupMembership = SecretPref(
  'groups.membership',
  scope: PrefScope.device,
  reason: 'cada aparato entra al grupo con su propia invitación: restaurar una '
      'copia no debe meter a otro aparato en el grupo ni llevarse su clave',
);

/// La identidad anónima de esta instalación en el servicio de grupos.
const groupIdentity = SecretPref(
  'groups.identity',
  scope: PrefScope.device,
  reason: 'identifica a ESTA instalación como miembro; en otro aparato la '
      'suplantaría',
);

final gruposPrefs = PrefsFragment(
  'grupos',
  secrets: const [groupMembership, groupIdentity],
);
