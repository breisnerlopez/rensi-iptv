import 'dart:typed_data';

/// Por qué falló algo del grupo.
enum GroupError {
  /// La app se compiló sin los datos del servicio.
  notConfigured,
  offline,
  server,
  invalidResponse,

  /// El servicio cortó por cuota: volverá solo.
  quota,

  /// El grupo ya no existe.
  gone,

  /// Ya no soy miembro: me expulsaron o salí desde otro sitio.
  expelled,

  /// El código no corresponde a ninguna invitación viva.
  badCode,
  codeExpired,
  full,

  /// Solo puede hacerlo quien creó el grupo.
  notOwner,
  tooLarge,
}

class GroupException implements Exception {
  const GroupException(this.error, [this.detail = '']);
  final GroupError error;

  /// Para el registro. Nunca se enseña.
  final String detail;

  @override
  String toString() => 'GroupException(${error.name}) $detail';
}

/// Invitación guardada en el servicio. No lleva el código ni la clave: el
/// [id] y la envoltura de [wrappedKey] salen del código (ver `GroupCrypto`).
class GroupInvite {
  const GroupInvite({
    required this.id,
    required this.groupId,
    required this.wrappedKey,
    required this.expires,
  });

  final String id;
  final String groupId;
  final Uint8List wrappedKey;
  final DateTime expires;
}

class GroupInfo {
  const GroupInfo({required this.ownerId, required this.meta});
  final String ownerId;

  /// Nombre del grupo, cifrado.
  final Uint8List meta;
}

/// El documento de un miembro, tal como lo guarda el servicio: cifrado.
class GroupMemberDoc {
  const GroupMemberDoc({required this.id, required this.blob, required this.at});
  final String id;
  final Uint8List blob;

  /// Cuándo se escribió, en la hora del servicio (ms).
  final int at;
}

/// El servicio donde viven los grupos. Es un almacén de documentos opacos:
/// no entiende lo que guarda, y todo lo que tiene valor (fusión, identidad del
/// contenido, cifrado) vive en la app. Cambiar de proveedor es reescribir esta
/// clase y nada más.
///
/// Cada miembro escribe UN documento, el suyo, y lee los de los demás. Los
/// fallos salen como [GroupException].
abstract class GroupBackend {
  /// Identidad anónima de esta instalación. La crea la primera vez.
  Future<String> signIn();

  /// Hora del servicio.
  Future<DateTime> now();

  /// Crea el grupo y mi documento en él. Quien lo crea es su dueño.
  Future<void> createGroup(String groupId, Uint8List meta, Uint8List blob);

  Future<GroupInfo> group(String groupId);

  Future<void> putInvite(GroupInvite invite);
  Future<void> deleteInvite(String inviteId);

  /// Null si no existe. La caducada se devuelve: quien llama lo explica.
  Future<GroupInvite?> findInvite(String inviteId);

  /// Entra con una invitación viva.
  Future<void> join(String groupId, String inviteId, Uint8List blob);

  /// Los documentos escritos después de [since]; todos si es 0.
  Future<List<GroupMemberDoc>> members(String groupId, {int since = 0});

  /// Sustituye mi documento.
  Future<void> put(String groupId, Uint8List blob);

  /// Salir (mi id) o expulsar (otro; solo el dueño). Con [ban] no puede volver
  /// a entrar con esa identidad.
  Future<void> remove(String groupId, String memberId, {bool ban = false});

  /// Borra el grupo entero. Solo el dueño.
  Future<void> deleteGroup(String groupId);
}
