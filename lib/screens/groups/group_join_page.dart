import 'dart:async';

/// Lo que alguien mandó desde su teléfono para meter a esta TV en un grupo.
class GroupJoinRequest {
  const GroupJoinRequest({required this.code, this.nick = ''});

  /// Tal como se escribió o se pegó: puede ser un enlace entero.
  final String code;

  /// Vacío = el que ya propone la TV.
  final String nick;
}

/// Qué contestar al teléfono.
enum GroupJoinReply {
  /// La TV ya está en el grupo.
  joined,

  /// El código no vale: puede corregirlo y volver a mandarlo.
  badCode,
  codeExpired,

  /// No tiene arreglo desde el teléfono: el motivo está en la TV.
  failed,
}

/// Textos de la página, en el idioma de la TV.
class GroupJoinPageTexts {
  const GroupJoinPageTexts({
    required this.language,
    required this.rtl,
    required this.title,
    required this.intro,
    required this.codeLabel,
    required this.nickLabel,
    required this.nick,
    required this.privacy,
    required this.send,
    required this.working,
    required this.replies,
  });

  final String language;
  final bool rtl;
  final String title, intro, codeLabel, nickLabel;

  /// El nombre que propone la TV; la página lo enseña ya escrito.
  final String nick;

  /// «Qué ven los demás de ti», para leerlo antes de mandar.
  final String privacy;
  final String send, working;

  /// Qué decir tras cada respuesta.
  final Map<GroupJoinReply, String> replies;
}

/// Una página publicada y viva.
abstract class GroupJoinPageSession {
  /// Lo que lleva el QR: dirección en la red de casa con una ruta al azar.
  Uri get address;

  /// Cuándo deja de valer.
  DateTime get expires;

  /// La retira. Sin efecto si ya se retiró.
  Future<void> close();
}

/// «El móvil mete a la TV»: mientras la TV enseña «Unirme con un código»,
/// publica en la red de casa una página donde pegar el código desde el
/// teléfono. La cámara del teléfono abre el QR en su navegador: no hace falta
/// la app ni un lector propio.
///
/// La app tiene UNA sola pieza que abre puertos (el servicio de control); esta
/// interfaz es lo que las pantallas del grupo le piden. Sin implementación
/// ([current] a null) no hay QR y queda el teclado.
///
/// Contrato de quien la implemente:
///  - ruta al azar e imposible de adivinar (≥ 96 bits), solo red local;
///  - caduca sola a los [life] y al llamar a `close()`;
///  - **un uso**: tras un [GroupJoinReply.joined] no acepta más envíos; los
///    fallos ([GroupJoinReply.badCode], [GroupJoinReply.codeExpired]) se pueden
///    corregir y repetir, con un tope de intentos;
///  - el código y el apodo no se escriben en ningún registro;
///  - llama a `onRequest` de uno en uno y contesta al teléfono con su respuesta.
abstract class GroupJoinPage {
  /// La de la app. La pone quien integra el servicio de control.
  static GroupJoinPage? current;

  static const life = Duration(minutes: 10);

  /// Publica la página. Null si ahora no se puede (sin red local, servicio
  /// apagado): la pantalla sigue con el teclado, sin error.
  Future<GroupJoinPageSession?> publish({
    required GroupJoinPageTexts texts,
    required Future<GroupJoinReply> Function(GroupJoinRequest request) onRequest,
    Duration life = GroupJoinPage.life,
  });
}
