import 'dart:typed_data';

/// Por qué falló algo del grupo.
enum GroupError {
  /// La app se compiló sin los datos del servicio.
  notConfigured,
  offline,
  server,
  invalidResponse,

  /// El servicio agotó su cuota diaria: vuelve solo al renovarse.
  quota,

  /// El grupo ya no existe.
  gone,

  /// Ya no soy miembro: me quitaron o salí desde otro sitio.
  expelled,

  /// El código no corresponde a ninguna invitación viva.
  badCode,
  codeExpired,
  full,

  /// Solo puede hacerlo quien creó el grupo.
  notOwner,
  tooLarge,

  /// Esta identidad ya creó un grupo.
  alreadyOwner,

  /// Quien creó el grupo quitó a esta identidad: no puede volver a entrar.
  banned,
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
  const GroupInfo({required this.ownerId, required this.meta, this.gen = 0});
  final String ownerId;

  /// Nombre del grupo, cifrado.
  final Uint8List meta;

  /// Cambia cada vez que alguien entra o sale: mientras no cambie, no hace
  /// falta volver a leer quién está.
  final int gen;
}

/// Lo de cada miembro va en tres documentos, para que un cambio pequeño no
/// obligue a los demás a bajarlo todo:
/// - [head]: quién es (apodo, aparato, si comparte). Existe mientras es
///   miembro.
/// - [progress]: por dónde va en lo que ve.
/// - [list]: la lista del grupo como la conoce, y sus marcas.
enum GroupPart { head, progress, list }

/// Un documento de un miembro, tal como lo guarda el servicio: cifrado.
class GroupDoc {
  const GroupDoc({
    required this.memberId,
    required this.part,
    required this.blob,
    required this.at,
  });

  final String memberId;
  final GroupPart part;
  final Uint8List blob;

  /// Cuándo se escribió, en la hora del servicio (ms).
  final int at;
}

/// Avisa de lo que ha costado una petición, en las unidades que cobra el
/// servicio.
typedef GroupCost = void Function({int reads, int writes});

/// El servicio donde viven los grupos. Es un almacén de documentos opacos:
/// no entiende lo que guarda, y todo lo que tiene valor (fusión, identidad del
/// contenido, cifrado) vive en la app. Cambiar de proveedor es reescribir esta
/// clase y nada más.
///
/// Cada miembro escribe solo sus documentos y lee los de los demás. Los fallos
/// salen como [GroupException].
abstract class GroupBackend {
  /// Quien lleva la cuenta del gasto de este aparato.
  GroupCost? onCost;

  /// Cada cuánto se puede volver a escribir el mismo documento. El servicio
  /// rechaza lo que llegue antes.
  Duration get minWriteGap;

  /// Identidad anónima de esta instalación. La crea la primera vez.
  Future<String> signIn();

  /// Hora del servicio. No cuesta lecturas.
  Future<DateTime> now();

  /// Crea el grupo y mi [head] en él. Quien lo crea es su dueño.
  Future<void> createGroup(String groupId, Uint8List meta, Uint8List head);

  Future<GroupInfo> group(String groupId);

  Future<void> putInvite(GroupInvite invite);
  Future<void> deleteInvite(String inviteId);

  /// Null si no existe. La caducada se devuelve: quien llama lo explica.
  Future<GroupInvite?> findInvite(String inviteId);

  /// Entra con una invitación viva.
  Future<void> join(String groupId, String inviteId, Uint8List head);

  /// Los documentos escritos después de [since]; todos si es 0.
  Future<List<GroupDoc>> read(String groupId, {int since = 0});

  /// Sustituye uno de mis documentos.
  Future<void> put(String groupId, GroupPart part, Uint8List blob);

  /// Salir (mi id) o quitar a otro (solo el dueño). Con [ban] no puede volver
  /// a entrar con esa identidad.
  Future<void> remove(String groupId, String memberId, {bool ban = false});

  /// Borra el grupo entero. Solo el dueño.
  Future<void> deleteGroup(String groupId);
}
