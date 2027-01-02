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

/// Quién soy en los grupos, con independencia del aparato. Con ella, al
/// restaurar la copia y volver a entrar con un código, recupero mi sitio en
/// vez de aparecer como alguien nuevo. No lleva la clave de ningún grupo.
const groupPerson = SecretPref('groups.person', isAccount: true);

final gruposPrefs = PrefsFragment(
  'grupos',
  keys: [
    // Filas del historial de una sesión que pasó a incógnito a mitad
    // (`GroupPrivateSessions`): no se comparten con el grupo. Viaja en la
    // copia porque el historial viaja: sin la marca, al restaurar en otro
    // aparato esas filas volverían a compartirse.
    PrefKey<String>('grupos_privado', defaultValue: ''),
    PrefKey<bool>(
      'grupos_por_subir',
      defaultValue: false,
      scope: PrefScope.device,
      reason: 'hay un cambio de ESTE aparato esperando a subir al grupo',
    ),
  ],
  secrets: const [groupMembership, groupIdentity, groupPerson],
);
