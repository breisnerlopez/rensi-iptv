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

  /// Esta persona ya tiene en el grupo todos los aparatos que caben.
  tooManyDevices,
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
    this.person = '',
  });

  final String id;
  final String groupId;
  final Uint8List wrappedKey;
  final DateTime expires;

  /// Vacío en la invitación general, con la que entra gente nueva y que solo
  /// crea quien creó el grupo. Con una persona, es una invitación de aparato:
  /// la crea cualquier miembro para otro aparato suyo, dura minutos, sirve
  /// una vez y solo para entrar como esa persona.
  final String person;

  bool get isForDevice => person.isNotEmpty;
}

/// Mi sitio en el grupo: la persona que soy en él. Varios aparatos con la
/// misma [person] son un solo miembro.
class GroupSeat {
  const GroupSeat({
    required this.person,
    required this.lock,
    this.index = 0,
    this.proof = '',
  });

  /// Etiqueta opaca de la persona. No dice quién es.
  final String person;

  /// El candado que queda puesto en el sitio: solo lo abre quien tiene la
  /// semilla de la persona (viaja en su copia de seguridad).
  final String lock;

  /// Cuántas veces se ha abierto el candado.
  final int index;

  /// Lo que abre el candado anterior, para volver a mi sitio sin otro
  /// aparato mío que me invite. Vacío si no hace falta.
  final String proof;
}

/// Lo que el servicio sabe de una persona del grupo.
class GroupSeatInfo {
  const GroupSeatInfo({required this.devices, required this.index});
  final int devices;
  final int index;
}

class GroupInfo {
  const GroupInfo({
    required this.ownerId,
    required this.meta,
    this.gen = 0,
    this.persons = 0,
    this.devices = 0,
  });
  final String ownerId;

  /// Cuántas personas y cuántos aparatos hay.
  final int persons, devices;

  /// Nombre del grupo, cifrado.
  final Uint8List meta;

  /// Cambia cada vez que alguien entra o sale: mientras no cambie, no hace
  /// falta volver a leer quién está.
  final int gen;
}

/// Lo de cada aparato va en documentos separados, para que un cambio pequeño
/// no obligue a los demás a bajarlo todo:
/// - [head]: quién es (apodo, aparato, si comparte). Existe mientras es
///   miembro.
/// - [progress]: por dónde va en lo que ve.
/// - [list]: la lista del grupo como la conoce, y sus marcas.
/// - [keys]: la clave nueva del grupo, repartida a cada aparato que queda
///   cuando se quita a alguien. Solo vale la de quien creó el grupo.
enum GroupPart { head, progress, list, keys }

/// Un documento de un miembro, tal como lo guarda el servicio: cifrado.
class GroupDoc {
  GroupDoc({
    required this.memberId,
    required this.part,
    required this.blob,
    required this.at,
    this.person = '',
    int? written,
  }) : written = written ?? at;

  /// El aparato que lo escribió.
  final String memberId;

  /// En una cabecera, de qué persona es ese aparato.
  final String person;
  final GroupPart part;
  final Uint8List blob;

  /// Cuándo se escribió, como lo cuenta el servicio: solo sirve para pedir
  /// «lo escrito después de» ([GroupBackend.read]).
  final int at;

  /// Cuándo se escribió, en la hora del servicio (ms).
  final int written;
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

  static const maxPersons = 8, maxDevices = 16, maxDevicesPerPerson = 4;

  /// Lo más que vive una invitación de aparato.
  static const deviceInviteLife = Duration(minutes: 10);

  /// Crea el grupo y mi [head] en él. Quien lo crea es su dueño y su primera
  /// persona.
  Future<void> createGroup(
      String groupId, Uint8List meta, Uint8List head, GroupSeat seat);

  Future<GroupInfo> group(String groupId);

  Future<void> putInvite(GroupInvite invite);
  Future<void> deleteInvite(String inviteId);

  /// Null si no existe. La caducada se devuelve: quien llama lo explica.
  Future<GroupInvite?> findInvite(String inviteId);

  /// Lo que hay de una persona en el grupo; null si no está. Lo puede
  /// preguntar quien conoce su etiqueta, aunque aún no sea miembro.
  Future<GroupSeatInfo?> seat(String groupId, String person);

  /// Entra con una invitación viva. Con la general, como persona nueva o
  /// —si [seat] trae prueba— de vuelta a su sitio. Con la de aparato, como la
  /// persona que la creó, y la invitación se gasta.
  Future<void> join(GroupInvite invite, Uint8List head, GroupSeat seat);

  /// Los documentos escritos después de [since]; todos si es 0.
  Future<List<GroupDoc>> read(String groupId, {int since = 0});

  /// Sustituye uno de mis documentos.
  Future<void> put(String groupId, GroupPart part, Uint8List blob);

  /// Sale un aparato: yo, otro aparato de mi misma persona, o cualquiera si
  /// soy quien creó el grupo. Con [ban] (solo quien lo creó) no puede volver
  /// a entrar con esa identidad.
  Future<void> remove(String groupId, String memberId, {bool ban = false});

  /// Sustituye el nombre cifrado del grupo (tras cambiar la clave, para que
  /// quien entre después pueda leerlo). Solo quien lo lleva.
  Future<void> setMeta(String groupId, Uint8List meta);

  /// Paso el grupo a otro aparato miembro. Solo quien lo tiene.
  Future<void> transfer(String groupId, String memberId);

  /// Me quedo con un grupo sin dueño: su cabecera ya no está, o lleva más de
  /// [orphanAfter] sin dar señal y hace al menos otro tanto que el grupo es
  /// suyo. Si no es el caso, [GroupError.notOwner].
  Future<void> claim(String groupId);

  /// Tras cuánto sin dar señal quien creó el grupo, otro miembro puede
  /// recogerlo. Quien lo tiene reescribe su cabecera cada [ownerBeat].
  static const orphanAfter = Duration(days: 45);
  static const ownerBeat = Duration(days: 7);

  /// Borra el grupo entero. Solo el dueño.
  Future<void> deleteGroup(String groupId);
}
